"""Event log tests."""

import pytest
from fastapi.testclient import TestClient

from app.config import settings
from app.main import app

AUTH = (settings.dashboard_username, settings.dashboard_password)
KEY = {"X-API-Key": settings.api_key}


@pytest.fixture()
def c(tmp_path, monkeypatch):
    monkeypatch.setattr(settings, "database_path", str(tmp_path / "log.db"))
    monkeypatch.setattr(settings, "telegram_enabled", False)
    with TestClient(app) as client:
        yield client


def test_logs_require_auth(c):
    assert c.get("/api/logs").status_code == 401


def test_failed_command_is_logged_and_filterable_and_clearable(c):
    t = c.post("/api/terminals", json={"name": "Main"}, auth=AUTH).json()
    h = {**KEY, "X-Terminal-Token": t["token"]}
    c.post("/api/mt5/heartbeat", json={"algo_enabled": True}, headers=h)
    c.post(f"/api/terminals/{t['id']}/set-sl", json={"sl": 100.5}, auth=AUTH)
    hb = c.post("/api/mt5/heartbeat", json={"algo_enabled": True}, headers=h).json()
    c.post("/api/mt5/commands/ack",
           json={"command_id": hb["commands"][0]["id"], "success": False,
                 "algo_enabled": True, "message": "SL updated on 0, failed 2"}, headers=h)

    errors = c.get("/api/logs?level=error", auth=AUTH).json()
    assert len(errors) == 1
    assert errors[0]["terminal_name"] == "Main"
    assert "SET_ALL_SL failed" in errors[0]["message"] and "failed 2" in errors[0]["message"]

    assert c.delete("/api/logs", auth=AUTH).json()["deleted"] >= 1
    assert c.get("/api/logs", auth=AUTH).json() == []
