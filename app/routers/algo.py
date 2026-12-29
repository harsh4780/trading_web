"""Dashboard-facing Algo Control endpoints (individual + master)."""

from fastapi import APIRouter, Depends, HTTPException

from app.auth import verify_dashboard_user
from app.models.schemas import AlgoRequest, CycleTargetRequest, SetSlRequest
from app.services import algo_service, terminal_service

router = APIRouter(
    prefix="/api",
    tags=["Algo Control"],
    dependencies=[Depends(verify_dashboard_user)],
)


@router.post("/terminals/{terminal_id}/algo")
async def set_terminal_algo(terminal_id: int, body: AlgoRequest):
    result = algo_service.request_algo(terminal_id, body.enabled)
    if result["status"] == "not_found":
        raise HTTPException(404, "Terminal not found")
    if result["status"] == "disconnected":
        raise HTTPException(409, "Terminal is disconnected; command not sent")
    return result


@router.post("/algo/master")
async def set_master_algo(body: AlgoRequest):
    results = algo_service.request_master(body.enabled)
    summary = {}
    for r in results:
        summary[r["status"]] = summary.get(r["status"], 0) + 1
    return {"enabled": body.enabled, "summary": summary, "results": results}


@router.post("/terminals/{terminal_id}/close-all")
async def close_all_trades(terminal_id: int):
    result = algo_service.request_trade_command(terminal_id, "CLOSE_ALL")
    if result["status"] == "not_found":
        raise HTTPException(404, "Terminal not found")
    if result["status"] == "disconnected":
        raise HTTPException(409, "Terminal is disconnected; command not sent")
    return result


@router.post("/terminals/{terminal_id}/cycle-target")
async def set_cycle_target(terminal_id: int, body: CycleTargetRequest):
    result = algo_service.request_trade_command(
        terminal_id, "SET_CYCLE_TARGET", {"price": body.price, "side": body.side}
    )
    if result["status"] == "not_found":
        raise HTTPException(404, "Terminal not found")
    if result["status"] == "disconnected":
        raise HTTPException(409, "Terminal is disconnected; command not sent")
    return result


@router.post("/terminals/{terminal_id}/set-sl")
async def set_all_sl(terminal_id: int, body: SetSlRequest):
    result = algo_service.request_trade_command(terminal_id, "SET_ALL_SL", {"sl": body.sl})
    if result["status"] == "not_found":
        raise HTTPException(404, "Terminal not found")
    if result["status"] == "disconnected":
        raise HTTPException(409, "Terminal is disconnected; command not sent")
    return result


@router.post("/algo/master-target")
async def master_cycle_target(body: CycleTargetRequest):
    """Apply one BUY or SELL cycle target to every connected terminal."""
    results = [
        algo_service.request_trade_command(
            t["id"], "SET_CYCLE_TARGET", {"price": body.price, "side": body.side}
        )
        for t in terminal_service.list_terminals()
    ]
    summary = {}
    for r in results:
        summary[r["status"]] = summary.get(r["status"], 0) + 1
    return {"side": body.side, "price": body.price, "summary": summary, "results": results}


@router.post("/trades/close-all")
async def master_close_all():
    results = algo_service.request_master_close_all()
    summary = {}
    for r in results:
        summary[r["status"]] = summary.get(r["status"], 0) + 1
    return {"summary": summary, "results": results}


@router.get("/commands")
async def command_history(limit: int = 50):
    return algo_service.list_commands(min(max(limit, 1), 200))
