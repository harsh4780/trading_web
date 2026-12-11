"""Endpoints called by the MQL5 Controller EA (X-API-Key + X-Terminal-Token)."""

from fastapi import APIRouter, Depends

from app.auth import verify_api_key
from app.models.schemas import CommandAck, HeartbeatPayload, TickBatch
from app.services import mt5_comm_service
from app.services.mt5_comm_service import authenticate_terminal

router = APIRouter(
    prefix="/api/mt5",
    tags=["MT5 EA"],
    dependencies=[Depends(verify_api_key)],
)


@router.post("/ticks")
async def ticks(batch: TickBatch, terminal=Depends(authenticate_terminal)):
    return await mt5_comm_service.handle_ticks(terminal, batch)


@router.post("/commands/ack")
async def command_ack(ack: CommandAck, terminal=Depends(authenticate_terminal)):
    return await mt5_comm_service.handle_command_ack(terminal, ack)


@router.post("/heartbeat")
async def heartbeat(payload: HeartbeatPayload, terminal=Depends(authenticate_terminal)):
    return await mt5_comm_service.handle_heartbeat(terminal, payload)
