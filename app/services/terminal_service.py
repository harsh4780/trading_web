"""Terminal Management service: registration, listing, heartbeat, connection state."""

import os
import secrets
import sqlite3
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, List, Optional

from app.config import settings
from app.database import get_db_connection
from app.models.schemas import HeartbeatPayload


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _row_to_dict(row: sqlite3.Row, include_token: bool = False) -> Dict[str, Any]:
    d = dict(row)
    # Live status is derived from the last heartbeat, so it is correct even
    # if the background monitor has not run yet.
    connected = False
    if d.get("last_heartbeat"):
        age = _now() - datetime.fromisoformat(d["last_heartbeat"])
        connected = age <= timedelta(seconds=settings.terminal_timeout_seconds)
    d["is_connected"] = connected
    d["algo_enabled"] = bool(d["algo_enabled"])
    d["path"] = d.get("path") or ""
    d["path_exists"] = bool(d["path"]) and os.path.exists(d["path"])
    if not include_token:
        d["token"] = d["token"][:6] + "..."
    return d


def list_terminals() -> List[Dict[str, Any]]:
    with get_db_connection() as conn:
        rows = conn.execute("SELECT * FROM terminals ORDER BY id").fetchall()
    return [_row_to_dict(r) for r in rows]


def get_terminal(terminal_id: int, include_token: bool = False) -> Optional[Dict[str, Any]]:
    with get_db_connection() as conn:
        row = conn.execute("SELECT * FROM terminals WHERE id = ?", (terminal_id,)).fetchone()
    return _row_to_dict(row, include_token) if row else None


def create_terminal(name: str, path: str = "") -> Dict[str, Any]:
    """Register a terminal. Returns the record including its full token (shown once)."""
    token = secrets.token_urlsafe(24)
    with get_db_connection() as conn:
        cur = conn.execute(
            "INSERT INTO terminals (name, token, path) VALUES (?, ?, ?)",
            (name.strip(), token, path.strip().strip('"')),
        )
        conn.commit()
        new_id = cur.lastrowid
    return get_terminal(new_id, include_token=True)


def update_terminal(
    terminal_id: int, name: Optional[str] = None, path: Optional[str] = None
) -> Optional[Dict[str, Any]]:
    sets, params = [], []
    if name is not None:
        sets.append("name = ?")
        params.append(name.strip())
    if path is not None:
        sets.append("path = ?")
        params.append(path.strip().strip('"'))
    with get_db_connection() as conn:
        if sets:
            cur = conn.execute(
                f"UPDATE terminals SET {', '.join(sets)} WHERE id = ?", (*params, terminal_id)
            )
            conn.commit()
            if cur.rowcount == 0:
                return None
    return get_terminal(terminal_id)


def delete_terminal(terminal_id: int) -> bool:
    with get_db_connection() as conn:
        cur = conn.execute("DELETE FROM terminals WHERE id = ?", (terminal_id,))
        conn.commit()
        return cur.rowcount > 0


def regenerate_token(terminal_id: int) -> Optional[Dict[str, Any]]:
    token = secrets.token_urlsafe(24)
    with get_db_connection() as conn:
        cur = conn.execute("UPDATE terminals SET token = ? WHERE id = ?", (token, terminal_id))
        conn.commit()
        if cur.rowcount == 0:
            return None
    return get_terminal(terminal_id, include_token=True)


def find_by_token(token: str) -> Optional[sqlite3.Row]:
    with get_db_connection() as conn:
        return conn.execute("SELECT * FROM terminals WHERE token = ?", (token,)).fetchone()


def record_heartbeat(terminal_id: int, payload: HeartbeatPayload) -> bool:
    """Store heartbeat + account info. Returns True if the terminal was previously
    disconnected (i.e. this heartbeat is a reconnection)."""
    floating = payload.floating_pnl if payload.floating_pnl is not None else round(payload.equity - payload.balance, 2)
    with get_db_connection() as conn:
        prev = conn.execute(
            "SELECT is_connected FROM terminals WHERE id = ?", (terminal_id,)
        ).fetchone()
        was_connected = bool(prev["is_connected"]) if prev else False
        conn.execute(
            """UPDATE terminals SET account_login=?, account_name=?, broker=?, server=?,
               currency=?, balance=?, equity=?, floating_pnl=?, sl_risk=?,
               open_positions=?, no_sl_positions=?, trend=?,
               tb_px=?, tb_pnl=?, tb_n=?, ts_px=?, ts_pnl=?, ts_n=?, ff_px=?, ff_pnl=?,
               is_connected=1, last_heartbeat=?,
               algo_enabled = COALESCE(?, algo_enabled)
               WHERE id=?""",
            (
                payload.account_login or "",
                payload.account_name or "",
                payload.broker or "",
                payload.server or "",
                payload.currency or "",
                payload.balance,
                payload.equity,
                floating,
                payload.sl_risk,
                payload.open_positions,
                payload.no_sl_positions,
                (payload.trend or "").strip().upper()[:10],
                payload.tb_px, payload.tb_pnl, payload.tb_n,
                payload.ts_px, payload.ts_pnl, payload.ts_n,
                payload.ff_px, payload.ff_pnl,
                _now().isoformat(),
                None if payload.algo_enabled is None else int(payload.algo_enabled),
                terminal_id,
            ),
        )
        conn.commit()
    return not was_connected


def mark_stale_disconnected() -> List[Dict[str, Any]]:
    """Flag terminals whose heartbeat timed out. Returns the ones newly disconnected."""
    cutoff = (_now() - timedelta(seconds=settings.terminal_timeout_seconds)).isoformat()
    with get_db_connection() as conn:
        rows = conn.execute(
            "SELECT * FROM terminals WHERE is_connected = 1 AND (last_heartbeat IS NULL OR last_heartbeat < ?)",
            (cutoff,),
        ).fetchall()
        if rows:
            ids = [r["id"] for r in rows]
            conn.execute(
                f"UPDATE terminals SET is_connected = 0 WHERE id IN ({','.join('?' * len(ids))})",
                ids,
            )
            conn.commit()
    return [dict(r) for r in rows]


def summary_counts() -> Dict[str, Any]:
    terminals = list_terminals()
    connected = [t for t in terminals if t["is_connected"]]
    return {
        "total_terminals": len(terminals),
        "connected_terminals": len(connected),
        "algo_enabled_count": sum(1 for t in connected if t["algo_enabled"]),
        "total_floating_pnl": round(sum(float(t.get("floating_pnl") or 0.0) for t in connected), 2),
        "total_sl_risk": round(sum(float(t.get("sl_risk") or 0.0) for t in connected), 2),
        "total_open_positions": sum(int(t.get("open_positions") or 0) for t in connected),
    }
