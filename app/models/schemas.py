"""Pydantic request schemas."""

from typing import List, Optional
from pydantic import BaseModel, Field


class TerminalCreate(BaseModel):
    name: str = Field(min_length=1, max_length=60)
    path: str = Field(default="", max_length=260)  # optional path to terminal64.exe / data folder


class TerminalUpdate(BaseModel):
    name: Optional[str] = Field(default=None, min_length=1, max_length=60)
    path: Optional[str] = Field(default=None, max_length=260)


class AlgoRequest(BaseModel):
    enabled: bool


class SetSlRequest(BaseModel):
    sl: float = Field(ge=0)


class CycleTargetRequest(BaseModel):
    price: float = Field(ge=0)  # 0 = clear the target line
    side: str = Field(default="both", pattern="^(buy|sell|both)$")


class CommandAck(BaseModel):
    command_id: int
    success: bool
    algo_enabled: bool  # actual state measured by the EA after executing
    message: str = ""


class Tick(BaseModel):
    symbol: str = Field(min_length=1, max_length=30)
    bid: float = Field(gt=0)
    ask: float = Field(gt=0)
    time: Optional[int] = None  # broker/server unix time from MT5


class TickBatch(BaseModel):
    ticks: List[Tick] = Field(max_length=200)


class HeartbeatPayload(BaseModel):
    """Sent periodically by the Controller EA running inside each MT5 terminal."""

    account_login: Optional[str] = ""
    account_name: Optional[str] = ""
    broker: Optional[str] = ""
    server: Optional[str] = ""
    currency: Optional[str] = ""
    balance: float = 0
    equity: float = 0
    floating_pnl: Optional[float] = None
    sl_risk: float = 0.0
    open_positions: int = 0
    no_sl_positions: int = 0
    trend: str = ""
    tb_px: float = 0.0
    tb_pnl: float = 0.0
    tb_n: int = 0
    ts_px: float = 0.0
    ts_pnl: float = 0.0
    ts_n: int = 0
    ff_px: float = 0.0
    ff_pnl: float = 0.0
    algo_enabled: Optional[bool] = None
