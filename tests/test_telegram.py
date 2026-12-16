"""Telegram service/endpoint tests (network is mocked)."""

import time

import pytest
from fastapi.testclient import TestClient

from app.config import settings
from app.main import app
from app.services import telegram_service

AUTH = (settings.dashboard_username, settings.dashboard_password)
KEY = {"X-API-Key": settings.api_key}


@pytest.fixture()
def c(tmp_path, monkeypatch):
    monkeypatch.setattr(settings, "database_path", str(tmp_path / "tg.db"))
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


def test_requires_auth(c):
    assert c.get("/api/telegram").status_code == 401


def test_status_masks_chat_and_prefs_roundtrip(c):
    s = c.get("/api/telegram", auth=AUTH).json()
    assert s["active"] is True
    assert "555666777" not in str(s)
    assert s["prefs"]["notify_algo"] is True

    s = c.put("/api/telegram/prefs", json={"notify_algo": False}, auth=AUTH).json()
    assert s["prefs"]["notify_algo"] is False
    assert s["prefs"]["notify_disconnect"] is True
    assert c.get("/api/telegram", auth=AUTH).json()["prefs"]["notify_algo"] is False


def test_test_message(c):
    r = c.post("/api/telegram/test", auth=AUTH).json()
    assert r["ok"] is True
    assert "test message" in c.sent[0].lower()


def test_unconfigured_test_reports_error(c, monkeypatch):
    monkeypatch.setattr(settings, "telegram_bot_token", "")
    r = c.post("/api/telegram/test", auth=AUTH).json()
    assert r["ok"] is False and ".env" in r["error"]


def wait_for(c, text, timeout=3.0):
    end = time.time() + timeout
    while time.time() < end:
        if any(text in m for m in c.sent):
            return True
        time.sleep(0.05)
    return False


def test_command_ack_and_connect_notify(c):
    t = c.post("/api/terminals", json={"name": "Main"}, auth=AUTH).json()
    h = {**KEY, "X-Terminal-Token": t["token"]}
    c.post("/api/mt5/heartbeat", json={"algo_enabled": True}, headers=h)
    c.post(f"/api/terminals/{t['id']}/close-all", auth=AUTH)
    hb = c.post("/api/mt5/heartbeat", json={"algo_enabled": True}, headers=h).json()
    cid = hb["commands"][0]["id"]
    c.post("/api/mt5/commands/ack",
           json={"command_id": cid, "success": True, "algo_enabled": True, "message": "Closed 3"}, headers=h)
    assert wait_for(c, "Closed 3")
    joined = "\n".join(c.sent)
    assert "connected" in joined
    assert "Close All Trades" in joined and "Closed 3" in joined


def test_algo_notify_pref_off_silences(c):
    c.put("/api/telegram/prefs", json={"notify_algo": False}, auth=AUTH)
    t = c.post("/api/terminals", json={"name": "Q"}, auth=AUTH).json()
    h = {**KEY, "X-Terminal-Token": t["token"]}
    c.post("/api/mt5/heartbeat", json={"algo_enabled": True}, headers=h)
    c.sent.clear()
    c.post(f"/api/terminals/{t['id']}/close-all", auth=AUTH)
    hb = c.post("/api/mt5/heartbeat", json={"algo_enabled": True}, headers=h).json()
    c.post("/api/mt5/commands/ack",
           json={"command_id": hb["commands"][0]["id"], "success": True, "algo_enabled": True}, headers=h)
    time.sleep(0.5)
    assert not any("Close All" in m for m in c.sent)
