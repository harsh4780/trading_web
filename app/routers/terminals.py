"""Dashboard-facing terminal management endpoints (HTTP Basic Auth)."""

import sqlite3

from fastapi import APIRouter, Depends, HTTPException

from app.auth import verify_dashboard_user
from app.models.schemas import TerminalCreate, TerminalUpdate
from app.services import terminal_service

router = APIRouter(
    prefix="/api/terminals",
    tags=["Terminals"],
    dependencies=[Depends(verify_dashboard_user)],
)


@router.get("")
async def list_terminals():
    return terminal_service.list_terminals()


@router.post("", status_code=201)
async def register_terminal(body: TerminalCreate):
    try:
        return terminal_service.create_terminal(body.name, body.path)
    except sqlite3.IntegrityError:
        raise HTTPException(409, "A terminal with this name already exists")


@router.put("/{terminal_id}")
async def update_terminal(terminal_id: int, body: TerminalUpdate):
    try:
        t = terminal_service.update_terminal(terminal_id, body.name, body.path)
    except sqlite3.IntegrityError:
        raise HTTPException(409, "A terminal with this name already exists")
    if not t:
        raise HTTPException(404, "Terminal not found")
    return t


@router.post("/{terminal_id}/regenerate-token")
async def regenerate_token(terminal_id: int):
    t = terminal_service.regenerate_token(terminal_id)
    if not t:
        raise HTTPException(404, "Terminal not found")
    return t


@router.delete("/{terminal_id}")
async def delete_terminal(terminal_id: int):
    if not terminal_service.delete_terminal(terminal_id):
        raise HTTPException(404, "Terminal not found")
    return {"ok": True}
