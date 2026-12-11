"""Algo Control service: command queue for ALGO_ON / ALGO_OFF with verification.

Lifecycle:  pending -> sent -> executed | failed     (or cancelled / expired)
- Duplicate protection: an identical in-flight command is reused, never queued twice.
- A newer opposite command cancels the older in-flight one.
- Verification: a command is 'executed' only if the EA reports success AND its
  measured algo state equals the requested target.
"""

import json
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, List, Optional

from app.database import get_db_connection
from app.models.schemas import CommandAck
from app.services import terminal_service

RESEND_AFTER_SECONDS = 10   # re-deliver a 'sent' command if no ack yet
EXPIRE_AFTER_SECONDS = 60   # give up if EA never executes it
IN_FLIGHT = ("pending", "sent")


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _iso(dt: Optional[datetime] = None) -> str:
    return (dt or _now()).isoformat()


def _get(conn, command_id: int) -> Optional[Dict[str, Any]]:
    row = conn.execute("SELECT * FROM commands WHERE id = ?", (command_id,)).fetchone()
    return dict(row) if row else None


def get_command(command_id: int) -> Optional[Dict[str, Any]]:
    with get_db_connection() as conn:
        return _get(conn, command_id)


def list_commands(limit: int = 50) -> List[Dict[str, Any]]:
    with get_db_connection() as conn:
        rows = conn.execute(
            """SELECT c.*, t.name AS terminal_name FROM commands c
               LEFT JOIN terminals t ON t.id = c.terminal_id
               ORDER BY c.id DESC LIMIT ?""",
            (limit,),
        ).fetchall()
    return [dict(r) for r in rows]


def request_algo(terminal_id: int, enabled: bool) -> Dict[str, Any]:
    """Queue an algo command. Returns {terminal_id, status, command?}.

    status: queued | duplicate | already | disconnected | not_found
    """
    terminal = terminal_service.get_terminal(terminal_id)
    if not terminal:
        return {"terminal_id": terminal_id, "status": "not_found"}
    if not terminal["is_connected"]:
        return {"terminal_id": terminal_id, "terminal_name": terminal["name"], "status": "disconnected"}

    ctype = "ALGO_ON" if enabled else "ALGO_OFF"
    with get_db_connection() as conn:
        same = conn.execute(
            "SELECT * FROM commands WHERE terminal_id=? AND type=? AND status IN ('pending','sent')",
            (terminal_id, ctype),
        ).fetchone()
        if same:  # identical command already in flight -> don't duplicate
            return {"terminal_id": terminal_id, "terminal_name": terminal["name"],
                    "status": "duplicate", "command": dict(same)}

        if terminal["algo_enabled"] == enabled:
            # Already in requested state (and nothing pending to change it)
            return {"terminal_id": terminal_id, "terminal_name": terminal["name"], "status": "already"}

        # Opposite command still in flight is superseded
        conn.execute(
            "UPDATE commands SET status='cancelled', message='superseded' "
            "WHERE terminal_id=? AND status IN ('pending','sent')",
            (terminal_id,),
        )
        cur = conn.execute(
            "INSERT INTO commands (terminal_id, type, target_state, status, created_at) "
            "VALUES (?, ?, ?, 'pending', ?)",
            (terminal_id, ctype, int(enabled), _iso()),
        )
        conn.commit()
        command = _get(conn, cur.lastrowid)
    return {"terminal_id": terminal_id, "terminal_name": terminal["name"],
            "status": "queued", "command": command}


def request_master(enabled: bool) -> List[Dict[str, Any]]:
    """Apply to every terminal; disconnected ones are skipped and reported."""
    return [request_algo(t["id"], enabled) for t in terminal_service.list_terminals()]


