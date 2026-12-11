"""Phase 3 tests: tick ingestion, watch symbols, price API, algo state reporting."""

import pytest
from fastapi.testclient import TestClient

from app.config import settings
from app.main import app
from app.services import price_service

AUTH = (settings.dashboard_username, settings.dashboard_password)
KEY = {"X-API-Key": settings.api_key}


@pytest.fixture()
def ctx(tmp_path, monkeypatch):
    monkeypatch.setattr(settings, "database_path", str(tmp_path / "t3.db"))
    price_service.clear()
    with TestClient(app) as c:
        t = c.post("/api/terminals", json={"name": "EA"}, auth=AUTH).json()
        yield c, {**KEY, "X-Terminal-Token": t["token"]}


def test_heartbeat_returns_watch_symbols(ctx):
    c, h = ctx
    r = c.post("/api/mt5/heartbeat", json={}, headers=h).json()
    assert "XAUUSD" in r["watch_symbols"] and r["commands"] == []


def test_ticks_require_auth(ctx):
    c, _ = ctx
    body = {"ticks": [{"symbol": "XAUUSD", "bid": 1, "ask": 2}]}
    assert c.post("/api/mt5/ticks", json=body).status_code == 401
    assert c.get("/api/prices").status_code == 401


def test_ticks_update_price_cache_and_api(ctx):
    c, h = ctx
    c.post("/api/mt5/heartbeat", json={}, headers=h)  # terminal must be connected for "live"
    body = {"ticks": [{"symbol": "xauusd", "bid": 2650.1, "ask": 2650.4, "time": 1}]}
    assert c.post("/api/mt5/ticks", json=body, headers=h).json()["received"] == 1
    prices = {p["symbol"]: p for p in c.get("/api/prices", auth=AUTH).json()}
    assert prices["XAUUSD"]["bid"] == 2650.1 and prices["XAUUSD"]["live"] is True
    # newer tick overwrites
    c.post("/api/mt5/ticks", json={"ticks": [{"symbol": "XAUUSD", "bid": 2651, "ask": 2651.3}]}, headers=h)
    assert {p["symbol"]: p for p in c.get("/api/prices", auth=AUTH).json()}["XAUUSD"]["bid"] == 2651


def test_invalid_ticks_rejected(ctx):
    c, h = ctx
    bad = {"ticks": [{"symbol": "XAUUSD", "bid": -1, "ask": 2}]}
    assert c.post("/api/mt5/ticks", json=bad, headers=h).status_code == 422


def test_ticks_broadcast_over_websocket(ctx):
    c, h = ctx
    with c.websocket_connect("/ws") as ws:
        ws.receive_json()  # welcome
        c.post("/api/mt5/ticks", json={"ticks": [{"symbol": "EURUSD", "bid": 1.08, "ask": 1.081}]}, headers=h)
        msg = ws.receive_json()
        assert msg["type"] == "ticks" and msg["ticks"][0]["symbol"] == "EURUSD"


def test_heartbeat_reports_actual_algo_state(ctx):
    c, h = ctx
    c.post("/api/mt5/heartbeat", json={"algo_enabled": True}, headers=h)
    assert c.get("/api/terminals", auth=AUTH).json()[0]["algo_enabled"] is True
    c.post("/api/mt5/heartbeat", json={"algo_enabled": False}, headers=h)
    assert c.get("/api/terminals", auth=AUTH).json()[0]["algo_enabled"] is False
