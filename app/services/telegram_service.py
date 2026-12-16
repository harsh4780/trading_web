"""Telegram notifications (Bot API via httpx).

Credentials come from .env (TELEGRAM_BOT_TOKEN / TELEGRAM_CHAT_ID / TELEGRAM_ENABLED).
Per-event preferences are stored in the app_settings table and edited from the dashboard.
Sending never raises: a Telegram outage must not break the trading dashboard.
"""

import asyncio
import html
import logging
from typing import Any, Dict, Optional

import httpx

from app.config import settings
from app.database import get_db_connection
from app.services import log_service

logger = logging.getLogger("uvicorn.error")

API_URL = "https://api.telegram.org/bot{token}/sendMessage"
TIMEOUT_SECONDS = 8.0

# event kind -> (preference key, default)
PREFS: Dict[str, bool] = {
    "notify_price": True,        # price alert target hit
    "notify_disconnect": True,   # terminal disconnected / reconnected
    "notify_algo": True,         # algo ON/OFF + trade commands (close all / SL / target)
}

_background: set = set()


def is_configured() -> bool:
    return bool(settings.telegram_bot_token and settings.telegram_chat_id)


def is_active() -> bool:
    return settings.telegram_enabled and is_configured()


def get_prefs() -> Dict[str, bool]:
    prefs = dict(PREFS)
    with get_db_connection() as conn:
        rows = conn.execute(
            "SELECT key, value FROM app_settings WHERE key LIKE 'tg_%'"
        ).fetchall()
    for r in rows:
        key = r["key"][3:]
        if key in prefs:
            prefs[key] = r["value"] == "1"
    return prefs


def set_prefs(new: Dict[str, Optional[bool]]) -> Dict[str, bool]:
    with get_db_connection() as conn:
        for key, val in new.items():
            if key in PREFS and val is not None:
                conn.execute(
                    "INSERT INTO app_settings (key, value, updated_at) VALUES (?, ?, CURRENT_TIMESTAMP) "
                    "ON CONFLICT(key) DO UPDATE SET value=excluded.value, updated_at=CURRENT_TIMESTAMP",
                    (f"tg_{key}", "1" if val else "0"),
                )
        conn.commit()
    return get_prefs()


def status() -> Dict[str, Any]:
    return {
        "enabled": settings.telegram_enabled,
        "configured": is_configured(),
        "active": is_active(),
        "chat_id": _mask(settings.telegram_chat_id),
        "prefs": get_prefs(),
    }


def _mask(s: str) -> str:
    if not s:
        return ""
    return s[:3] + "***" + s[-2:] if len(s) > 6 else "***"


async def _post(text: str) -> Dict[str, Any]:
    url = API_URL.format(token=settings.telegram_bot_token)
    payload = {
        "chat_id": settings.telegram_chat_id,
        "text": text,
        "parse_mode": "HTML",
        "disable_web_page_preview": True,
    }
    try:
        async with httpx.AsyncClient(timeout=TIMEOUT_SECONDS) as client:
            resp = await client.post(url, json=payload)
        data = resp.json() if resp.content else {}
        if resp.status_code == 200 and data.get("ok"):
            logger.info("Telegram sent: %s", text.splitlines()[0][:80])
            return {"ok": True}
        err = data.get("description") or f"HTTP {resp.status_code}"
        logger.warning("Telegram rejected: %s", err)
        log_service.add("warning", "telegram", f"send rejected: {err}")
        return {"ok": False, "error": err}
    except Exception as exc:  # network down, DNS, timeout ...
        logger.warning("Telegram send failed: %s", exc)
        log_service.add("warning", "telegram", f"send failed: {exc}")
        return {"ok": False, "error": str(exc) or exc.__class__.__name__}


async def send_message(text: str, pref: Optional[str] = None) -> Dict[str, Any]:
    """Send if Telegram is active and (when given) the preference `pref` is on."""
    if not is_active():
        return {"ok": False, "skipped": "telegram not enabled/configured"}
    if pref and not get_prefs().get(pref, True):
        return {"ok": False, "skipped": f"{pref} is off"}
    return await _post(text)


async def send_test() -> Dict[str, Any]:
    """Test ignores the on/off preferences but needs credentials."""
    if not is_configured():
        return {"ok": False, "error": "Set TELEGRAM_BOT_TOKEN and TELEGRAM_CHAT_ID in .env"}
    return await _post("✅ <b>MT5 Algo Manager</b>\nTelegram test message. Notifications are working.")


def notify(text: str, pref: Optional[str] = None) -> None:
    """Fire-and-forget from async code: never blocks the request, never raises."""
    try:
        task = asyncio.get_running_loop().create_task(send_message(text, pref))
    except RuntimeError:
        return  # no running loop (e.g. sync tests)
    _background.add(task)
    task.add_done_callback(_background.discard)


# ---------- message builders ----------
def _e(s: Any) -> str:
    return html.escape(str(s if s is not None else ""))


COMMAND_LABELS = {
    "ALGO_ON": "Algo ON",
    "ALGO_OFF": "Algo OFF",
    "CLOSE_ALL": "Close All Trades",
    "SET_ALL_SL": "Set All SL",
    "SET_CYCLE_TARGET": "Cycle Target",
}


def notify_command(command: Dict[str, Any], terminal_name: str) -> None:
    status_ = command.get("status")
    if status_ not in ("executed", "failed", "expired"):
        return
    label = COMMAND_LABELS.get(command.get("type"), command.get("type"))
    icon = {"executed": "✅", "failed": "❌", "expired": "⏱"}[status_]
    msg = command.get("message") or ""
    text = f"{icon} <b>{_e(terminal_name)}</b>: {_e(label)} {_e(status_)}"
    if msg:
        text += f"\n{_e(msg)}"
    notify(text, "notify_algo")


def notify_terminal_disconnected(name: str) -> None:
    notify(f"🔴 <b>{_e(name)}</b> MT5 terminal DISCONNECTED (no heartbeat)", "notify_disconnect")


def notify_terminal_connected(name: str) -> None:
    notify(f"🟢 <b>{_e(name)}</b> MT5 terminal connected", "notify_disconnect")


def notify_price_alert(alert: Dict[str, Any]) -> None:
    arrow = "📈 >=" if alert.get("condition") == "above" else "📉 <="
    text = (
        f"🔔 <b>Price Alert Hit: {_e(alert['symbol'])}</b>\n"
        f"Condition: {arrow} <b>{_e(alert['target_price'])}</b>\n"
        f"Triggered at: <b>{_e(alert['triggered_price'])}</b>"
    )
    notify(text, "notify_price")
