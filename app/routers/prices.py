"""Dashboard-facing live prices and watchlist endpoints."""

from datetime import datetime, timezone

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field

from app.auth import verify_dashboard_user
from app.services import price_service, terminal_service

router = APIRouter(
    prefix="/api",
    tags=["Prices"],
    dependencies=[Depends(verify_dashboard_user)],
)


class SymbolIn(BaseModel):
    symbol: str = Field(min_length=1, max_length=30)


@router.get("/prices")
async def live_prices():
    """One row per watchlist symbol, with source terminal and live/stale flag."""
    cache = price_service.get_prices()
    names = {t["id"]: t for t in terminal_service.list_terminals()}
    now = datetime.now(timezone.utc)
    rows = []
    for sym in price_service.get_watch_symbols():
        p = cache.get(sym)
        if not p:
            rows.append({"symbol": sym, "bid": None, "ask": None, "terminal_name": None, "live": False})
            continue
        term = names.get(p["terminal_id"])
        age = (now - datetime.fromisoformat(p["received_at"])).total_seconds()
        rows.append({
            **p,
            "terminal_name": term["name"] if term else None,
            "live": bool(term and term["is_connected"] and age <= price_service.LIVE_SECONDS),
        })
    return rows


@router.get("/watchlist")
async def get_watchlist():
    return price_service.get_watch_symbols()


@router.post("/watchlist", status_code=201)
async def add_to_watchlist(body: SymbolIn):
    try:
        symbol = price_service.add_symbol(body.symbol)
    except ValueError as e:
        raise HTTPException(422, str(e))
    return {"symbol": symbol}


@router.delete("/watchlist/{symbol}")
async def remove_from_watchlist(symbol: str):
    if not price_service.remove_symbol(symbol):
        raise HTTPException(404, "Symbol not in watchlist")
    return {"ok": True}
