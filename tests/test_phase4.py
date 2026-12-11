"""Phase 4 tests: individual/master algo control, ack verification, duplicates, terminal path."""

import pytest
from fastapi.testclient import TestClient

from app.config import settings
from app.main import app
from app.services import algo_service

AUTH = (settings.dashboard_username, settings.dashboard_password)
KEY = {"X-API-Key": settings.api_key}


@pytest.fixture()
def c(tmp_path, monkeypatch):
    monkeypatch.setattr(settings, "database_path", str(tmp_path / "t4.db"))
    with TestClient(app) as client:
        yield client


def make_terminal(c, name, connected=True, algo=False):
    t = c.post("/api/terminals", json={"name": name}, auth=AUTH).json()
    h = {**KEY, "X-Terminal-Token": t["token"]}
    if connected:
        c.post("/api/mt5/heartbeat", json={"algo_enabled": algo}, headers=h)
    return t, h


def ack(c, h, cmd_id, state, success=True):
    return c.post("/api/mt5/commands/ack",
                  json={"command_id": cmd_id, "success": success, "algo_enabled": state}, headers=h)


def term(c, tid):
    return next(t for t in c.get("/api/terminals", auth=AUTH).json() if t["id"] == tid)


def test_endpoints_require_auth(c):
    assert c.post("/api/terminals/1/algo", json={"enabled": True}).status_code == 401
    assert c.post("/api/algo/master", json={"enabled": True}).status_code == 401
    assert c.post("/api/mt5/commands/ack", json={"command_id": 1, "success": True, "algo_enabled": True}).status_code == 401


def test_full_command_cycle_with_verification(c):
    t, h = make_terminal(c, "A", algo=False)
    r = c.post(f"/api/terminals/{t['id']}/algo", json={"enabled": True}, auth=AUTH).json()
    assert r["status"] == "queued"

    hb = c.post("/api/mt5/heartbeat", json={"algo_enabled": False}, headers=h).json()
    assert hb["commands"] == [{"id": r["command"]["id"], "type": "ALGO_ON"}]

    assert ack(c, h, r["command"]["id"], True).json()["status"] == "executed"
    assert term(c, t["id"])["algo_enabled"] is True
    assert algo_service.get_command(r["command"]["id"])["status"] == "executed"


def test_duplicate_command_not_queued_twice(c):
    t, _ = make_terminal(c, "A")
    first = c.post(f"/api/terminals/{t['id']}/algo", json={"enabled": True}, auth=AUTH).json()
    second = c.post(f"/api/terminals/{t['id']}/algo", json={"enabled": True}, auth=AUTH).json()
    assert second["status"] == "duplicate" and second["command"]["id"] == first["command"]["id"]
    assert len(c.get("/api/commands", auth=AUTH).json()) == 1


def test_duplicate_ack_ignored(c):
    t, h = make_terminal(c, "A")
    cid = c.post(f"/api/terminals/{t['id']}/algo", json={"enabled": True}, auth=AUTH).json()["command"]["id"]
    assert ack(c, h, cid, True).json()["status"] == "executed"
    assert ack(c, h, cid, True).json().get("ignored") is True  # no second notification


def test_state_mismatch_marks_failed(c):
    t, h = make_terminal(c, "A")
    cid = c.post(f"/api/terminals/{t['id']}/algo", json={"enabled": True}, auth=AUTH).json()["command"]["id"]
    # EA claims success but measured state is still OFF -> verification fails
    assert ack(c, h, cid, False).json()["status"] == "failed"
    assert term(c, t["id"])["algo_enabled"] is False


def test_already_in_state_and_disconnected(c):
    t, _ = make_terminal(c, "A", algo=True)
    assert c.post(f"/api/terminals/{t['id']}/algo", json={"enabled": True}, auth=AUTH).json()["status"] == "already"
    d, _ = make_terminal(c, "D", connected=False)
    assert c.post(f"/api/terminals/{d['id']}/algo", json={"enabled": True}, auth=AUTH).status_code == 409


def test_opposite_command_supersedes(c):
    t, _ = make_terminal(c, "A", algo=False)
    on = c.post(f"/api/terminals/{t['id']}/algo", json={"enabled": True}, auth=AUTH).json()["command"]["id"]
    # user changes mind before EA picks it up: current state OFF == target OFF -> but ON in flight gets cancelled? 
    c.post("/api/mt5/heartbeat", json={"algo_enabled": True}, headers={**KEY, "X-Terminal-Token": t["token"]})
    off = c.post(f"/api/terminals/{t['id']}/algo", json={"enabled": False}, auth=AUTH).json()
    assert off["status"] == "queued"
    assert algo_service.get_command(on)["status"] == "cancelled"


def test_master_control(c):
    a, ha = make_terminal(c, "A", algo=False)
    b, hb = make_terminal(c, "B", algo=True)   # already ON
    d, _ = make_terminal(c, "D", connected=False)
    r = c.post("/api/algo/master", json={"enabled": True}, auth=AUTH).json()
    assert r["summary"] == {"queued": 1, "already": 1, "disconnected": 1}
    assert len(c.post("/api/mt5/heartbeat", json={}, headers=ha).json()["commands"]) == 1
    assert c.post("/api/mt5/heartbeat", json={}, headers=hb).json()["commands"] == []


def test_stale_commands_expire(c, monkeypatch):
    t, _ = make_terminal(c, "A")
    cid = c.post(f"/api/terminals/{t['id']}/algo", json={"enabled": True}, auth=AUTH).json()["command"]["id"]
    monkeypatch.setattr(algo_service, "EXPIRE_AFTER_SECONDS", -1)
    assert [x["id"] for x in algo_service.expire_stale()] == [cid]
    assert algo_service.get_command(cid)["status"] == "expired"


def test_terminal_path_create_update(c):
    t = c.post("/api/terminals", json={"name": "P", "path": '"C:\\MT5\\terminal64.exe"'}, auth=AUTH).json()
    assert t["path"] == "C:\\MT5\\terminal64.exe" and t["path_exists"] is False
    u = c.put(f"/api/terminals/{t['id']}", json={"path": "D:\\Other\\terminal64.exe"}, auth=AUTH).json()
    assert u["path"] == "D:\\Other\\terminal64.exe" and u["name"] == "P"
    assert c.put(f"/api/terminals/{t['id']}", json={"name": "P2"}, auth=AUTH).json()["path"] == "D:\\Other\\terminal64.exe"
