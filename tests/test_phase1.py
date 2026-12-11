"""Phase 1 verification tests: FastAPI setup, Auth, SQLite init, Dashboard UI, WebSocket."""

from fastapi.testclient import TestClient

from app.config import settings
from app.main import app


def test_health_endpoint():
    with TestClient(app) as client:
        resp = client.get("/api/health")
        assert resp.status_code == 200
        data = resp.json()
        assert data["status"] == "ok"
        assert data["phase"] >= 1


def test_dashboard_requires_auth():
    with TestClient(app) as client:
        resp = client.get("/")
        assert resp.status_code == 401


def test_dashboard_renders_all_sections_with_valid_auth():
    with TestClient(app) as client:
        resp = client.get(
            "/",
            auth=(settings.dashboard_username, settings.dashboard_password),
        )
        assert resp.status_code == 200
        html = resp.text
        assert "Connected Terminals" in html
        assert "Master Control" in html
        assert "Price Alert Management" in html
        assert "Triggered Alert History" in html
        assert "Telegram Notification Settings" in html


def test_dashboard_summary_auth_and_payload():
    with TestClient(app) as client:
        unauth = client.get("/api/dashboard/summary")
        assert unauth.status_code == 401

        resp = client.get(
            "/api/dashboard/summary",
            auth=(settings.dashboard_username, settings.dashboard_password),
        )
        assert resp.status_code == 200
        data = resp.json()
        assert "total_terminals" in data
        assert data["connected_terminals"] <= data["total_terminals"]
        assert data["active_alerts"] == 0


def test_websocket_connection_and_ping():
    with TestClient(app) as client:
        with client.websocket_connect("/ws") as ws:
            welcome = ws.receive_json()
            assert welcome["type"] == "connected"
            ws.send_text("ping")
            pong = ws.receive_json()
            assert pong["type"] == "pong"
