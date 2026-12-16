"""Dashboard-facing event log endpoints."""

from typing import Optional

from fastapi import APIRouter, Depends

from app.auth import verify_dashboard_user
from app.services import log_service

router = APIRouter(
    prefix="/api/logs",
    tags=["Event Log"],
    dependencies=[Depends(verify_dashboard_user)],
)


@router.get("")
async def list_logs(limit: int = 100, level: Optional[str] = None):
    return log_service.list_events(min(max(limit, 1), 500), level)


@router.delete("")
async def clear_logs():
    return {"deleted": log_service.clear()}
