"""MT5 Communication Service: authenticates EA requests and processes heartbeats."""

import logging
from typing import Optional

from fastapi import Header, HTTPException, Request, status

from app.models.schemas import CommandAck, HeartbeatPayload, TickBatch
from app.services import alert_service, algo_service, log_service, price_service, telegram_service, terminal_service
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
        telegram_service.notify_terminal_connected(terminal["name"])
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
    telegram_service.notify_command(command, terminal["name"])
    log_service.add(
        "error" if command["status"] == "failed" else "info", "command",
        f"{command['type']} {command['status']}" + (f": {command['message']}" if command.get("message") else ""),
        terminal["id"], terminal["name"])
    return {"ok": True, "status": command["status"]}


async def handle_ticks(terminal_row, batch: TickBatch) -> dict:
    updated = price_service.update_ticks(terminal_row["id"], batch.ticks)
    if updated:
        await ws_manager.broadcast({"type": "ticks", "ticks": updated})
        triggered = alert_service.evaluate_ticks(updated)
        for alert in triggered:
            sym = alert["symbol"]
            cond = ">=" if alert["condition"] == "above" else "<="
            log_service.add(
                "info",
                "alert",
                f"Price alert hit: {sym} {cond} {alert['target_price']} (at {alert['triggered_price']})",
                terminal_row["id"],
                terminal_row["name"],
            )
            if alert["notify"] in ("both", "telegram"):
                telegram_service.notify_price_alert(alert)
            await ws_manager.broadcast({"type": "price_alert_triggered", "alert": alert})
    return {"ok": True, "received": len(updated)}
