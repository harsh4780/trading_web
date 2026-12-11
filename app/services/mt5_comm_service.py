"""MT5 Communication Service: authenticates EA requests and processes heartbeats."""

import logging
from typing import Optional

from fastapi import Header, HTTPException, Request, status

from app.models.schemas import CommandAck, HeartbeatPayload, TickBatch
from app.services import algo_service, price_service, terminal_service
from app.services.ws_manager import ws_manager


def authenticate_terminal(request: Request, x_terminal_token: Optional[str] = Header(default=None)):
    """Dependency: identifies the terminal from its X-Terminal-Token header."""
    row = terminal_service.find_by_token(x_terminal_token) if x_terminal_token else None
    if row is None:
        logging.getLogger("uvicorn.error").warning(
            "EA request from %s rejected: unknown X-Terminal-Token (copy the token from the dashboard)",
            request.client.host if request.client else "?")
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Invalid or missing X-Terminal-Token")
    return row


async def handle_heartbeat(terminal_row, payload: HeartbeatPayload) -> dict:
    reconnected = terminal_service.record_heartbeat(terminal_row["id"], payload)
    terminal = terminal_service.get_terminal(terminal_row["id"])
    if reconnected:
        await ws_manager.broadcast({"type": "terminal_update", "terminal": terminal, "event": "connected"})
    else:
        await ws_manager.broadcast({"type": "terminal_update", "terminal": terminal, "event": "heartbeat"})
    return {
        "ok": True,
        "terminal_id": terminal_row["id"],
        "watch_symbols": price_service.get_watch_symbols(),
        "commands": algo_service.fetch_for_heartbeat(terminal_row["id"]),
    }


async def handle_command_ack(terminal_row, ack: CommandAck) -> dict:
    command = algo_service.acknowledge(terminal_row["id"], ack)
    if command is None:
        return {"ok": True, "ignored": True}
    terminal = terminal_service.get_terminal(terminal_row["id"])
    await ws_manager.broadcast({"type": "terminal_update", "event": "algo", "terminal": terminal})
    await ws_manager.broadcast(
        {"type": "command_update", "command": command, "terminal_name": terminal["name"]}
    )
    # Phase 6: Telegram "Algo ON/OFF executed" notification is sent here (once per command).
    return {"ok": True, "status": command["status"]}


async def handle_ticks(terminal_row, batch: TickBatch) -> dict:
    updated = price_service.update_ticks(terminal_row["id"], batch.ticks)
    if updated:
        await ws_manager.broadcast({"type": "ticks", "ticks": updated})
        # Phase 5: price alert evaluation is triggered from here.
    return {"ok": True, "received": len(updated)}
