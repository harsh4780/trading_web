"""Dashboard-facing Telegram settings endpoints."""

from typing import Optional

from fastapi import APIRouter, Depends
from pydantic import BaseModel

from app.auth import verify_dashboard_user
from app.services import telegram_service

router = APIRouter(
    prefix="/api/telegram",
    tags=["Telegram"],
    dependencies=[Depends(verify_dashboard_user)],
)


class PrefsIn(BaseModel):
    notify_price: Optional[bool] = None
    notify_disconnect: Optional[bool] = None
    notify_algo: Optional[bool] = None


@router.get("")
async def get_status():
    return telegram_service.status()


@router.put("/prefs")
async def save_prefs(body: PrefsIn):
    telegram_service.set_prefs(body.model_dump())
    return telegram_service.status()


@router.post("/test")
async def send_test():
    return await telegram_service.send_test()