def request_trade_command(
    terminal_id: int, cmd_type: str, payload: Optional[Dict[str, Any]] = None
) -> Dict[str, Any]:
    """Queue a trade command (CLOSE_ALL or SET_ALL_SL) for a connected terminal."""
    terminal = terminal_service.get_terminal(terminal_id)
    if not terminal:
        return {"terminal_id": terminal_id, "status": "not_found"}
    if not terminal["is_connected"]:
        return {"terminal_id": terminal_id, "terminal_name": terminal["name"], "status": "disconnected"}

    payload_str = json.dumps(payload, separators=(",", ":")) if payload else ""
    with get_db_connection() as conn:
        same = conn.execute(
            "SELECT * FROM commands WHERE terminal_id=? AND type=? AND payload=? AND status IN ('pending','sent')",
            (terminal_id, cmd_type, payload_str),
        ).fetchone()
        if same:
            return {
                "terminal_id": terminal_id,
                "terminal_name": terminal["name"],
                "status": "duplicate",
                "command": dict(same),
            }
        cur = conn.execute(
            "INSERT INTO commands (terminal_id, type, target_state, status, payload, created_at) "
            "VALUES (?, ?, 0, 'pending', ?, ?)",
            (terminal_id, cmd_type, payload_str, _iso()),
        )
        conn.commit()
        command = _get(conn, cur.lastrowid)
    return {
        "terminal_id": terminal_id,
        "terminal_name": terminal["name"],
        "status": "queued",
        "command": command,
    }


def request_master_close_all() -> List[Dict[str, Any]]:
    """Queue CLOSE_ALL on every terminal; disconnected ones are skipped."""
    return [request_trade_command(t["id"], "CLOSE_ALL") for t in terminal_service.list_terminals()]


def fetch_for_heartbeat(terminal_id: int) -> List[Dict[str, Any]]:
    """Commands to deliver in the heartbeat response."""
    resend_cutoff = _iso(_now() - timedelta(seconds=RESEND_AFTER_SECONDS))
    with get_db_connection() as conn:
        rows = conn.execute(
            """SELECT * FROM commands WHERE terminal_id=?
               AND (status='pending' OR (status='sent' AND sent_at < ?)) ORDER BY id""",
            (terminal_id, resend_cutoff),
        ).fetchall()
        if rows:
            ids = [r["id"] for r in rows]
            conn.execute(
                f"UPDATE commands SET status='sent', sent_at=? WHERE id IN ({','.join('?' * len(ids))})",
                (_iso(), *ids),
            )
            conn.commit()
    out = []
    for r in rows:
        item: Dict[str, Any] = {"id": r["id"], "type": r["type"]}
        raw_payload = r["payload"] if "payload" in r.keys() else ""
        if raw_payload:
            try:
                item.update(json.loads(raw_payload))
            except ValueError:
                pass
        out.append(item)
    return out


def acknowledge(terminal_id: int, ack: CommandAck) -> Optional[Dict[str, Any]]:
    """Process EA acknowledgement. Returns None for unknown/duplicate/late acks."""
    with get_db_connection() as conn:
        cmd = conn.execute(
            "SELECT * FROM commands WHERE id=? AND terminal_id=? AND status IN ('pending','sent')",
            (ack.command_id, terminal_id),
        ).fetchone()
        if not cmd:
            return None  # duplicate ack -> no duplicate notification
        if cmd["type"] in ("ALGO_ON", "ALGO_OFF"):
            verified = ack.success and (ack.algo_enabled == bool(cmd["target_state"]))
            if verified:
                status, message = "executed", ""
            elif ack.success:
                status, message = "failed", "Verification failed: EA state does not match requested state"
            else:
                status, message = "failed", ack.message or "EA reported failure"
        else:
            if ack.success:
                status, message = "executed", ack.message or ""
            else:
                status, message = "failed", ack.message or "EA reported failure"
        conn.execute(
            "UPDATE commands SET status=?, message=?, acked_at=? WHERE id=?",
            (status, message, _iso(), cmd["id"]),
        )
        # The EA's measured state is the source of truth
        conn.execute(
            "UPDATE terminals SET algo_enabled=? WHERE id=?",
            (int(ack.algo_enabled), terminal_id),
        )
        conn.commit()
        return _get(conn, cmd["id"])


def expire_stale() -> List[Dict[str, Any]]:
    cutoff = _iso(_now() - timedelta(seconds=EXPIRE_AFTER_SECONDS))
    with get_db_connection() as conn:
        rows = conn.execute(
            "SELECT * FROM commands WHERE status IN ('pending','sent') AND created_at < ?",
            (cutoff,),
        ).fetchall()
        if rows:
            ids = [r["id"] for r in rows]
            conn.execute(
                f"UPDATE commands SET status='expired', message='EA did not respond in time' "
                f"WHERE id IN ({','.join('?' * len(ids))})",
                ids,
            )
            conn.commit()
        return [_get(conn, r["id"]) for r in rows]
