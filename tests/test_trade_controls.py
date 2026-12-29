"""Tests for floating P&L, SL risk reporting, CLOSE_ALL, and SET_ALL_SL commands."""

import pytest
from fastapi.testclient import TestClient

from app.config import settings
from app.main import app

AUTH = (settings.dashboard_username, settings.dashboard_password)
KEY = {"X-API-Key": settings.api_key}


@pytest.fixture()
def c(tmp_path, monkeypatch):
    monkeypatch.setattr(settings, "database_path", str(tmp_path / "trade_ctrl.db"))
    with TestClient(app) as client:
        yield client


def make_terminal(c, name, connected=True):
    t = c.post("/api/terminals", json={"name": name}, auth=AUTH).json()
    h = {**KEY, "X-Terminal-Token": t["token"]}
    if connected:
        c.post("/api/mt5/heartbeat", json={"algo_enabled": True}, headers=h)
    return t, h


def test_heartbeat_floating_pnl_and_sl_risk_summary(c):
    t1, h1 = make_terminal(c, "Term1")
    t2, h2 = make_terminal(c, "Term2")

    r1 = c.post(
        "/api/mt5/heartbeat",
        json={
            "balance": 10000.0,
            "equity": 10125.5,
            "floating_pnl": 125.5,
            "sl_risk": -80.0,
            "open_positions": 2,
            "no_sl_positions": 0,
            "algo_enabled": True,
        },
        headers=h1,
    )
    assert r1.status_code == 200

    r2 = c.post(
        "/api/mt5/heartbeat",
        json={
            "balance": 5000.0,
            "equity": 4950.0,
            "floating_pnl": -50.0,
            "sl_risk": -120.25,
            "open_positions": 3,
            "no_sl_positions": 1,
            "algo_enabled": True,
        },
        headers=h2,
    )
    assert r2.status_code == 200

    terms = c.get("/api/terminals", auth=AUTH).json()
    m1 = next(x for x in terms if x["id"] == t1["id"])
    m2 = next(x for x in terms if x["id"] == t2["id"])
    assert m1["floating_pnl"] == 125.5
    assert m1["sl_risk"] == -80.0
    assert m2["floating_pnl"] == -50.0
    assert m2["no_sl_positions"] == 1

    summary = c.get("/api/dashboard/summary", auth=AUTH).json()
    assert summary["total_floating_pnl"] == 75.5
    assert summary["total_sl_risk"] == -200.25
    assert summary["total_open_positions"] == 5


def test_close_all_and_set_all_sl_lifecycle(c):
    t, h = make_terminal(c, "Main")

    # Queue SET_ALL_SL
    res_sl = c.post(f"/api/terminals/{t['id']}/set-sl", json={"sl": 19500.25}, auth=AUTH)
    assert res_sl.status_code == 200
    assert res_sl.json()["status"] == "queued"

    # Queue CLOSE_ALL
    res_close = c.post(f"/api/terminals/{t['id']}/close-all", auth=AUTH)
    assert res_close.status_code == 200
    assert res_close.json()["status"] == "queued"

    # Heartbeat delivers both commands with sl payload
    hb = c.post("/api/mt5/heartbeat", json={"algo_enabled": True}, headers=h).json()
    cmds = hb["commands"]
    assert len(cmds) == 2
    assert cmds[0]["type"] == "SET_ALL_SL"
    assert cmds[0]["sl"] == 19500.25
    assert cmds[1]["type"] == "CLOSE_ALL"

    # Ack both
    for cmd in cmds:
        ack = c.post(
            "/api/mt5/commands/ack",
            json={
                "command_id": cmd["id"],
                "success": True,
                "algo_enabled": True,
                "message": "done",
            },
            headers=h,
        )
        assert ack.status_code == 200
        assert ack.json()["status"] == "executed"


def test_master_close_all(c):
    t1, h1 = make_terminal(c, "T1", connected=True)
    t2, _ = make_terminal(c, "T2", connected=False)

    res = c.post("/api/trades/close-all", auth=AUTH)
    assert res.status_code == 200
    data = res.json()
    assert data["summary"]["queued"] == 1
    assert data["summary"]["disconnected"] == 1

    hb = c.post("/api/mt5/heartbeat", json={"algo_enabled": True}, headers=h1).json()
    assert len(hb["commands"]) == 1
    assert hb["commands"][0]["type"] == "CLOSE_ALL"


def test_master_cycle_target_buy_and_sell(c):
    t1, h1 = make_terminal(c, "T1", connected=True)
    t2, _ = make_terminal(c, "T2", connected=False)

    r_buy = c.post("/api/algo/master-target", json={"price": 48000.0, "side": "buy"}, auth=AUTH)
    assert r_buy.status_code == 200
    assert r_buy.json()["summary"]["queued"] == 1
    assert r_buy.json()["summary"]["disconnected"] == 1

    r_sell = c.post("/api/algo/master-target", json={"price": 47000.0, "side": "sell"}, auth=AUTH)
    assert r_sell.status_code == 200

    hb = c.post("/api/mt5/heartbeat", json={"algo_enabled": True, "trend": "BUY"}, headers=h1).json()
    assert len(hb["commands"]) == 2
    assert hb["commands"][0]["type"] == "SET_CYCLE_TARGET"
    assert hb["commands"][0]["side"] == "buy"
    assert hb["commands"][0]["price"] == 48000.0
    assert hb["commands"][1]["side"] == "sell"
    assert hb["commands"][1]["price"] == 47000.0

    term = next(x for x in c.get("/api/terminals", auth=AUTH).json() if x["id"] == t1["id"])
    assert term["trend"] == "BUY"
