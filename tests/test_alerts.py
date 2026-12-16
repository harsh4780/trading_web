"""Phase 5 tests: Price Alerts CRUD, watch_symbols union, tick trigger, history, Telegram."""

import time

import pytest
from fastapi.testclient import TestClient

from app.config import settings
from app.main import app
from app.services import price_service, telegram_service

AUTH = (settings.dashboard_username, settings.dashboard_password)
KEY = {"X-API-Key": settings.api_key}


@pytest.fixture()
def c(tmp_path, monkeypatch):
    price_service.clear()
    monkeypatch.setattr(settings, "database_path", str(tmp_path / "alerts.db"))
    monkeypatch.setattr(settings, "telegram_bot_token", "123:abc")
    monkeypatch.setattr(settings, "telegram_chat_id", "555666777")
    monkeypatch.setattr(settings, "telegram_enabled", True)
    sent = []

    async def fake_post(text):
        sent.append(text)
        return {"ok": True}

    monkeypatch.setattr(telegram_service, "_post", fake_post)
    with TestClient(app) as client:
        client.sent = sent
        yield client
    price_service.clear()


def make_terminal(c, name="T1"):
    t = c.post("/api/terminals", json={"name": name}, auth=AUTH).json()
    h = {**KEY, "X-Terminal-Token": t["token"]}
    c.post("/api/mt5/heartbeat", json={"algo_enabled": True}, headers=h)
    return t, h


def wait_for(c, text, timeout=3.0):
    end = time.time() + timeout
    while time.time() < end:
        if any(text in m for m in c.sent):
            return True
        time.sleep(0.05)
    return False


def test_alerts_require_auth(c):
    assert c.get("/api/alerts").status_code == 401
    assert c.post("/api/alerts", json={"symbol": "USTEC", "condition": "above", "target_price": 20000}).status_code == 401


def test_alert_adds_symbol_to_heartbeat_and_triggers_once(c):
    _, h = make_terminal(c)
    c.sent.clear()

    a = c.post(
        "/api/alerts",
        json={"symbol": "ustec", "condition": "above", "target_price": 20000.0, "notify": "both"},
        auth=AUTH,
    )
    assert a.status_code == 201
    alert = a.json()
    assert alert["symbol"] == "USTEC"
    assert alert["status"] == "active"

    # Heartbeat includes USTEC in watch_symbols even though it wasn't added to watchlist
    hb = c.post("/api/mt5/heartbeat", json={"algo_enabled": True}, headers=h).json()
    assert "USTEC" in hb["watch_symbols"]

    # Tick below target -> should not trigger
    c.post("/api/mt5/ticks", json={"ticks": [{"symbol": "USTEC", "bid": 19950.0, "ask": 19951.0}]}, headers=h)
    assert c.get("/api/alerts", auth=AUTH).json()[0]["status"] == "active"
    assert c.get("/api/alerts/history", auth=AUTH).json() == []

    # Tick at/above target -> triggers once + notifies Telegram + records history
    c.post("/api/mt5/ticks", json={"ticks": [{"symbol": "USTEC", "bid": 20010.5, "ask": 20011.5}]}, headers=h)
    assert wait_for(c, "Price Alert Hit: USTEC")

    # Second tick above target -> must NOT double-trigger
    c.post("/api/mt5/ticks", json={"ticks": [{"symbol": "USTEC", "bid": 20050.0, "ask": 20051.0}]}, headers=h)
    history = c.get("/api/alerts/history", auth=AUTH).json()
    assert len(history) == 1
    assert history[0]["triggered_price"] == 20010.5

    summary = c.get("/api/dashboard/summary", auth=AUTH).json()
    assert summary["active_alerts"] == 0
    assert summary["triggered_alerts_today"] == 1


def test_website_only_does_not_send_telegram_and_rearm_works(c):
    _, h = make_terminal(c)
    c.sent.clear()

    alert = c.post(
        "/api/alerts",
        json={"symbol": "XAUUSD", "condition": "below", "target_price": 2600.0, "notify": "website"},
        auth=AUTH,
    ).json()

    c.post("/api/mt5/ticks", json={"ticks": [{"symbol": "XAUUSD", "bid": 2595.0, "ask": 2595.5}]}, headers=h)
    time.sleep(0.3)
    assert not any("XAUUSD" in m for m in c.sent)
    assert c.get("/api/alerts", auth=AUTH).json()[0]["status"] == "triggered"

    # Re-arm via toggle
    rearmed = c.post(f"/api/alerts/{alert['id']}/toggle", auth=AUTH).json()
    assert rearmed["status"] == "active"

    # Pause via toggle
    paused = c.post(f"/api/alerts/{alert['id']}/toggle", auth=AUTH).json()
    assert paused["status"] == "disabled"

    # Delete alert & clear history
    assert c.delete(f"/api/alerts/{alert['id']}", auth=AUTH).status_code == 200
    assert c.delete("/api/alerts/history", auth=AUTH).json()["deleted"] == 1
    assert c.get("/api/alerts/history", auth=AUTH).json() == []
