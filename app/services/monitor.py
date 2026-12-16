"""Background monitor: detects terminals that stopped sending heartbeats."""

import asyncio
import logging

from app.services import algo_service, log_service, telegram_service, terminal_service
from app.services.ws_manager import ws_manager

logger = logging.getLogger("monitor")
CHECK_INTERVAL = 3  # seconds


async def monitor_loop() -> None:
    while True:
        try:
            for t in terminal_service.mark_stale_disconnected():
                logger.warning("Terminal '%s' disconnected", t["name"])
                telegram_service.notify_terminal_disconnected(t["name"])
                log_service.add("warning", "terminal", "Terminal disconnected (no heartbeat)", t["id"], t["name"])
                await ws_manager.broadcast(
                    {
                        "type": "terminal_update",
                        "event": "disconnected",
                        "terminal": terminal_service.get_terminal(t["id"]),
                    }
                )
        except Exception:  # keep the monitor alive no matter what
            logger.exception("Monitor error")
        try:
            for cmd in algo_service.expire_stale():
                tname = (terminal_service.get_terminal(cmd["terminal_id"]) or {}).get("name", "")
                telegram_service.notify_command(cmd, tname)
                log_service.add("error", "command", f"{cmd['type']} expired: EA did not respond in time",
                                cmd["terminal_id"], tname)
                await ws_manager.broadcast({"type": "command_update", "command": cmd,
                                            "terminal_name": tname})
        except Exception:
            logger.exception("Command expiry error")
        await asyncio.sleep(CHECK_INTERVAL)
