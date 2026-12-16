"""Live price cache fed by MT5 ticks + user-managed watchlist (persisted in SQLite)."""

import re
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional

from app.database import get_db_connection
from app.models.schemas import Tick

SYMBOL_RE = re.compile(r"^[A-Z0-9._#\-]{1,30}$")
LIVE_SECONDS = 15

# symbol -> latest tick info (in-memory; prices are ephemeral)
_prices: Dict[str, Dict[str, Any]] = {}


def normalize(symbol: str) -> str:
    return symbol.strip().upper()


# ---------------- Watchlist ----------------
def get_watch_symbols() -> List[str]:
    """Symbols EAs must stream: watchlist union symbols of active price alerts."""
    with get_db_connection() as conn:
        rows = conn.execute(
            """SELECT symbol FROM watchlist
               UNION
               SELECT symbol FROM price_alerts WHERE status = 'active'
               ORDER BY symbol"""
        ).fetchall()
    return [r["symbol"] for r in rows]


def add_symbol(symbol: str) -> str:
    s = normalize(symbol)
    if not SYMBOL_RE.match(s):
        raise ValueError("Invalid symbol. Use letters/numbers only, e.g. XAUUSD")
    with get_db_connection() as conn:
        conn.execute("INSERT OR IGNORE INTO watchlist (symbol) VALUES (?)", (s,))
        conn.commit()
    return s


def remove_symbol(symbol: str) -> bool:
    s = normalize(symbol)
    with get_db_connection() as conn:
        cur = conn.execute("DELETE FROM watchlist WHERE symbol = ?", (s,))
        conn.commit()
    _prices.pop(s, None)
    return cur.rowcount > 0


# ---------------- Ticks ----------------
def update_ticks(terminal_id: int, ticks: List[Tick]) -> List[Dict[str, Any]]:
    now = datetime.now(timezone.utc).isoformat()
    updated = []
    for t in ticks:
        entry = {
            "symbol": normalize(t.symbol),
            "bid": t.bid,
            "ask": t.ask,
            "mt5_time": t.time,
            "terminal_id": terminal_id,
            "received_at": now,
        }
        _prices[entry["symbol"]] = entry
        updated.append(entry)
    return updated


def get_prices() -> Dict[str, Dict[str, Any]]:
    return dict(_prices)


def get_price(symbol: str) -> Optional[Dict[str, Any]]:
    return _prices.get(normalize(symbol))


def clear() -> None:
    _prices.clear()
