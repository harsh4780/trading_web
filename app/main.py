"""FastAPI application entry point for MT5 Algo Manager & Price Alert Dashboard."""

import asyncio
from contextlib import asynccontextmanager
from datetime import datetime, timezone
from pathlib import Path

from fastapi import Depends, FastAPI, Request, WebSocket, WebSocketDisconnect
from fastapi.responses import HTMLResponse
from fastapi.staticfiles import StaticFiles
from fastapi.templating import Jinja2Templates

from app.auth import verify_dashboard_user
from app.config import settings
from app.database import init_db
from app.routers import algo, mt5, prices, terminals
from app.services import terminal_service
from app.services.monitor import monitor_loop
from app.services.ws_manager import ws_manager

APP_DIR = Path(__file__).resolve().parent


@asynccontextmanager
async def lifespan(_: FastAPI):
    """Initialize database and background services on startup."""
    init_db()
    task = asyncio.create_task(monitor_loop())
    try:
        yield
    finally:
        task.cancel()


app = FastAPI(
    title=settings.app_name,
    version="0.1.0",
    lifespan=lifespan,
)

app.include_router(terminals.router)
app.include_router(algo.router)
app.include_router(mt5.router)
app.include_router(prices.router)

# Mount static assets and Jinja2 templates
app.mount("/static", StaticFiles(directory=str(APP_DIR / "static")), name="static")
templates = Jinja2Templates(directory=str(APP_DIR / "templates"))


@app.get("/", response_class=HTMLResponse)
async def dashboard_home(
    request: Request,
    username: str = Depends(verify_dashboard_user),
):
    """Render the main MT5 Algo Manager & Price Alert Dashboard."""
    return templates.TemplateResponse(
        request=request,
        name="index.html",
        context={
            "app_name": settings.app_name,
            "username": username,
            "telegram_enabled": settings.telegram_enabled,
        },
    )


@app.get("/api/health")
async def health_check():
    """Lightweight health check endpoint for monitoring and VPS watchdog."""
    return {
        "status": "ok",
        "app": settings.app_name,
        "phase": 4,
        "timestamp": datetime.now(timezone.utc).isoformat(),
    }


@app.get("/api/dashboard/summary")
async def dashboard_summary(_: str = Depends(verify_dashboard_user)):
    """Return initial overview metrics (expanded with live DB data in Phases 2-6)."""
    return {
        **terminal_service.summary_counts(),
        "active_alerts": 0,
        "triggered_alerts_today": 0,
        "telegram_configured": bool(
            settings.telegram_bot_token and settings.telegram_chat_id
        ),
        "server_time": datetime.now(timezone.utc).isoformat(),
    }


@app.websocket("/ws")
async def websocket_endpoint(websocket: WebSocket):
    """Live WebSocket channel for real-time terminal status, prices, and alerts."""
    await ws_manager.connect(websocket)
    try:
        await websocket.send_json(
            {
                "type": "connected",
                "message": "WebSocket connected to MT5 Algo Manager backend",
                "timestamp": datetime.now(timezone.utc).isoformat(),
            }
        )
        while True:
            data = await websocket.receive_text()
            if data == "ping":
                await websocket.send_json(
                    {
                        "type": "pong",
                        "timestamp": datetime.now(timezone.utc).isoformat(),
                    }
                )
    except WebSocketDisconnect:
        ws_manager.disconnect(websocket)
