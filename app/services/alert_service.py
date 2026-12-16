"""Price Alert Engine (Phase 5): CRUD, tick evaluation, and triggered history."""

from datetime import datetime, timezone
from typing import Any, Dict, List, Optional

from app.database import get_db_connection
from app.services import price_service

VALID_CONDITIONS = ("above", "below")
VALID_NOTIFY = ("both", "website", "telegram")


def _now_iso() -> str:
    return datetime.now(timezone.utc).isoformat()


def create_alert(symbol: str, condition: str, target_price: float, notify: str = "both") -> Dict[str, Any]:
    sym = price_service.normalize(symbol)
    if not price_service.SYMBOL_RE.match(sym):
        raise ValueError("Invalid symbol. Use letters/numbers only, e.g. XAUUSD")
    if condition not in VALID_CONDITIONS:
        raise ValueError("Condition must be 'above' or 'below'")
    if target_price <= 0:
        raise ValueError("Target price must be greater than 0")
    if notify not in VALID_NOTIFY:
        raise ValueError("Notify must be 'both', 'website', or 'telegram'")

    with get_db_connection() as conn:
        cur = conn.execute(
            """INSERT INTO price_alerts (symbol, condition, target_price, notify, status)
               VALUES (?, ?, ?, ?, 'active')""",
            (sym, condition, float(target_price), notify),
        )
        conn.commit()
        row = conn.execute("SELECT * FROM price_alerts WHERE id = ?", (cur.lastrowid,)).fetchone()
    return _enrich(dict(row))


def _enrich(alert: Dict[str, Any]) -> Dict[str, Any]:
    tick = price_service.get_price(alert["symbol"])
    alert["live_price"] = tick["bid"] if tick else None
    return alert


def list_alerts() -> List[Dict[str, Any]]:
    with get_db_connection() as conn:
        rows = conn.execute(
            """SELECT * FROM price_alerts
               ORDER BY CASE status WHEN 'active' THEN 0 WHEN 'disabled' THEN 1 ELSE 2 END, id DESC"""
        ).fetchall()
    return [_enrich(dict(r)) for r in rows]


def toggle_alert(alert_id: int) -> Optional[Dict[str, Any]]:
    """Active -> disabled; disabled/triggered -> active (re-arm)."""
    with get_db_connection() as conn:
        row = conn.execute("SELECT * FROM price_alerts WHERE id = ?", (alert_id,)).fetchone()
        if not row:
            return None
        new_status = "disabled" if row["status"] == "active" else "active"
        if new_status == "active":
            conn.execute(
                "UPDATE price_alerts SET status='active', triggered_price=NULL, triggered_at=NULL WHERE id=?",
                (alert_id,),
            )
        else:
            conn.execute("UPDATE price_alerts SET status='disabled' WHERE id=?", (alert_id,))
        conn.commit()
        updated = conn.execute("SELECT * FROM price_alerts WHERE id = ?", (alert_id,)).fetchone()
    return _enrich(dict(updated))


def delete_alert(alert_id: int) -> bool:
    with get_db_connection() as conn:
        cur = conn.execute("DELETE FROM price_alerts WHERE id = ?", (alert_id,))
        conn.commit()
        return cur.rowcount > 0


def list_history(limit: int = 100) -> List[Dict[str, Any]]:
    with get_db_connection() as conn:
        rows = conn.execute(
            "SELECT * FROM alert_history ORDER BY id DESC LIMIT ?", (limit,)
        ).fetchall()
    return [dict(r) for r in rows]


def clear_history() -> int:
    with get_db_connection() as conn:
        cur = conn.execute("DELETE FROM alert_history")
        conn.commit()
        return cur.rowcount


def summary_counts() -> Dict[str, int]:
    today = datetime.now(timezone.utc).strftime("%Y-%m-%d")
    with get_db_connection() as conn:
        active = conn.execute(
            "SELECT COUNT(*) AS n FROM price_alerts WHERE status = 'active'"
        ).fetchone()["n"]
        triggered_today = conn.execute(
            "SELECT COUNT(*) AS n FROM alert_history WHERE triggered_at LIKE ?",
            (f"{today}%",),
        ).fetchone()["n"]
    return {
        "active_alerts": active,
        "triggered_alerts_today": triggered_today,
    }


def evaluate_ticks(ticks: List[Dict[str, Any]]) -> List[Dict[str, Any]]:
    """Check incoming ticks against active price alerts. Returns newly triggered alerts."""
    if not ticks:
        return []
    by_symbol = {t["symbol"]: t for t in ticks}
    symbols = list(by_symbol.keys())
    placeholders = ",".join("?" * len(symbols))

    triggered: List[Dict[str, Any]] = []
    now = _now_iso()

    with get_db_connection() as conn:
        rows = conn.execute(
            f"SELECT * FROM price_alerts WHERE status = 'active' AND symbol IN ({placeholders})",
            symbols,
        ).fetchall()
        for r in rows:
            tick = by_symbol.get(r["symbol"])
            if not tick:
                continue
            price = float(tick["bid"])
            target = float(r["target_price"])
            hit = (r["condition"] == "above" and price >= target) or (
                r["condition"] == "below" and price <= target
            )
            if not hit:
                continue

            cur = conn.execute(
                """UPDATE price_alerts
                   SET status = 'triggered', triggered_price = ?, triggered_at = ?
                   WHERE id = ? AND status = 'active'""",
                (price, now, r["id"]),
            )
            if cur.rowcount != 1:
                continue

            hcur = conn.execute(
                """INSERT INTO alert_history
                   (alert_id, symbol, condition, target_price, triggered_price, notify, triggered_at)
                   VALUES (?, ?, ?, ?, ?, ?, ?)""",
                (r["id"], r["symbol"], r["condition"], target, price, r["notify"], now),
            )
            triggered.append(
                {
                    "id": r["id"],
                    "history_id": hcur.lastrowid,
                    "symbol": r["symbol"],
                    "condition": r["condition"],
                    "target_price": target,
                    "triggered_price": price,
                    "notify": r["notify"],
                    "triggered_at": now,
                }
            )
        if triggered:
            conn.commit()
    return triggered
