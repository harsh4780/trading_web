"""Watchlist tests: user-selected symbols are streamed and shown with live prices."""

import pytest
from fastapi.testclient import TestClient

from app.config import settings
from app.main import app
from app.services import price_service

AUTH = (settings.dashboard_username, settings.dashboard_password)
KEY = {"X-API-Key": settings.api_key}


@pytest.fixture()
def ctx(tmp_path, monkeypatch):
    monkeypatch.setattr(settings, "database_path", str(tmp_path / "w.db"))
    price_service.clear()
    with TestClient(app) as c:
        t = c.post("/api/terminals", json={"name": "EA"}, auth=AUTH).json()
        yield c, {**KEY, "X-Terminal-Token": t["token"]}


def test_watchlist_requires_auth(ctx):
    c, _ = ctx
    assert c.get("/api/watchlist").status_code == 401
    assert c.post("/api/watchlist", json={"symbol": "GBPUSD"}).status_code == 401


def test_add_symbol_reaches_ea_and_shows_in_prices(ctx):
    c, h = ctx
    assert c.post("/api/watchlist", json={"symbol": " gbpjpy "}, auth=AUTH).status_code == 201
    assert "GBPJPY" in c.post("/api/mt5/heartbeat", json={}, headers=h).json()["watch_symbols"]

    row = next(p for p in c.get("/api/prices", auth=AUTH).json() if p["symbol"] == "GBPJPY")
    assert row["bid"] is None and row["live"] is False  # waiting for first tick

    c.post("/api/mt5/ticks", json={"ticks": [{"symbol": "GBPJPY", "bid": 190.1, "ask": 190.2}]}, headers=h)
    row = next(p for p in c.get("/api/prices", auth=AUTH).json() if p["symbol"] == "GBPJPY")
    assert row["bid"] == 190.1 and row["live"] is True and row["terminal_name"] == "EA"


def test_remove_symbol_and_validation(ctx):
    c, h = ctx
    assert c.post("/api/watchlist", json={"symbol": "bad symbol!"}, auth=AUTH).status_code == 422
    assert c.delete("/api/watchlist/XAUUSD", auth=AUTH).status_code == 200
    assert "XAUUSD" not in c.post("/api/mt5/heartbeat", json={}, headers=h).json()["watch_symbols"]
    assert c.delete("/api/watchlist/XAUUSD", auth=AUTH).status_code == 404
