"""Phase 2 tests: terminal registration, heartbeat auth, connection status, timeout."""

import time

import pytest
from fastapi.testclient import TestClient

from app.config import settings
from app.main import app

AUTH = (settings.dashboard_username, settings.dashboard_password)
KEY = {"X-API-Key": settings.api_key}


@pytest.fixture()
def client(tmp_path, monkeypatch):
    """Isolated temp database per test."""
    monkeypatch.setattr(settings, "database_path", str(tmp_path / "test.db"))
    monkeypatch.setattr(settings, "terminal_timeout_seconds", 2)
    with TestClient(app) as c:
        yield c


def _register(client, name="T1"):
    r = client.post("/api/terminals", json={"name": name}, auth=AUTH)
    assert r.status_code == 201
    return r.json()


def test_terminal_endpoints_require_auth(client):
    assert client.get("/api/terminals").status_code == 401
    assert client.post("/api/terminals", json={"name": "x"}).status_code == 401


def test_register_list_rename_delete(client):
    t = _register(client)
    assert len(t["token"]) > 20 and t["is_connected"] is False

    listed = client.get("/api/terminals", auth=AUTH).json()
    assert len(listed) == 1 and listed[0]["token"].endswith("...")  # token masked

    assert client.post("/api/terminals", json={"name": "T1"}, auth=AUTH).status_code == 409
    assert client.put(f"/api/terminals/{t['id']}", json={"name": "Renamed"}, auth=AUTH).json()["name"] == "Renamed"
    assert client.delete(f"/api/terminals/{t['id']}", auth=AUTH).status_code == 200
    assert client.get("/api/terminals", auth=AUTH).json() == []


def test_heartbeat_requires_both_credentials(client):
    t = _register(client)
    assert client.post("/api/mt5/heartbeat", json={}).status_code == 401
    assert client.post("/api/mt5/heartbeat", json={}, headers=KEY).status_code == 401
    bad = {**KEY, "X-Terminal-Token": "wrong"}
    assert client.post("/api/mt5/heartbeat", json={}, headers=bad).status_code == 401
    ok = {**KEY, "X-Terminal-Token": t["token"]}
    assert client.post("/api/mt5/heartbeat", json={}, headers=ok).status_code == 200


def test_heartbeat_connects_and_timeout_disconnects(client):
    t = _register(client)
    h = {**KEY, "X-Terminal-Token": t["token"]}
    client.post(
        "/api/mt5/heartbeat",
        json={"account_login": "12345", "account_name": "John", "broker": "Demo", "balance": 1000, "equity": 1010},
        headers=h,
    )
    term = client.get("/api/terminals", auth=AUTH).json()[0]
    assert term["is_connected"] is True and term["account_login"] == "12345"
    summary = client.get("/api/dashboard/summary", auth=AUTH).json()
    assert summary["total_terminals"] == 1 and summary["connected_terminals"] == 1

    time.sleep(2.5)  # exceed timeout -> disconnected, even before monitor runs
    assert client.get("/api/terminals", auth=AUTH).json()[0]["is_connected"] is False

    client.post("/api/mt5/heartbeat", json={}, headers=h)  # auto-reconnect
    assert client.get("/api/terminals", auth=AUTH).json()[0]["is_connected"] is True


def test_terminals_persist_across_restart(tmp_path, monkeypatch):
    monkeypatch.setattr(settings, "database_path", str(tmp_path / "p.db"))
    with TestClient(app) as c:
        c.post("/api/terminals", json={"name": "Keep"}, auth=AUTH)
    with TestClient(app) as c:
        assert [t["name"] for t in c.get("/api/terminals", auth=AUTH).json()] == ["Keep"]
