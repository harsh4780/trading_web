"""Dashboard-facing Price Alert endpoints."""

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field

from app.auth import verify_dashboard_user
from app.services import alert_service

router = APIRouter(
    prefix="/api/alerts",
    tags=["Price Alerts"],
    dependencies=[Depends(verify_dashboard_user)],
)


class AlertCreate(BaseModel):
    symbol: str = Field(min_length=1, max_length=30)
    condition: str = Field(pattern="^(above|below)$")
    target_price: float = Field(gt=0)
    notify: str = Field(default="both", pattern="^(both|website|telegram)$")


@router.get("")
async def list_alerts():
    return alert_service.list_alerts()


@router.post("", status_code=201)
async def create_alert(body: AlertCreate):
    try:
        return alert_service.create_alert(
            body.symbol, body.condition, body.target_price, body.notify
        )
    except ValueError as exc:
        raise HTTPException(422, str(exc))


@router.post("/{alert_id}/toggle")
async def toggle_alert(alert_id: int):
    alert = alert_service.toggle_alert(alert_id)
    if not alert:
        raise HTTPException(404, "Alert not found")
    return alert


@router.delete("/history")
async def clear_history():
    return {"deleted": alert_service.clear_history()}


@router.get("/history")
async def list_history(limit: int = 100):
    return alert_service.list_history(min(max(limit, 1), 500))


@router.delete("/{alert_id}")
async def delete_alert(alert_id: int):
    if not alert_service.delete_alert(alert_id):
        raise HTTPException(404, "Alert not found")
    return {"ok": True}
