"""Persistent event log (errors, failed/expired commands, disconnects) for later cross-checking."""

import logging
from typing import Any, Dict, List, Optional

from app.database import get_db_connection

logger = logging.getLogger("eventlog")
MAX_ROWS = 2000  # keep the table small; oldest rows are trimmed


def add(level: str, source: str, message: str, terminal_id: Optional[int] = None,
        terminal_name: str = "") -> None:
    """level: info | warning | error. Never raises."""
    try:
        with get_db_connection() as conn:
            conn.execute(
                "INSERT INTO event_log (level, source, terminal_id, terminal_name, message) VALUES (?, ?, ?, ?, ?)",
                (level, source, terminal_id, terminal_name or "", (message or "")[:500]),
            )
            conn.execute(
                "DELETE FROM event_log WHERE id <= (SELECT MAX(id) FROM event_log) - ?", (MAX_ROWS,)
            )
            conn.commit()
    except Exception:
        logger.exception("could not write event log")


def list_events(limit: int = 100, level: Optional[str] = None) -> List[Dict[str, Any]]:
    sql = "SELECT * FROM event_log"
    params: list = []
    if level in ("info", "warning", "error"):
        sql += " WHERE level = ?"
        params.append(level)
    sql += " ORDER BY id DESC LIMIT ?"
    params.append(limit)
    with get_db_connection() as conn:
        return [dict(r) for r in conn.execute(sql, params).fetchall()]


def clear() -> int:
    with get_db_connection() as conn:
        cur = conn.execute("DELETE FROM event_log")
        conn.commit()
        return cur.rowcount
