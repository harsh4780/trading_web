//+------------------------------------------------------------------+
//|   CANDLE GRID EA V2.52 - UNIVERSAL (GOLD + USTEC / NASDAQ)        |
//|                                                                  |
//|  ENTRY 1: SuperTrend flip -> entry (EntryBuffer 0 = immediate)   |
//|  ENTRY 2: Re-entry after basket SL, same trend:                  |
//|     (i)  price breaks LAST BASKET's best entry                   |
//|          (BUY = highest entry price, SELL = lowest entry price)  |
//|     (ii) candle touches SuperTrend, then breaks that candle      |
//|  ENTRY 3: Fast Flip (price crosses ST by N units -> reverse now) |
//|                                                                  |
//|  GRID: fixed ladder from first entry (anchor + n * gap).         |
//|        Fast tick jumps fill ALL missed levels, nothing skipped.  |
//|                                                                  |
//|  NEW in 2.52:                                                    |
//|  - MONTHLY LOSS LIMIT (% of month-start balance): when the month |
//|    P/L (realized + floating) falls to -X%, all trades are closed |
//|    and trading stops until the 1st of next month.                |
//|                                                                  |
//|  NEW in 2.51:                                                    |
//|  - HUD: 'Open P/L' and 'If SL hit' side by side, centered at top.|
//|  - InpShowDashboard (true/false) shows / hides the text dashboard.|
//|                                                                  |
//|  NEW in 2.50:                                                    |
//|  - Journal prints 'ENTRY BLOCKED: <reason>' whenever the EA wants|
//|    to trade but cannot (halt / pause / session / spread), and    |
//|    'ENTRY UNBLOCKED' when it can again. Printed on change only.  |
//|                                                                  |
//|  NEW in 2.49:                                                    |
//|  - Trade #3+ now opens with the SAME SL as the level-1 trade     |
//|    (until the trail moves it) -> whole basket is protected.      |
//|  - Slim dashboard. Chart HUD: open P/L (top-left, green/red) and |
//|    'loss/profit if all SLs get hit' (top-center).                |
//|                                                                  |
//|  NEW in 2.48:                                                    |
//|  - DAILY LOSS LIMIT (% of day-start balance): when today's P/L   |
//|    (realized + floating) falls to -X%, all trades are closed and |
//|    trading stops for the rest of the day, restarts next day.     |
//|                                                                  |
//|  NEW in 2.47:                                                    |
//|  - No-loss lock: SL now at InpLockCandlePct (default 60%) of the |
//|    current candle (was fixed 50%) -> a bit above breakeven, so   |
//|    slippage does not turn the lock into a small loss.            |
//|  - Monthly/Daily target: floating profit is booked at once       |
//|    (open trades are ALWAYS closed when the target is reached).   |
//|  - Chart buttons: CLOSE ALL TRADES (click twice to confirm) and  |
//|    PAUSE / RESUME TRADING.                                       |
//|                                                                  |
//|  NEW in 2.46:                                                    |
//|  - DAILY PROFIT TARGET (% of day-start balance): when today's    |
//|    P/L (realized + floating) reaches it, trading stops for the   |
//|    rest of the day and restarts automatically on the next day    |
//|    (broker/server time). Works together with the monthly target. |
//|                                                                  |
//|  NEW in 2.45:                                                    |
//|  - MONTHLY PROFIT TARGET (% of month-start balance):             |
//|    when month P/L (realized + floating) reaches the target,      |
//|    open trades are closed and trading is PAUSED                  |
//|    until the 1st of next month (broker/server time), then the    |
//|    EA restarts in the current SuperTrend direction.              |
//|                                                                  |
//|  NEW in 2.44:                                                    |
//|  - Yellow VERTICAL LINE on every BIG candle (chart)              |
//|  - Journal (Experts tab) explains WHY every basket closed:       |
//|    SuperTrend flip / Fast flip / Big candle exit / Max basket    |
//|    loss / Stop Loss hit / TP / Stop out / manual                 |
//|                                                                  |
//|  NEW in 2.43:                                                    |
//|  - Candle Trail "no-loss lock": if the CURRENT candle is BIG,    |
//|    SL goes to a point where the basket cannot close in loss      |
//|    (breakeven + buffer, or InpLockCandlePct % of the candle,     |
//|     whichever is better). Default 60% (was 50%) = safer vs slippage.|
//|    Stays active for the rest of that basket.                     |
//|                                                                  |
//|  NEW in 2.42:                                                    |
//|  - InpUseCandleTrail (true/false):                               |
//|      TRUE  = Candle Trail (prev candle Low/High, big candle =    |
//|              half of High-Low range) on ALL basket trades        |
//|      FALSE = old Grid Trail (N trades back) - unchanged          |
//|                                                                  |
//|  FIXES in 2.40:                                                  |
//|  - Re-entry no longer arms together with Buffer/Recovery flow    |
//|    (that was blocking the grid and opening far-away trades)      |
//|  - Re-entry (i) uses basket best entry price, not tick extreme   |
//|  - Fixed ladder grid (no skipped levels)                         |
//|  - ALL distance inputs are PRICE UNITS (no 100+ auto-guess)      |
//|  - currentMode is set only after order really succeeds           |
//|  - First-entry SL respects broker stops level                    |
//|  - Max Basket Loss really halts the EA (no re-entry after it)    |
//+------------------------------------------------------------------+
#property copyright "Wednesday"
#property version   "2.52"
#property description "Candle Grid EA V2.52 - ladder grid + basket-best-entry re-entry + candle trail switch"

//+------------------------------------------------------------------+
enum ENUM_SYMBOL_PROFILE
{
   PROFILE_CUSTOM,   // MANUAL (uses your exact inputs below)
   PROFILE_USTEC,    // USTEC preset (20 buf, 15 flip, 10 grid)
   PROFILE_GOLD      // GOLD preset (5 buf, 4 flip, 3 grid)
};

enum ENUM_FIRST_SL
{
   FIRST_SL_PREV_CANDLE,   // Previous candle Low (BUY) / High (SELL)
   FIRST_SL_SUPERTREND     // SuperTrend line
};

//+------------------------------------------------------------------+
//| INPUTS  (all distances are in PRICE UNITS, e.g. 10.0 = 10.0)     |
//+------------------------------------------------------------------+
input group "=== Settings Mode ==="
input ENUM_SYMBOL_PROFILE SymbolProfile = PROFILE_CUSTOM; // Mode

input group "=== SuperTrend Settings ==="
input ENUM_TIMEFRAMES TF           = PERIOD_M5;   // Timeframe
input int      ATR_Period          = 10;          // ATR Period
input double   ST_Factor           = 2.0;         // SuperTrend Factor
input bool     ShowIndicator       = true;        // Draw SuperTrend on Chart

input group "=== Entry / Exit Distances (PRICE UNITS) ==="
input double   EntryBufferPoints   = 0.0;         // Entry Buffer after ST flip (0 = immediate entry)
input double   FastFlipPoints      = 40.0;        // Fast Flip: cross ST by this much = reverse now (0 = off)
input double   RecoveryBufferPoints= 3.0;         // Recovery Buffer after big-candle exit
input double   BigCandlePoints     = 100.0;        // Big Candle size (0 = off)
input double   PullbackPoints      = 10.0;        // Pullback from big candle High/Low for exit

input group "=== Trading Sessions ==="
input bool     UseSessionFilter    = false;       // Enable Session Filter
input bool     TradeSydneySession  = false;        // Allow Sydney Session
input string   SydneyStartTime    = "22:00";     // Sydney Start (HH:MM, Broker time)
input string   SydneyEndTime      = "07:00";     // Sydney End (HH:MM, Broker time)
input bool     TradeNewYorkSession = true;        // Allow New York Session
input string   NewYorkStartTime   = "16:30";     // New York Start (HH:MM, Broker time)
input string   NewYorkEndTime     = "22:50";     // New York End (HH:MM, Broker time)

input group "=== Spread Filter ==="
input bool     UseSpreadFilter     = false;       // Enable Max Spread Filter
input double   MaxSpreadPoints     = 240;         // Max Spread (BROKER points, see dashboard "Now")

input group "=== Trade Control ==="
input bool     AllowBuy            = true;        // Allow BUY Side
input bool     AllowSell           = true;        // Allow SELL Side
input int      SlippagePoints      = 50;          // Max Slippage / Deviation (broker points)

input group "=== Grid Settings (PRICE UNITS) ==="
input double   InitialLot          = 0.1;        // Base Lot Size
input int      MaxGridLevels       = 5000;          // Maximum Grid Levels
input double   GridGapPoints       = 2.0;        // Grid Gap (levels = first entry + n * gap)
input double   TakeProfitPoints    = 0.0;         // Take Profit (0 = Disabled)
input bool     InpTrailFirstEntry  = true;       // Trail Level 1 SL candle-by-candle (Grid Trail mode only)
input int      GridTrailBehind     = 2;           // Trail SL = entry of the trade N back from newest (1 = PREVIOUS trade, 2 = two back). 0 = OFF
input int      GridTrailMinTrades  = 100;           // Trades needed before trail starts (min 2 enforced; 1 would put SL on trade own entry)
input bool     InpUseCandleTrail   = false;       // TRUE = Candle Trail (prev candle Low/High) | FALSE = Grid Trail (N trades back)
input bool     InpCandleLockOnBig  = true;        // Candle Trail: if CURRENT candle is BIG -> lock SL where basket cannot close in loss
input double   InpLockBufferPoints = 0.0;         // Extra buffer beyond basket breakeven (price units) for commission/swap/slippage
input double   InpLockCandlePct    = 80.0;        // No-loss lock: SL at this % of CURRENT candle range (BUY from Low, SELL from High). 50 = half
input ENUM_FIRST_SL FirstEntrySLMode = FIRST_SL_PREV_CANDLE; // First trade SL: prev candle Low(BUY)/High(SELL) or SuperTrend
input double   FirstSLMinDistancePoints = 30.0;    // Min distance of first SL from price (price units, 0 = off)
input double   MaxFirstSLPoints       = 30.0;    // MAX distance of first/second trade SL from entry (price units, 0 = no cap)

input group "=== Cycle Martingale Settings ==="
input bool     InpEnableCycleMartingale = false;   // Enable Martingale on Loss Cycles
input int      InpMinBasketTrades       = 4;      // Min trades in basket to count for martingale
input double   InpCycleMartingaleMult   = 2.0;    // Multiplier for next cycle
input int      InpMaxMartingaleLevel    = 0;      // Max consecutive loss levels (0 = Unlimited)
input double   InpMaxMartingaleLot      = 0.0;    // Max Lot Cap (0 = No limit)

input group "=== Re-entry on SL in Same Trend ==="
input bool     InpAllowReentryOnSL      = true;   // Allow Re-entry if basket closed and trend is same
input bool     InpReentryOnBreakout     = true;   // (i)  Re-entry if price breaks last basket's best entry
input bool     InpReentryOnSTTouch      = true;   // (ii) Re-entry on ST touch + next candle breakout
input double   InpSTTouchBufferPts      = 2.0;    // ST Touch Zone Buffer (price units, 0 = exact)
input int      InpMaxReentries          = 0;      // Max Re-entries per trend (0 = Unlimited)

input group "=== Protection ==="
input double   MaxBasketLossUSD    = 5000.0;       // Max Basket Loss (account currency, 0 = Disabled)
input double   MonthlyProfitTargetPct = 10.0;      // Monthly Profit Target % of month-start balance (0 = Disabled). Reached -> stop till next month
input double   MonthlyLossLimitPct    = 20.0;      // Monthly Loss Limit % of month-start balance (0 = Disabled). Reached -> close all, stop till next month
input double   DailyProfitTargetPct   = 0.0;      // Daily Profit Target % of day-start balance (0 = Disabled). Reached -> stop till next day
input double   DailyLossLimitPct      = 0.0;      // Daily Loss Limit % of day-start balance (0 = Disabled). Reached -> close all, stop till next day

input group "=== Chart & Journal ==="
input bool     InpShowBigCandleLine = true;       // Draw YELLOW vertical line on every BIG candle
input bool     InpLogBasketClose    = true;       // Journal: print the reason + details every time a basket closes
input bool     InpShowButtons       = true;       // Show CLOSE ALL TRADES + PAUSE/RESUME buttons on the chart
input bool     InpShowHud           = true;       // Show open P/L and 'if SLs hit' result, side by side at the top-center of the chart
input bool     InpShowDashboard     = false;       // Show the text dashboard (top-left). false = hidden

input group "=== Cycle Target (drag the green line on chart) ==="
input double   CycleTargetBuyPrice  = 0.0;         // BUY-side Cycle Target (0 = off). Used only while a BUY basket runs. Green line - drag to change
input double   CycleTargetSellPrice = 0.0;         // SELL-side Cycle Target (0 = off). Used only while a SELL basket runs. Red line - drag to change
input bool     InpPauseAfterCycleTarget = true;    // After target hit & all trades closed: pause EA (press RESUME to continue)

input group "=== EA Settings ==="
input int      MagicNumber         = 8888;        // Magic Number

//+------------------------------------------------------------------+
//| ACTIVE VALUES (price units)                                      |
//+------------------------------------------------------------------+
double   g_EntryBuffer;
double   g_FastFlip;
double   g_RecoveryBuffer;
double   g_GridGap;
double   g_BigCandle;
double   g_Pullback;
double   g_STTouchBuffer;
string   g_ProfileName;

//+------------------------------------------------------------------+
//| STATE                                                            |
//+------------------------------------------------------------------+
double   stValue;
int      stDirection;           // -1 = uptrend (BUY), +1 = downtrend (SELL)
int      prevSTDirection;

bool     waitingForBuffer;
double   bufferSTLine;
int      bufferDirection;       // 1=BUY, 2=SELL

int      currentMode;           // 0 None, 1 BUY, 2 SELL

bool     waitingForRecovery;
double   lastClosePrice;

double   maxDrawdown;
double   maxBasketProfit;
datetime lastBarTime;
string   lastExitReason;
datetime bigCandleExitBar;
bool     g_halted;              // set by Max Basket Loss
bool     g_fastFlipArmed = true; // fast flip from flat allowed

// Cycle martingale
int      g_martingaleLevel     = 0;
int      g_cycleMaxLevels      = 0;
int      g_lastBasketCount     = 0;
double   g_lastCycleProfit     = 0.0;
datetime g_lastBasketCloseTime = 0;

// Re-entry
int      g_activeTrendDir      = 0;     // 1 = BUY, -1 = SELL
bool     g_waitingReentry      = false;
int      g_reentryCount        = 0;
bool     g_stTouched           = false;
datetime g_stTouchTime         = 0;
double   g_stTouchCandleHigh   = 0.0;
double   g_stTouchCandleLow    = 0.0;

// Ladder grid + basket best entry
double   g_gridAnchor          = 0.0;   // price of first entry of this basket
int      g_gridFilled          = 0;     // orders placed in this basket
double   g_basketBestEntry     = 0.0;   // BUY: highest entry price | SELL: lowest entry price
bool     g_candleLockActive    = false; // candle-trail no-loss lock engaged for this basket

// Monthly profit target
int      g_monthKey            = 0;     // yyyymm of the month being tracked
double   g_monthBase           = 0.0;   // balance at month start (estimated if EA attached mid-month)
double   g_monthRealized       = 0.0;   // realized P/L of this EA this month (cached, refreshed ~1/sec)
double   g_monthPLPct          = 0.0;   // month P/L in % of g_monthBase (realized + floating)
bool     g_monthHalt           = false; // monthly target / loss limit reached -> no trading until next month
bool     g_monthHaltLoss       = false; // true = the pause was caused by the monthly LOSS limit

// Daily profit target
int      g_dayKey              = 0;     // yyyymmdd of the day being tracked
double   g_dayBase             = 0.0;   // balance at day start (estimated if EA attached mid-day)
double   g_dayRealized         = 0.0;   // realized P/L of this EA today (cached, refreshed ~1/sec)
double   g_dayPLPct            = 0.0;   // today's P/L in % of g_dayBase (realized + floating)
bool     g_dayHalt             = false; // daily target / loss limit reached -> no trading until next day
bool     g_dayHaltLoss         = false; // true = the pause was caused by the daily LOSS limit

// Manual controls (chart buttons)
bool     g_manualPause         = false; // PAUSE button: no new entries / grid levels
bool     g_closeAllArmed       = false; // first click done, waiting for confirm click
uint     g_closeAllArmedMs     = 0;

//+------------------------------------------------------------------+
//| Apply symbol profile                                             |
//+------------------------------------------------------------------+
void ApplyProfile()
{
   switch(SymbolProfile)
   {
      case PROFILE_GOLD:
         g_ProfileName    = "GOLD (Preset)";
         g_EntryBuffer    = 5.0;
         g_FastFlip       = 4.0;
         g_RecoveryBuffer = 3.0;
         g_GridGap        = 3.0;
         g_BigCandle      = 10.0;
         g_Pullback       = 3.0;
         break;

      case PROFILE_USTEC:
         g_ProfileName    = "USTEC (Preset)";
         g_EntryBuffer    = 20.0;
         g_FastFlip       = 15.0;
         g_RecoveryBuffer = 12.0;
         g_GridGap        = 10.0;
         g_BigCandle      = 50.0;
         g_Pullback       = 10.0;
         break;

      case PROFILE_CUSTOM:
      default:
         g_ProfileName    = "CUSTOM (Price units)";
         g_EntryBuffer    = MathMax(0.0, EntryBufferPoints);
         g_FastFlip       = MathMax(0.0, FastFlipPoints);
         g_RecoveryBuffer = MathMax(0.0, RecoveryBufferPoints);
         g_GridGap        = MathMax(0.0, GridGapPoints);
         g_BigCandle      = MathMax(0.0, BigCandlePoints);
         g_Pullback       = MathMax(0.0, PullbackPoints);
         break;
   }
   g_STTouchBuffer = MathMax(0.0, InpSTTouchBufferPts);
}

//+------------------------------------------------------------------+
//| Helpers                                                          |
//+------------------------------------------------------------------+
ENUM_ORDER_TYPE_FILLING GetFillingMode()
{
   int fm = (int)SymbolInfoInteger(_Symbol, SYMBOL_FILLING_MODE);
   if((fm & SYMBOL_FILLING_FOK) != 0) return ORDER_FILLING_FOK;
   if((fm & SYMBOL_FILLING_IOC) != 0) return ORDER_FILLING_IOC;
   return ORDER_FILLING_RETURN;
}

bool TradeOk(const MqlTradeResult &res)
{
   return (res.retcode == TRADE_RETCODE_DONE ||
           res.retcode == TRADE_RETCODE_DONE_PARTIAL ||
           res.retcode == TRADE_RETCODE_PLACED);
}

double MinStopDistance()
{
   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   long   stops = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   long   frz   = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_FREEZE_LEVEL);
   return (double)MathMax(stops, frz) * point;
}

bool SLDistanceOK(double sl, bool isBuy)
{
   double minDist = MinStopDistance();
   double price = isBuy ? SymbolInfoDouble(_Symbol, SYMBOL_BID)
                        : SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   return (MathAbs(price - sl) >= minDist);
}

void ResetReentryTouch()
{
   g_stTouched         = false;
   g_stTouchTime       = 0;
   g_stTouchCandleHigh = 0.0;
   g_stTouchCandleLow  = 0.0;
}

//+------------------------------------------------------------------+
//| Yellow vertical line on every BIG candle (once per candle)       |
//+------------------------------------------------------------------+
void DrawBigCandleLine()
{
   if(!InpShowBigCandleLine || g_BigCandle <= 0) return;

   datetime t0 = iTime(_Symbol, TF, 0);
   if(t0 <= 0) return;

   double h0 = iHigh(_Symbol, TF, 0);
   double l0 = iLow (_Symbol, TF, 0);
   if(h0 <= 0 || l0 <= 0) return;

   double size0 = h0 - l0;
   if(size0 < g_BigCandle) return;

   string name = "BigCandle_VL_" + IntegerToString((long)t0);
   if(ObjectFind(0, name) >= 0) return;          // already drawn for this candle

   if(ObjectCreate(0, name, OBJ_VLINE, 0, t0, 0))
   {
      ObjectSetInteger(0, name, OBJPROP_COLOR, clrYellow);
      ObjectSetInteger(0, name, OBJPROP_STYLE, STYLE_SOLID);
      ObjectSetInteger(0, name, OBJPROP_WIDTH, 1);
      ObjectSetInteger(0, name, OBJPROP_BACK, true);
      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
      ObjectSetString (0, name, OBJPROP_TOOLTIP, "BIG candle | size " + DoubleToString(size0, 1));

      int nB = CountPositions(POSITION_TYPE_BUY,  MagicNumber);
      int nS = CountPositions(POSITION_TYPE_SELL, MagicNumber);
      Print("BIG CANDLE detected | ", TimeToString(t0, TIME_DATE | TIME_MINUTES),
            " | size ", DoubleToString(size0, 1), " >= ", DoubleToString(g_BigCandle, 1),
            " | High ", DoubleToString(h0, _Digits), " | Low ", DoubleToString(l0, _Digits),
            " | Open trades BUY ", nB, " / SELL ", nS);
   }
}

//+------------------------------------------------------------------+
//| Journal: EA is about to close a basket (call BEFORE CloseAll)    |
//+------------------------------------------------------------------+
void LogBasketClose(string reason, ENUM_POSITION_TYPE type)
{
   if(!InpLogBasketClose) return;

   int n = CountPositions(type, MagicNumber);
   if(n == 0) return;

   double pnl  = GetBasketProfit(type, MagicNumber);
   double lots = GetTotalLots(type, MagicNumber);
   double be   = GetBasketBreakeven(type, MagicNumber);
   double bid  = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask  = SymbolInfoDouble(_Symbol, SYMBOL_ASK);

   Print("===== BASKET CLOSE (by EA) =====");
   Print("Reason  : ", reason);
   Print("Basket  : ", (type == POSITION_TYPE_BUY ? "BUY" : "SELL"),
         " | Trades ", n, " | Lots ", DoubleToString(lots, 2),
         " | Floating P/L ", DoubleToString(pnl, 2));
   Print("Levels  : Anchor ", (g_gridAnchor > 0 ? DoubleToString(g_gridAnchor, _Digits) : "-"),
         " | Best entry ", (g_basketBestEntry > 0 ? DoubleToString(g_basketBestEntry, _Digits) : "-"),
         " | Breakeven ", DoubleToString(be, _Digits),
         " | Bid ", DoubleToString(bid, _Digits), " | Ask ", DoubleToString(ask, _Digits));
   Print("Context : ST ", DoubleToString(stValue, _Digits),
         " (", (stDirection == -1 ? "UPTREND" : (stDirection == 1 ? "DOWNTREND" : "?")), ")",
         " | Trail ", (InpUseCandleTrail ? "CANDLE" : "GRID"),
         " | No-loss lock ", (g_candleLockActive ? "ON" : "OFF"));
   Print("================================");
}

//+------------------------------------------------------------------+
//| MONTHLY PROFIT TARGET                                            |
//+------------------------------------------------------------------+
string MonthGV(string tag, int key)
{
   return "CGEA_" + IntegerToString(MagicNumber) + "_" +
          IntegerToString((long)AccountInfoInteger(ACCOUNT_LOGIN)) + "_" + tag + "_" + IntegerToString(key);
}

// Realized P/L (profit + swap + commission + fee) of this EA (magic + symbol) since the 1st of this month
double GetRealizedSince(datetime from)
{
   if(!HistorySelect(from, TimeCurrent() + 60)) return 0.0;

   double sum = 0.0;
   int total = HistoryDealsTotal();
   for(int i = 0; i < total; i++)
   {
      ulong deal = HistoryDealGetTicket(i);
      if(deal == 0) continue;
      if(HistoryDealGetInteger(deal, DEAL_MAGIC) != MagicNumber) continue;
      if(HistoryDealGetString(deal, DEAL_SYMBOL) != _Symbol) continue;

      long type = HistoryDealGetInteger(deal, DEAL_TYPE);
      if(type != DEAL_TYPE_BUY && type != DEAL_TYPE_SELL) continue;

      sum += HistoryDealGetDouble(deal, DEAL_PROFIT) +
             HistoryDealGetDouble(deal, DEAL_SWAP) +
             HistoryDealGetDouble(deal, DEAL_COMMISSION) +
             HistoryDealGetDouble(deal, DEAL_FEE);
   }
   return sum;
}

double GetMonthRealizedProfit()
{
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   dt.day = 1; dt.hour = 0; dt.min = 0; dt.sec = 0;
   return GetRealizedSince(StructToTime(dt));
}

double GetDayRealizedProfit()
{
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   dt.hour = 0; dt.min = 0; dt.sec = 0;
   return GetRealizedSince(StructToTime(dt));
}

// A pause (monthly / daily target) is over: restart in the current SuperTrend direction
void RearmAfterPause(string tag)
{
   waitingForBuffer   = false;
   waitingForRecovery = false;
   g_waitingReentry   = false;
   g_reentryCount     = 0;
   ResetReentryTouch();

   if(stDirection == 0 || currentMode != 0) return;   // ST not ready yet: normal initial-entry logic will start it

   int  m       = (stDirection == -1) ? 1 : 2;
   bool allowed = (m == 1 && AllowBuy) || (m == 2 && AllowSell);
   if(!allowed) return;

   waitingForBuffer = true;
   bufferSTLine     = (m == 1) ? SymbolInfoDouble(_Symbol, SYMBOL_ASK) - g_EntryBuffer - _Point
                               : SymbolInfoDouble(_Symbol, SYMBOL_BID) + g_EntryBuffer + _Point;
   bufferDirection  = m;
   g_activeTrendDir = (m == 1) ? 1 : -1;

   Print(tag, " -> starting in current trend: ", (m == 1 ? "BUY" : "SELL"));
}

void CheckMonthlyTarget()
{
   if(MonthlyProfitTargetPct <= 0.0 && MonthlyLossLimitPct <= 0.0) return;

   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   int key = dt.year * 100 + dt.mon;

   // ---- first tick of a (new) month, or first run after attaching ----
   if(key != g_monthKey)
   {
      bool wasHalt = g_monthHalt;
      bool rollover = (g_monthKey != 0);
      g_monthKey = key;

      string gvBase = MonthGV("BASE", key);
      string gvHit  = MonthGV("HIT",  key);

      g_monthRealized = GetMonthRealizedProfit();

      if(GlobalVariableCheck(gvBase))
         g_monthBase = GlobalVariableGet(gvBase);
      else
      {
         // estimate month-start balance: current balance minus what this EA made this month
         g_monthBase = AccountInfoDouble(ACCOUNT_BALANCE) - g_monthRealized;
         if(g_monthBase <= 0.0) g_monthBase = AccountInfoDouble(ACCOUNT_BALANCE);
         GlobalVariableSet(gvBase, g_monthBase);
      }

      double hitVal  = GlobalVariableCheck(gvHit) ? GlobalVariableGet(gvHit) : 0.0;   // 1 = target hit, 2 = loss limit hit
      g_monthHalt     = (hitVal > 0.0);
      g_monthHaltLoss = (hitVal >= 2.0);

      Print("MONTHLY LIMITS | month ", key,
            " | base balance ", DoubleToString(g_monthBase, 2),
            " | target +", DoubleToString(MonthlyProfitTargetPct, 2), "% = ",
            DoubleToString(g_monthBase * MonthlyProfitTargetPct / 100.0, 2),
            " | loss limit -", DoubleToString(MonthlyLossLimitPct, 2), "% = ",
            DoubleToString(g_monthBase * MonthlyLossLimitPct / 100.0, 2),
            " | realized so far ", DoubleToString(g_monthRealized, 2),
            (g_monthHalt ? (g_monthHaltLoss ? " | LOSS LIMIT ALREADY HIT this month -> trading paused"
                                            : " | TARGET ALREADY HIT this month -> trading paused") : ""));

      if(wasHalt && !g_monthHalt && !g_dayHalt && !g_manualPause && rollover)
         RearmAfterPause("MONTHLY RESTART | new month");
   }

   if(g_monthHalt) return;
   if(g_monthBase <= 0.0) return;

   // realized part is refreshed at most once per second (history scan), floating part every tick
   static uint lastMs = 0;
   uint nowMs = GetTickCount();
   if(nowMs - lastMs >= 1000)
   {
      lastMs = nowMs;
      g_monthRealized = GetMonthRealizedProfit();
   }

   double floating = GetBasketProfit(POSITION_TYPE_BUY, MagicNumber) +
                     GetBasketProfit(POSITION_TYPE_SELL, MagicNumber);
   double monthPL  = g_monthRealized + floating;
   g_monthPLPct    = monthPL / g_monthBase * 100.0;

   bool hitTarget = (MonthlyProfitTargetPct > 0.0 && g_monthPLPct >= MonthlyProfitTargetPct);
   bool hitLoss   = (MonthlyLossLimitPct    > 0.0 && g_monthPLPct <= -MonthlyLossLimitPct);
   if(!hitTarget && !hitLoss) return;

   // ---- MONTHLY TARGET or MONTHLY LOSS LIMIT HIT ----
   string tag = hitLoss ? "MONTHLY LOSS LIMIT" : "MONTHLY TARGET";
   Print("===== ", tag, " HIT =====");
   if(hitLoss)
      Print("Month ", key, " P/L ", DoubleToString(monthPL, 2), " (", DoubleToString(g_monthPLPct, 2),
            "%) <= -", DoubleToString(MonthlyLossLimitPct, 2), "% of base ", DoubleToString(g_monthBase, 2));
   else
      Print("Month ", key, " P/L ", DoubleToString(monthPL, 2), " (", DoubleToString(g_monthPLPct, 2),
            "%) >= target ", DoubleToString(MonthlyProfitTargetPct, 2), "% of base ", DoubleToString(g_monthBase, 2));
   Print("Realized ", DoubleToString(g_monthRealized, 2), " | Floating ", DoubleToString(floating, 2),
         " | Open trades closed, trading PAUSED until next month");
   Print("==============================");

   g_monthHalt     = true;
   g_monthHaltLoss = hitLoss;
   GlobalVariableSet(MonthGV("HIT", key), hitLoss ? 2.0 : 1.0);

   waitingForBuffer   = false;
   waitingForRecovery = false;
   g_waitingReentry   = false;

   // book the profit now: close everything
   {
      string why = hitLoss ? "MONTHLY LOSS LIMIT HIT | " + DoubleToString(g_monthPLPct, 2) + "% <= -" +
                             DoubleToString(MonthlyLossLimitPct, 2) + "%"
                           : "MONTHLY TARGET HIT | " + DoubleToString(g_monthPLPct, 2) + "% >= " +
                             DoubleToString(MonthlyProfitTargetPct, 2) + "%";
      LogBasketClose(why, POSITION_TYPE_BUY);
      CloseAll(POSITION_TYPE_BUY, MagicNumber);
      LogBasketClose(why, POSITION_TYPE_SELL);
      CloseAll(POSITION_TYPE_SELL, MagicNumber);
      lastExitReason = (hitLoss ? "Monthly Loss Limit (" : "Monthly Target (") + DoubleToString(g_monthPLPct, 2) + "%)";
      currentMode    = 0;
   }
}

void CheckDailyTarget()
{
   if(DailyProfitTargetPct <= 0.0 && DailyLossLimitPct <= 0.0) return;

   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   int key = dt.year * 10000 + dt.mon * 100 + dt.day;

   // ---- first tick of a (new) day, or first run after attaching ----
   if(key != g_dayKey)
   {
      bool wasHalt  = g_dayHalt;
      bool rollover = (g_dayKey != 0);
      g_dayKey = key;

      string gvBase = MonthGV("DBASE", key);
      string gvHit  = MonthGV("DHIT",  key);

      g_dayRealized = GetDayRealizedProfit();

      if(GlobalVariableCheck(gvBase))
         g_dayBase = GlobalVariableGet(gvBase);
      else
      {
         // estimate day-start balance: current balance minus what this EA made today
         g_dayBase = AccountInfoDouble(ACCOUNT_BALANCE) - g_dayRealized;
         if(g_dayBase <= 0.0) g_dayBase = AccountInfoDouble(ACCOUNT_BALANCE);
         GlobalVariableSet(gvBase, g_dayBase);
      }

      double hitVal = GlobalVariableCheck(gvHit) ? GlobalVariableGet(gvHit) : 0.0;   // 1 = target hit, 2 = loss limit hit
      g_dayHalt     = (hitVal > 0.0);
      g_dayHaltLoss = (hitVal >= 2.0);

      Print("DAILY LIMITS | day ", key,
            " | base balance ", DoubleToString(g_dayBase, 2),
            " | target +", DoubleToString(DailyProfitTargetPct, 2), "% = ",
            DoubleToString(g_dayBase * DailyProfitTargetPct / 100.0, 2),
            " | loss limit -", DoubleToString(DailyLossLimitPct, 2), "% = ",
            DoubleToString(g_dayBase * DailyLossLimitPct / 100.0, 2),
            " | realized so far ", DoubleToString(g_dayRealized, 2),
            (g_dayHalt ? (g_dayHaltLoss ? " | LOSS LIMIT ALREADY HIT today -> trading paused"
                                        : " | TARGET ALREADY HIT today -> trading paused") : ""));

      if(wasHalt && !g_dayHalt && !g_monthHalt && !g_manualPause && rollover)
         RearmAfterPause("DAILY RESTART | new day");
   }

   if(g_dayHalt)   return;
   if(g_monthHalt) return;            // month already paused
   if(g_dayBase <= 0.0) return;

   // realized part is refreshed at most once per second (history scan), floating part every tick
   static uint lastMs = 0;
   uint nowMs = GetTickCount();
   if(nowMs - lastMs >= 1000)
   {
      lastMs = nowMs;
      g_dayRealized = GetDayRealizedProfit();
   }

   double floating = GetBasketProfit(POSITION_TYPE_BUY, MagicNumber) +
                     GetBasketProfit(POSITION_TYPE_SELL, MagicNumber);
   double dayPL    = g_dayRealized + floating;
   g_dayPLPct      = dayPL / g_dayBase * 100.0;

   bool hitTarget = (DailyProfitTargetPct > 0.0 && g_dayPLPct >= DailyProfitTargetPct);
   bool hitLoss   = (DailyLossLimitPct   > 0.0 && g_dayPLPct <= -DailyLossLimitPct);
   if(!hitTarget && !hitLoss) return;

   // ---- DAILY TARGET or DAILY LOSS LIMIT HIT ----
   string tag = hitLoss ? "DAILY LOSS LIMIT" : "DAILY TARGET";
   Print("===== ", tag, " HIT =====");
   if(hitLoss)
      Print("Day ", key, " P/L ", DoubleToString(dayPL, 2), " (", DoubleToString(g_dayPLPct, 2),
            "%) <= -", DoubleToString(DailyLossLimitPct, 2), "% of base ", DoubleToString(g_dayBase, 2));
   else
      Print("Day ", key, " P/L ", DoubleToString(dayPL, 2), " (", DoubleToString(g_dayPLPct, 2),
            "%) >= target ", DoubleToString(DailyProfitTargetPct, 2), "% of base ", DoubleToString(g_dayBase, 2));
   Print("Realized ", DoubleToString(g_dayRealized, 2), " | Floating ", DoubleToString(floating, 2),
         " | Open trades closed, trading PAUSED until next day");
   Print("============================");

   g_dayHalt     = true;
   g_dayHaltLoss = hitLoss;
   GlobalVariableSet(MonthGV("DHIT", key), hitLoss ? 2.0 : 1.0);

   waitingForBuffer   = false;
   waitingForRecovery = false;
   g_waitingReentry   = false;

   // book the profit now: close everything
   {
      string why = hitLoss ? "DAILY LOSS LIMIT HIT | " + DoubleToString(g_dayPLPct, 2) + "% <= -" +
                             DoubleToString(DailyLossLimitPct, 2) + "%"
                           : "DAILY TARGET HIT | " + DoubleToString(g_dayPLPct, 2) + "% >= " +
                             DoubleToString(DailyProfitTargetPct, 2) + "%";
      LogBasketClose(why, POSITION_TYPE_BUY);
      CloseAll(POSITION_TYPE_BUY, MagicNumber);
      LogBasketClose(why, POSITION_TYPE_SELL);
      CloseAll(POSITION_TYPE_SELL, MagicNumber);
      lastExitReason = (hitLoss ? "Daily Loss Limit (" : "Daily Target (") + DoubleToString(g_dayPLPct, 2) + "%)";
      currentMode    = 0;
   }
}

//+------------------------------------------------------------------+
//| CHART BUTTONS: CLOSE ALL TRADES (2-click confirm) + PAUSE/RESUME  |
//+------------------------------------------------------------------+
#define BTN_CLOSEALL "CGEA_BTN_CLOSEALL"
#define BTN_PAUSE    "CGEA_BTN_PAUSE"

void CreateButton(string name, int y, string text)
{
   if(ObjectFind(0, name) < 0)
      ObjectCreate(0, name, OBJ_BUTTON, 0, 0, 0);

   ObjectSetInteger(0, name, OBJPROP_CORNER,      CORNER_RIGHT_UPPER);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE,   160);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE,   y);
   ObjectSetInteger(0, name, OBJPROP_XSIZE,       150);
   ObjectSetInteger(0, name, OBJPROP_YSIZE,       28);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE,    9);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE,  false);
   ObjectSetInteger(0, name, OBJPROP_STATE,       false);
   ObjectSetInteger(0, name, OBJPROP_ZORDER,      10);
   ObjectSetString (0, name, OBJPROP_TEXT,        text);
}

void SetButton(string name, string text, color bg, color fg)
{
   if(ObjectFind(0, name) < 0) return;
   if(ObjectGetString(0, name, OBJPROP_TEXT) != text)
      ObjectSetString(0, name, OBJPROP_TEXT, text);
   ObjectSetInteger(0, name, OBJPROP_BGCOLOR,     bg);
   ObjectSetInteger(0, name, OBJPROP_BORDER_COLOR, bg);
   ObjectSetInteger(0, name, OBJPROP_COLOR,       fg);
}

void CreateButtons()
{
   CreateButton(BTN_CLOSEALL, 25, "CLOSE ALL TRADES");
   CreateButton(BTN_PAUSE,    60, "PAUSE TRADING");
   UpdateButtons();
}

void UpdateButtons()
{
   if(!InpShowButtons) return;

   if(g_closeAllArmed && GetTickCount() - g_closeAllArmedMs > 4000)
      g_closeAllArmed = false;                       // confirm window expired

   SetButton(BTN_CLOSEALL,
             g_closeAllArmed ? "CONFIRM? CLICK AGAIN" : "CLOSE ALL TRADES",
             g_closeAllArmed ? clrRed : clrFireBrick, clrWhite);
   SetButton(BTN_PAUSE,
             g_manualPause ? "RESUME TRADING" : "PAUSE TRADING",
             g_manualPause ? clrSeaGreen : clrDimGray, clrWhite);
}

void HandleCloseAllClick()
{
   uint now = GetTickCount();

   // first click: arm, second click within 4 s: execute
   if(!g_closeAllArmed)
   {
      g_closeAllArmed   = true;
      g_closeAllArmedMs = now;
      Print("CLOSE ALL: click the button again within 4 seconds to confirm.");
      UpdateButtons();
      return;
   }
   g_closeAllArmed = false;

   int nB = CountPositions(POSITION_TYPE_BUY,  MagicNumber);
   int nS = CountPositions(POSITION_TYPE_SELL, MagicNumber);
   Print("MANUAL CLOSE ALL (button) | BUY ", nB, " / SELL ", nS, " open on ", _Symbol);

   LogBasketClose("MANUAL CLOSE ALL (button pressed by user)", POSITION_TYPE_BUY);
   CloseAll(POSITION_TYPE_BUY, MagicNumber);
   LogBasketClose("MANUAL CLOSE ALL (button pressed by user)", POSITION_TYPE_SELL);
   CloseAll(POSITION_TYPE_SELL, MagicNumber);

   lastExitReason = "Manual Close All";
   g_manualPause  = true;                           // do not re-open by itself right after a manual close
   SetRemoteAlgoVar(false);

   int left = CountPositions(POSITION_TYPE_BUY, MagicNumber) + CountPositions(POSITION_TYPE_SELL, MagicNumber);
   if(left > 0)
      Print("WARNING: ", left, " position(s) did NOT close (see errors above). Press CLOSE ALL again.");
   else
   {
      currentMode        = 0;
      waitingForBuffer   = false;
      waitingForRecovery = false;
      g_waitingReentry   = false;
      ResetReentryTouch();
   }

   Print("EA PAUSED after Close All. Press RESUME TRADING to start again.");
   UpdateButtons();
}

bool g_lastRemoteEnabled = true;

void SetRemoteAlgoVar(bool enabled)
{
   GlobalVariableSet("MT5ALGO_ENABLED", enabled ? 1.0 : 0.0);
   g_lastRemoteEnabled = enabled;
}

// Keep chart PAUSE/RESUME in sync with the web dashboard Algo ON/OFF button.
void SyncRemotePause()
{
   if(!GlobalVariableCheck("MT5ALGO_ENABLED")) return;
   bool remoteOn = (GlobalVariableGet("MT5ALGO_ENABLED") > 0.5);
   if(remoteOn == g_lastRemoteEnabled) return;
   g_lastRemoteEnabled = remoteOn;

   if(!remoteOn && !g_manualPause)
   {
      g_manualPause = true;
      Print("EA PAUSED from web dashboard (Algo OFF).");
      UpdateButtons();
   }
   else if(remoteOn && g_manualPause)
   {
      g_manualPause = false;
      Print("EA RESUMED from web dashboard (Algo ON).");
      if(currentMode == 0 && !g_halted && !g_monthHalt && !g_dayHalt)
         RearmAfterPause("WEB RESUME");
      UpdateButtons();
   }
}

void HandlePauseClick()
{
   if(!g_manualPause)
   {
      g_manualPause = true;
      SetRemoteAlgoVar(false);
      Print("EA PAUSED manually: no new entries / grid levels. Open trades are still managed (trail / exits).");
   }
   else
   {
      g_manualPause = false;
      SetRemoteAlgoVar(true);
      Print("EA RESUMED manually.");
      if(currentMode == 0 && !g_halted && !g_monthHalt && !g_dayHalt)
         RearmAfterPause("MANUAL RESUME");
   }
   UpdateButtons();
}

void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
{
   if(id != CHARTEVENT_OBJECT_CLICK) return;
   if(sparam != BTN_CLOSEALL && sparam != BTN_PAUSE) return;

   ObjectSetInteger(0, sparam, OBJPROP_STATE, false);   // un-press the button

   if(sparam == BTN_CLOSEALL) HandleCloseAllClick();
   else                       HandlePauseClick();

   ChartRedraw();
}

//+------------------------------------------------------------------+
//| SL of the EARLIEST open position of this basket (level-1 trade)   |
//+------------------------------------------------------------------+
double GetFirstEntrySL(ENUM_POSITION_TYPE type)
{
   datetime firstTime = 0;
   ulong    firstTkt  = 0;
   double   firstSL   = 0.0;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket <= 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != MagicNumber) continue;
      if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) != type) continue;

      datetime t = (datetime)PositionGetInteger(POSITION_TIME);
      if(firstTkt == 0 || t < firstTime || (t == firstTime && ticket < firstTkt))
      {
         firstTime = t;
         firstTkt  = ticket;
         firstSL   = PositionGetDouble(POSITION_SL);
      }
   }
   return firstSL;
}

//+------------------------------------------------------------------+
//| CHART HUD: open P/L (top-left) + "if SLs hit" (top-center)        |
//+------------------------------------------------------------------+
#define HUD_PNL  "CGEA_HUD_PNL"
#define HUD_RISK "CGEA_HUD_RISK"
#define HUD_NOSL "CGEA_HUD_NOSL"
#define HUD_FLIP "CGEA_HUD_FLIP"
#define FF_LINE  "CGEA_FF_LINE"
#define HUD_TGT  "CGEA_HUD_TGT"
#define CT_BUY   "CGEA_CT_BUY_LINE"
#define CT_SELL  "CGEA_CT_SELL_LINE"
double g_ctPrevBid = 0.0, g_ctPrevAsk = 0.0;

void HudLabel(string name, ENUM_ANCHOR_POINT anchor, int x, int y, int fontSize)
{
   if(ObjectFind(0, name) < 0)
      ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0);

   ObjectSetInteger(0, name, OBJPROP_CORNER,     CORNER_LEFT_UPPER);
   ObjectSetInteger(0, name, OBJPROP_ANCHOR,     anchor);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE,  x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE,  y);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE,   fontSize);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetString (0, name, OBJPROP_FONT,       "Arial Bold");
   ObjectSetString (0, name, OBJPROP_TEXT,       "");
}

void HudSet(string name, string text, color clr)
{
   if(ObjectFind(0, name) < 0) return;
   if(ObjectGetString(0, name, OBJPROP_TEXT) != text)
      ObjectSetString(0, name, OBJPROP_TEXT, text);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
}

string SignedMoney(double v)
{
   return (v >= 0 ? "+" : "") + DoubleToString(v, 2);
}

void CreateHud()
{
   HudLabel(HUD_PNL,  ANCHOR_RIGHT_UPPER, 0,  8, 13);   // left half of the centered pair
   HudLabel(HUD_RISK, ANCHOR_LEFT_UPPER,  0,  8, 13);   // right half of the centered pair
   HudLabel(HUD_NOSL, ANCHOR_UPPER,       0, 32, 10);   // small line under the pair
   HudLabel(HUD_FLIP, ANCHOR_UPPER,       0, 54, 11);   // 'if Fast Flip' loss line
   HudLabel(HUD_TGT,  ANCHOR_UPPER,       0, 76, 11);   // 'if Cycle Target hits' profit line
}

// Orange dashed line at the Fast Flip trigger price (removed when no trades)
void FastFlipLine(bool show, double price)
{
   if(!show)
   {
      if(ObjectFind(0, FF_LINE) >= 0) ObjectDelete(0, FF_LINE);
      return;
   }
   if(ObjectFind(0, FF_LINE) < 0)
   {
      ObjectCreate(0, FF_LINE, OBJ_HLINE, 0, 0, price);
      ObjectSetInteger(0, FF_LINE, OBJPROP_COLOR,      clrOrange);
      ObjectSetInteger(0, FF_LINE, OBJPROP_STYLE,      STYLE_DASH);
      ObjectSetInteger(0, FF_LINE, OBJPROP_WIDTH,      1);
      ObjectSetInteger(0, FF_LINE, OBJPROP_SELECTABLE, false);
      ObjectSetString (0, FF_LINE, OBJPROP_TOOLTIP,    "Fast Flip trigger");
   }
   ObjectSetDouble(0, FF_LINE, OBJPROP_PRICE, price);
}

// ---------------- CYCLE TARGET (two draggable lines: BUY = green, SELL = red) ----------------
void StyleTargetLine(string line, color clr, string tip)
{
   ObjectSetInteger(0, line, OBJPROP_COLOR,      clr);
   ObjectSetInteger(0, line, OBJPROP_STYLE,      STYLE_DASH);
   ObjectSetInteger(0, line, OBJPROP_WIDTH,      2);
   ObjectSetInteger(0, line, OBJPROP_SELECTABLE, true);
   ObjectSetString (0, line, OBJPROP_TOOLTIP,    tip);
}

void PlaceTargetLine(string line, double px, color clr, string tip)
{
   if(ObjectFind(0, line) < 0)
      ObjectCreate(0, line, OBJ_HLINE, 0, 0, px);
   ObjectSetDouble(0, line, OBJPROP_PRICE, px);
   StyleTargetLine(line, clr, tip);
}

// Web dashboard / phone sets a target through a global variable (written by the Controller EA).
// >0 = move/create the line, 0 = remove it. Consumed once.
void ApplyWebTarget(string gv, string line, color clr, string tip, string label)
{
   if(!GlobalVariableCheck(gv)) return;
   double px = GlobalVariableGet(gv);
   GlobalVariableDel(gv);
   g_ctPrevBid = 0.0;
   g_ctPrevAsk = 0.0;
   if(px <= 0.0)
   {
      ObjectDelete(0, line);
      Print(label, " Cycle Target cleared from web.");
      return;
   }
   PlaceTargetLine(line, px, clr, tip);
   Print(label, " Cycle Target set from web: ", DoubleToString(px, _Digits));
}

void SyncCycleTargetFromWeb()
{
   ApplyWebTarget("CGEA_CT_BUY",  CT_BUY,  clrLime, "BUY Cycle Target - drag to change",  "BUY");
   ApplyWebTarget("CGEA_CT_SELL", CT_SELL, clrRed,  "SELL Cycle Target - drag to change", "SELL");
}

double CycleTargetLevel(bool buy)
{
   SyncCycleTargetFromWeb();
   string line = buy ? CT_BUY : CT_SELL;
   if(ObjectFind(0, line) < 0) return 0.0;
   return ObjectGetDouble(0, line, OBJPROP_PRICE);
}

void InitOneTarget(string line, double input_px, color clr, string tip, string tag)
{
   string gv = "CGEA_CT_INPUT_" + tag + "_" + _Symbol + "_" + IntegerToString(MagicNumber);
   double last = GlobalVariableCheck(gv) ? GlobalVariableGet(gv) : -1.0;
   if(input_px > 0.0 && (ObjectFind(0, line) < 0 || MathAbs(input_px - last) > _Point))
      PlaceTargetLine(line, input_px, clr, tip);
   GlobalVariableSet(gv, input_px);
   if(ObjectFind(0, line) >= 0)
      StyleTargetLine(line, clr, tip);
}

void InitCycleTargetLine()
{
   InitOneTarget(CT_BUY,  CycleTargetBuyPrice,  clrLime, "BUY Cycle Target - drag to change",  "B");
   InitOneTarget(CT_SELL, CycleTargetSellPrice, clrRed,  "SELL Cycle Target - drag to change", "S");
}

// total P/L (incl. swap, no slippage) of this EA's positions if closed at 'price' (onlyType: -1 all, 0 BUY, 1 SELL)
double ProfitAtPrice(double price, int &cnt, int onlyType = -1)
{
   double total = 0.0;
   cnt = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk <= 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != MagicNumber) continue;
      ENUM_POSITION_TYPE pt = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      if(onlyType >= 0 && (int)pt != onlyType) continue;
      double p = 0.0;
      if(OrderCalcProfit(pt == POSITION_TYPE_BUY ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol,
                         PositionGetDouble(POSITION_VOLUME), PositionGetDouble(POSITION_PRICE_OPEN), price, p))
         total += p + PositionGetDouble(POSITION_SWAP);
      cnt++;
   }
   return total;
}

// BUY basket -> closes at the BUY target (bid crosses it upward). SELL basket -> closes at the SELL target
// (ask crosses it downward). Crossing only: a line on the wrong side never fires instantly.
void CheckCycleTarget()
{
   double tb = CycleTargetLevel(true);
   double ts = CycleTargetLevel(false);
   if(tb <= 0.0 && ts <= 0.0) { g_ctPrevBid = 0.0; g_ctPrevAsk = 0.0; return; }

   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   int nB = CountPositions(POSITION_TYPE_BUY,  MagicNumber);
   int nS = CountPositions(POSITION_TYPE_SELL, MagicNumber);

   bool hitB = (tb > 0.0 && nB > 0 && g_ctPrevBid > 0.0 && g_ctPrevBid < tb && bid >= tb);
   bool hitS = (ts > 0.0 && nS > 0 && g_ctPrevAsk > 0.0 && g_ctPrevAsk > ts && ask <= ts);
   g_ctPrevBid = bid;
   g_ctPrevAsk = ask;
   if(!hitB && !hitS) return;

   bool closedAny = false;
   for(int side = 0; side < 2; side++)
   {
      bool isBuy = (side == 0);
      if(isBuy ? !hitB : !hitS) continue;
      double tgt = isBuy ? tb : ts;
      ENUM_POSITION_TYPE pt = isBuy ? POSITION_TYPE_BUY : POSITION_TYPE_SELL;

      int cnt = 0;
      double expected = ProfitAtPrice(tgt, cnt, (int)pt);
      Print("CYCLE TARGET HIT (", (isBuy ? "BUY" : "SELL"), ") @ ", DoubleToString(tgt, _Digits),
            " | closing ", cnt, " trades | expected P/L ", DoubleToString(expected, 2));

      LogBasketClose("CYCLE TARGET " + (isBuy ? "BUY " : "SELL ") + DoubleToString(tgt, _Digits), pt);
      CloseAll(pt, MagicNumber);

      if(CountPositions(pt, MagicNumber) > 0)
      {
         Print("WARNING: ", CountPositions(pt, MagicNumber), " ", (isBuy ? "BUY" : "SELL"),
               " position(s) did NOT close; will retry on the next cross.");
         continue;
      }
      ObjectDelete(0, isBuy ? CT_BUY : CT_SELL);   // clear the hit line so resuming never re-triggers it
      closedAny = true;
   }
   if(!closedAny) return;

   g_ctPrevBid = 0.0;
   g_ctPrevAsk = 0.0;
   HudSet(HUD_TGT, "", clrLime);

   g_lastBasketCount  = 0;   // closed by us, skip closure handler
   lastExitReason     = "Cycle Target";
   currentMode        = 0;
   waitingForBuffer   = false;
   waitingForRecovery = false;
   g_waitingReentry   = false;
   ResetReentryTouch();
   if(InpPauseAfterCycleTarget)
   {
      g_manualPause = true;
      SetRemoteAlgoVar(false);
      Print("EA PAUSED after Cycle Target. Tap Algo ON on dashboard (or RESUME TRADING on chart) to start again.");
      UpdateButtons();
   }
}

void PublishExpected()
{
   static uint last = 0;
   uint nowMs = GetTickCount();
   if(nowMs - last < 1000) return;
   last = nowMs;

   // always publish the current SuperTrend side (+1 BUY / -1 SELL), trades or no trades
   if(stDirection != 0)
      GlobalVariableSet("CGEA_TREND", (stDirection == -1) ? 1.0 : -1.0);
   // cycle targets: expected P/L if price reaches each line (published for the web dashboard)
   double tb = CycleTargetLevel(true);
   double ts = CycleTargetLevel(false);
   int bn = 0, sn = 0;
   double bp = (tb > 0.0) ? ProfitAtPrice(tb, bn, (int)POSITION_TYPE_BUY)  : 0.0;
   double sp = (ts > 0.0) ? ProfitAtPrice(ts, sn, (int)POSITION_TYPE_SELL) : 0.0;
   GlobalVariableSet("CGEA_TB_PX",  tb);
   GlobalVariableSet("CGEA_TB_PNL", bp);
   GlobalVariableSet("CGEA_TB_N",   bn);
   GlobalVariableSet("CGEA_TS_PX",  ts);
   GlobalVariableSet("CGEA_TS_PNL", sp);
   GlobalVariableSet("CGEA_TS_N",   sn);

   // fast flip: total result if price reaches the Fast Flip trigger and the basket is cut
   double ffPx = 0.0, ffPnl = 0.0;
   int allN = 0;
   if(g_FastFlip > 0.0 && stValue > 0.0)
   {
      int nb = CountPositions(POSITION_TYPE_BUY, MagicNumber);
      int ns = CountPositions(POSITION_TYPE_SELL, MagicNumber);
      if(nb + ns > 0)
      {
         int dir = (currentMode == 1 || currentMode == 2) ? currentMode : (nb >= ns ? 1 : 2);
         ffPx  = (dir == 1) ? stValue - g_FastFlip : stValue + g_FastFlip;
         ffPnl = ProfitAtPrice(ffPx, allN);
      }
   }
   GlobalVariableSet("CGEA_FF_PX",  ffPx);
   GlobalVariableSet("CGEA_FF_PNL", ffPnl);
}

void UpdateHud()
{
   if(!InpShowHud) return;

   static uint lastMs = 0;
   uint nowMs = GetTickCount();
   if(nowMs - lastMs < 250) return;
   lastMs = nowMs;

   int    n = 0, noSL = 0, buys = 0, sells = 0;
   double pnl = 0.0, atSL = 0.0;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket <= 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != MagicNumber) continue;

      n++;
      if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) buys++; else sells++;
      pnl += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);

      double sl = PositionGetDouble(POSITION_SL);
      if(sl <= 0.0) { noSL++; continue; }

      ENUM_POSITION_TYPE pt = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      double p = 0.0;
      if(OrderCalcProfit(pt == POSITION_TYPE_BUY ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol,
                         PositionGetDouble(POSITION_VOLUME), PositionGetDouble(POSITION_PRICE_OPEN), sl, p))
         atSL += p;
   }

   // keep the center labels centered when the chart is resized
   int  cx      = (int)(ChartGetInteger(0, CHART_WIDTH_IN_PIXELS) / 2);
   bool hasRisk = (n - noSL > 0);
   ObjectSetInteger(0, HUD_NOSL, OBJPROP_XDISTANCE, cx);
   if(hasRisk)
   {
      ObjectSetInteger(0, HUD_PNL,  OBJPROP_ANCHOR,    ANCHOR_RIGHT_UPPER);   // P/L ends just left of center
      ObjectSetInteger(0, HUD_PNL,  OBJPROP_XDISTANCE, cx - 20);
      ObjectSetInteger(0, HUD_RISK, OBJPROP_XDISTANCE, cx + 20);              // risk starts just right of center
   }
   else
   {
      ObjectSetInteger(0, HUD_PNL,  OBJPROP_ANCHOR,    ANCHOR_UPPER);         // only P/L: centered alone
      ObjectSetInteger(0, HUD_PNL,  OBJPROP_XDISTANCE, cx);
   }

   if(n == 0)
   {
      HudSet(HUD_PNL,  "", clrLime);
      HudSet(HUD_RISK, "", clrLime);
      HudSet(HUD_NOSL, "", clrOrange);
      HudSet(HUD_FLIP, "", clrOrange);
      HudSet(HUD_TGT,  "", clrLime);
      FastFlipLine(false, 0);
      return;
   }

   // ---- 'If Fast Flip': total result if price reaches the Fast Flip trigger and the basket is cut ----
   bool   hasFlip = false;
   double ffPrice = 0.0, atFlip = 0.0;
   if(g_FastFlip > 0.0 && stValue > 0.0)
   {
      int dir = (currentMode == 1 || currentMode == 2) ? currentMode : (buys >= sells ? 1 : 2);
      ffPrice = (dir == 1) ? stValue - g_FastFlip : stValue + g_FastFlip;
      for(int j = PositionsTotal() - 1; j >= 0; j--)
      {
         ulong tk = PositionGetTicket(j);
         if(tk <= 0) continue;
         if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
         if(PositionGetInteger(POSITION_MAGIC) != MagicNumber) continue;
         ENUM_POSITION_TYPE pt2 = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
         double p2 = 0.0;
         if(OrderCalcProfit(pt2 == POSITION_TYPE_BUY ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol,
                            PositionGetDouble(POSITION_VOLUME), PositionGetDouble(POSITION_PRICE_OPEN), ffPrice, p2))
            atFlip += p2 + PositionGetDouble(POSITION_SWAP);
      }
      hasFlip = true;
   }
   FastFlipLine(hasFlip, ffPrice);
   ObjectSetInteger(0, HUD_FLIP, OBJPROP_XDISTANCE, cx);
   if(hasFlip)
      HudSet(HUD_FLIP, "If Fast Flip cuts: " + SignedMoney(atFlip) + " " + AccountInfoString(ACCOUNT_CURRENCY) +
                       "  @ " + DoubleToString(ffPrice, _Digits),
             atFlip >= 0 ? clrLime : clrOrange);
   else
      HudSet(HUD_FLIP, "", clrOrange);

   // ---- 'If Cycle Target hits': expected profit when price reaches the line of the RUNNING side (no slippage) ----
   double hb = CycleTargetLevel(true);
   double hs = CycleTargetLevel(false);
   ObjectSetInteger(0, HUD_TGT, OBJPROP_XDISTANCE, cx);
   string tgtTxt = "";
   double tgtSum = 0.0;
   string curC = AccountInfoString(ACCOUNT_CURRENCY);
   if(hb > 0.0 && currentMode != 2)
   {
      int bn = 0;
      double bp = ProfitAtPrice(hb, bn, (int)POSITION_TYPE_BUY);
      tgtSum += bp;
      tgtTxt += "BUY Target: " + (bn > 0 ? SignedMoney(bp) + " " + curC + " " : "") + "@ " + DoubleToString(hb, _Digits);
   }
   if(hs > 0.0 && currentMode != 1)
   {
      int sn = 0;
      double sp = ProfitAtPrice(hs, sn, (int)POSITION_TYPE_SELL);
      tgtSum += sp;
      tgtTxt += (tgtTxt != "" ? "   |   " : "") + "SELL Target: " + (sn > 0 ? SignedMoney(sp) + " " + curC + " " : "") + "@ " + DoubleToString(hs, _Digits);
   }
   if(tgtTxt != "")
      HudSet(HUD_TGT, tgtTxt, tgtSum >= 0 ? clrLime : clrOrangeRed);
   else
      HudSet(HUD_TGT, "", clrLime);

   string cur = AccountInfoString(ACCOUNT_CURRENCY);

   HudSet(HUD_PNL, "Open P/L: " + SignedMoney(pnl) + " " + cur + "  (" + IntegerToString(n) + " trades)",
          pnl >= 0 ? clrLime : clrRed);

   if(n - noSL > 0)
      HudSet(HUD_RISK, "If SL hit: " + SignedMoney(atSL) + " " + cur +
                       "  [SL " + IntegerToString(n - noSL) + "/" + IntegerToString(n) + "]",
             atSL >= 0 ? clrLime : clrOrangeRed);
   else
      HudSet(HUD_RISK, "", clrLime);

   HudSet(HUD_NOSL, noSL > 0 ? IntegerToString(noSL) + " trade(s) have NO SL" : "", clrOrange);
}

//+------------------------------------------------------------------+
//| WHY can't the EA open a trade right now? ("" = it can)           |
//+------------------------------------------------------------------+
string EntryBlockReason()
{
   if(g_halted)      return "EA HALTED after Max Basket Loss (stays halted until the EA is re-attached / test restarted)";
   if(g_monthHalt)   return g_monthHaltLoss ? "MONTHLY loss limit reached - paused until next month"
                                            : "MONTHLY target reached - paused until next month";
   if(g_dayHalt)     return g_dayHaltLoss ? "DAILY loss limit reached - paused until next day"
                                          : "DAILY target reached - paused until next day";
   if(g_manualPause) return "MANUAL pause (press RESUME TRADING)";

   if(!IsWithinTradingSession())
   {
      MqlDateTime dt;
      TimeToStruct(TimeCurrent(), dt);
      return "OUTSIDE trading session | server time " + StringFormat("%02d:%02d", dt.hour, dt.min) +
             " | New York " + NewYorkStartTime + "-" + NewYorkEndTime + (TradeNewYorkSession ? "" : " (OFF)") +
             " | Sydney "   + SydneyStartTime  + "-" + SydneyEndTime  + (TradeSydneySession  ? "" : " (OFF)");
   }

   if(!IsSpreadAcceptable())
   {
      double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
      double sp = (point > 0) ? (SymbolInfoDouble(_Symbol, SYMBOL_ASK) - SymbolInfoDouble(_Symbol, SYMBOL_BID)) / point : 0;
      return "SPREAD too high: " + DoubleToString(sp, 0) + " > MaxSpreadPoints " + DoubleToString(MaxSpreadPoints, 0);
   }
   return "";
}

// prints only when the reason CHANGES (no spam), and only while the EA actually wants to trade
void LogEntryBlocked()
{
   if(!(waitingForBuffer || waitingForRecovery || g_waitingReentry || currentMode > 0)) return;

   static string last = "";
   string r = EntryBlockReason();
   if(r == last) return;

   if(r != "")            Print("ENTRY BLOCKED: ", r);
   else if(last != "")    Print("ENTRY UNBLOCKED: new trades / grid levels are allowed again");
   last = r;
}

//+------------------------------------------------------------------+
int OnInit()
{
   ApplyProfile();
   ParseSessionTimes();

   stValue = 0; stDirection = 0; prevSTDirection = 0;
   waitingForBuffer = false; bufferSTLine = 0; bufferDirection = 0;
   currentMode = 0;
   waitingForRecovery = false; lastClosePrice = 0;
   maxDrawdown = 0; maxBasketProfit = 0;
   lastBarTime = 0; lastExitReason = "None"; bigCandleExitBar = 0;
   g_halted = false;
   g_fastFlipArmed = true;

   g_martingaleLevel     = 0;
   g_cycleMaxLevels      = 0;
   g_lastBasketCount     = 0;
   g_lastCycleProfit     = 0.0;
   g_lastBasketCloseTime = 0;

   g_activeTrendDir = 0;
   g_waitingReentry = false;
   g_reentryCount   = 0;
   ResetReentryTouch();

   g_gridAnchor      = 0.0;
   g_gridFilled      = 0;
   g_basketBestEntry = 0.0;

   Print("Candle Grid EA V2.52 Initialized | ", _Symbol,
         " | Profile: ", g_ProfileName,
         " | EntryBuf: ", DoubleToString(g_EntryBuffer, 2),
         " | FastFlip: ", DoubleToString(g_FastFlip, 2),
         " | Recovery: ", DoubleToString(g_RecoveryBuffer, 2),
         " | GridGap: ", DoubleToString(g_GridGap, 2),
         " | BigCandle: ", DoubleToString(g_BigCandle, 1),
         " | Pullback: ", DoubleToString(g_Pullback, 1),
         " | ATR: ", ATR_Period, " | Factor: ", DoubleToString(ST_Factor, 2),
         " | TF: ", EnumToString(TF),
         " | Trail: ", (InpUseCandleTrail ? "CANDLE" : "GRID"));

   if(InitialLot < SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN))
      Print("InitialLot is below broker min lot. EA will use the min lot instead.");

   if(MaxFirstSLPoints > 0 && FirstSLMinDistancePoints > MaxFirstSLPoints)
      Print("WARNING: FirstSLMinDistancePoints (", DoubleToString(FirstSLMinDistancePoints, 2),
            ") is bigger than MaxFirstSLPoints (", DoubleToString(MaxFirstSLPoints, 2),
            "). Min distance will win. Fix the inputs.");

   AdoptExistingPositions();

   if(InpShowHud) CreateHud();
   InitCycleTargetLine();
   if(InpShowButtons) CreateButtons();

   return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
//| Re-attach safety: pick up positions this EA already has open     |
//+------------------------------------------------------------------+
void AdoptExistingPositions()
{
   int nB = CountPositions(POSITION_TYPE_BUY,  MagicNumber);
   int nS = CountPositions(POSITION_TYPE_SELL, MagicNumber);
   if(nB == 0 && nS == 0) return;

   ENUM_POSITION_TYPE type = (nB >= nS) ? POSITION_TYPE_BUY : POSITION_TYPE_SELL;
   int n = (nB >= nS) ? nB : nS;

   datetime firstTime = 0;
   double   firstPrice = 0, best = 0;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket <= 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != MagicNumber) continue;
      if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) != type) continue;

      double   po = PositionGetDouble(POSITION_PRICE_OPEN);
      datetime t  = (datetime)PositionGetInteger(POSITION_TIME);
      if(firstTime == 0 || t < firstTime) { firstTime = t; firstPrice = po; }
      if(type == POSITION_TYPE_BUY) best = MathMax(best, po);
      else                          best = (best <= 0) ? po : MathMin(best, po);
   }

   currentMode       = (type == POSITION_TYPE_BUY) ? 1 : 2;
   g_activeTrendDir  = (type == POSITION_TYPE_BUY) ? 1 : -1;
   g_gridAnchor      = firstPrice;
   g_gridFilled      = n;
   g_lastBasketCount = n;
   g_cycleMaxLevels  = n;
   g_basketBestEntry = best;

   Print("Adopted ", n, " existing ", (currentMode == 1 ? "BUY" : "SELL"),
         " position(s) | Anchor: ", DoubleToString(firstPrice, _Digits),
         " | Best entry: ", DoubleToString(best, _Digits));
}

void OnDeinit(const int reason)
{
   if(ShowIndicator)
      ObjectsDeleteAll(0, "ST_Line_");
   if(reason == REASON_REMOVE)               // keep the yellow lines on reload / input change
      ObjectsDeleteAll(0, "BigCandle_VL_");
   if(reason == REASON_REMOVE) { ObjectDelete(0, CT_BUY); ObjectDelete(0, CT_SELL); }
   ObjectDelete(0, HUD_TGT);
   string gvs[] = {"CGEA_TREND","CGEA_TB_PX","CGEA_TB_PNL","CGEA_TB_N","CGEA_TS_PX","CGEA_TS_PNL","CGEA_TS_N","CGEA_FF_PX","CGEA_FF_PNL"};
   for(int g = 0; g < ArraySize(gvs); g++) GlobalVariableDel(gvs[g]);
   ObjectDelete(0, HUD_RISK);
   ObjectDelete(0, HUD_PNL);
   ObjectDelete(0, HUD_NOSL);
      ObjectDelete(0, HUD_FLIP);
      ObjectDelete(0, FF_LINE);
   ObjectDelete(0, BTN_CLOSEALL);
   ObjectDelete(0, BTN_PAUSE);
   Comment("");
}

//+------------------------------------------------------------------+
//| OnTick                                                           |
//+------------------------------------------------------------------+
void OnTick()
{
   SyncRemotePause();
   datetime currentBarTime = iTime(_Symbol, TF, 0);
   bool isNewCandle = (currentBarTime > 0 && currentBarTime != lastBarTime);

   // Calculate on every new candle, AND keep retrying every tick until the first
   // valid SuperTrend exists (history may still be loading right after attaching).
   if(isNewCandle || stDirection == 0)
   {
      static uint lastTryMs  = 0;
      static bool lastFailed = false;
      uint nowMs = GetTickCount();

      if(!lastFailed || nowMs - lastTryMs >= 1000)   // throttle retries to 1/sec
      {
         lastTryMs = nowMs;
         if(CalculateSupertrend())
         {
            lastFailed  = false;
            lastBarTime = currentBarTime;
            // Publish SuperTrend side for MT5_Controller_EA dashboard display (+1=BUY, -1=SELL)
            GlobalVariableSet("CGEA_TREND", (stDirection == -1) ? 1.0 : (stDirection == 1 ? -1.0 : 0.0));
            CheckSuperTrendSignal();
            prevSTDirection = stDirection;
         }
         else
            lastFailed = true;
      }
   }

   DrawBigCandleLine();
   CheckMonthlyTarget();
   CheckDailyTarget();
   CheckCycleTarget();
   CheckBasketClosure();

   if(waitingForBuffer)
      HandleBufferEntry();

   CheckFastFlip();
   CheckBigCandleExit();
   CheckBasketLoss();

   if(waitingForRecovery)
      HandleRecovery();

   if(g_waitingReentry)
      CheckReentry();

   if(currentMode > 0 && !waitingForBuffer && !waitingForRecovery && !g_waitingReentry)
   {
      ManageGrid();

      if(InpUseCandleTrail)
      {
         // TRUE: candle-based trail on all trades of the basket
         TrailCandleSL(false);
      }
      else
      {
         // FALSE: old Grid Trail (unchanged)
         ENUM_POSITION_TYPE posType = (currentMode == 1) ? POSITION_TYPE_BUY : POSITION_TYPE_SELL;
         int openCount = CountPositions(posType, MagicNumber);
         if(openCount == 1 && InpTrailFirstEntry)
            UpdateFirstEntrySL(isNewCandle);
         else if(openCount >= MathMax(2, GridTrailMinTrades))
            TrailGridSL();

         // Immediate big-candle SL lock works even when InpUseCandleTrail is FALSE
         if(InpCandleLockOnBig)
            TrailCandleSL(true);
      }
   }

   UpdateButtons();
   UpdateDashboard();
   UpdateHud();
   PublishExpected();
   LogEntryBlocked();
}

// SuperTrend value of every calculated bar (so re-entry (ii) can use the line AS IT WAS on each candle)
double   g_stHist[];
datetime g_stHistTime[];
int      g_stHistBars = 0;

double STAtBar(datetime t)
{
   for(int i = g_stHistBars - 1; i >= 0; i--)
      if(g_stHistTime[i] == t) return g_stHist[i];
   return 0.0;
}

//+------------------------------------------------------------------+
//| SuperTrend                                                       |
//+------------------------------------------------------------------+
bool CalculateSupertrend()
{
   int barsToCalc = 300;
   double highArr[], lowArr[], closeArr[];
   datetime timeArr[];

   ArraySetAsSeries(highArr, false);
   ArraySetAsSeries(lowArr, false);
   ArraySetAsSeries(closeArr, false);
   ArraySetAsSeries(timeArr, false);

   if(CopyHigh(_Symbol, TF, 1, barsToCalc, highArr) < barsToCalc) return false;
   if(CopyLow(_Symbol, TF, 1, barsToCalc, lowArr) < barsToCalc) return false;
   if(CopyClose(_Symbol, TF, 1, barsToCalc, closeArr) < barsToCalc) return false;
   if(CopyTime(_Symbol, TF, 1, barsToCalc, timeArr) < barsToCalc) return false;

   double atrBuf[];
   ArrayResize(atrBuf, barsToCalc);
   ArrayResize(g_stHist, barsToCalc);
   ArrayResize(g_stHistTime, barsToCalc);
   g_stHistBars = barsToCalc;
   double trSum = 0;

   for(int i = 0; i < barsToCalc; i++)
   {
      double tr = highArr[i] - lowArr[i];
      if(i > 0)
      {
         double hl = MathAbs(highArr[i] - closeArr[i-1]);
         double ll = MathAbs(lowArr[i] - closeArr[i-1]);
         tr = MathMax(tr, MathMax(hl, ll));
      }
      if(i < ATR_Period)
      {
         trSum += tr;
         if(i == ATR_Period - 1)
            atrBuf[i] = trSum / ATR_Period;
         else
            atrBuf[i] = tr;
      }
      else
      {
         atrBuf[i] = (tr + (ATR_Period - 1) * atrBuf[i-1]) / ATR_Period;
      }
   }

   double prevUpper = 0, prevLower = 0, prevTrend = 0;
   int prevDirectionLocal = 1;

   for(int i = 0; i < barsToCalc; i++)
   {
      double hl2 = (highArr[i] + lowArr[i]) / 2.0;
      double atr = atrBuf[i];
      double basicUpper = hl2 + ST_Factor * atr;
      double basicLower = hl2 - ST_Factor * atr;
      double lowerBand = basicLower;
      double upperBand = basicUpper;

      double lastTrend = prevTrend;
      int lastDir = prevDirectionLocal;

      if(i > 0)
      {
         double prevClose = closeArr[i-1];
         if(basicLower > prevLower || prevClose < prevLower)
            lowerBand = basicLower;
         else
            lowerBand = prevLower;

         if(basicUpper < prevUpper || prevClose > prevUpper)
            upperBand = basicUpper;
         else
            upperBand = prevUpper;

         int currentDir = prevDirectionLocal;
         if(prevDirectionLocal == -1 && closeArr[i] > prevUpper)
            currentDir = 1;
         else if(prevDirectionLocal == 1 && closeArr[i] < prevLower)
            currentDir = -1;

         prevDirectionLocal = currentDir;
         prevTrend = (currentDir == 1) ? lowerBand : upperBand;
      }
      else
      {
         prevDirectionLocal = 1;
         prevTrend = lowerBand;
      }

      prevUpper = upperBand;
      prevLower = lowerBand;

      g_stHist[i]     = prevTrend;
      g_stHistTime[i] = timeArr[i];

      if(ShowIndicator && i >= barsToCalc - 150)
      {
         if(i > 0 && lastDir == prevDirectionLocal)
         {
            string objName = "ST_Line_" + IntegerToString((long)timeArr[i-1]);
            if(ObjectFind(0, objName) < 0)
            {
               ObjectCreate(0, objName, OBJ_TREND, 0, timeArr[i-1], lastTrend, timeArr[i], prevTrend);
               ObjectSetInteger(0, objName, OBJPROP_COLOR, prevDirectionLocal == 1 ? clrGreen : clrRed);
               ObjectSetInteger(0, objName, OBJPROP_WIDTH, 2);
               ObjectSetInteger(0, objName, OBJPROP_RAY_RIGHT, false);
               ObjectSetInteger(0, objName, OBJPROP_SELECTABLE, false);
            }
            else
            {
               ObjectSetDouble(0, objName, OBJPROP_PRICE, 0, lastTrend);
               ObjectSetDouble(0, objName, OBJPROP_PRICE, 1, prevTrend);
               ObjectSetInteger(0, objName, OBJPROP_COLOR, prevDirectionLocal == 1 ? clrGreen : clrRed);
            }
         }
      }
   }

   stValue = prevTrend;
   stDirection = (prevDirectionLocal == 1) ? -1 : 1;

   return true;
}

//+------------------------------------------------------------------+
//| ENTRY 1 - SuperTrend flip                                        |
//+------------------------------------------------------------------+
void CheckSuperTrendSignal()
{
   if(prevSTDirection == 0)
   {
      if(stDirection != 0 && currentMode == 0 && !waitingForBuffer && !waitingForRecovery)
      {
         int newModeInit = (stDirection == -1) ? 1 : 2;
         bool allowedInit = (newModeInit == 1 && AllowBuy) || (newModeInit == 2 && AllowSell);

         if(allowedInit)
         {
            waitingForBuffer = true;
            // start immediately in the current trend: make the buffer condition true right now
            bufferSTLine     = (newModeInit == 1) ? SymbolInfoDouble(_Symbol, SYMBOL_ASK) - g_EntryBuffer - _Point
                                                  : SymbolInfoDouble(_Symbol, SYMBOL_BID) + g_EntryBuffer + _Point;
            bufferDirection  = newModeInit;
            g_activeTrendDir = (newModeInit == 1) ? 1 : -1;

            Print("Initial SuperTrend (starting immediately in current trend): ", (stDirection == -1 ? "UPTREND" : "DOWNTREND"),
                  " | ST: ", DoubleToString(stValue, _Digits),
                  " | Waiting buffer ", DoubleToString(g_EntryBuffer, 2),
                  " -> ", (newModeInit == 1 ? "BUY" : "SELL"));
         }
      }
      return;
   }

   if(stDirection == prevSTDirection) return;

   int newMode = (stDirection == -1) ? 1 : 2;
   bool allowed = (newMode == 1 && AllowBuy) || (newMode == 2 && AllowSell);

   if(currentMode == newMode && currentMode != 0)
   {
      Print("SuperTrend confirmed flip to ", (newMode == 1 ? "BUY" : "SELL"),
            " - already trading this direction (Fast Flip got here first).");
      return;
   }

   Print("SUPERTREND FLIP! ",
         (prevSTDirection == -1 ? "UPTREND->DOWNTREND" : "DOWNTREND->UPTREND"),
         " | New ST: ", DoubleToString(stValue, _Digits));

   // new trend: reset re-entry state
   g_activeTrendDir  = (stDirection == -1) ? 1 : -1;
   g_basketBestEntry = 0.0;
   g_waitingReentry  = false;
   g_reentryCount    = 0;
   ResetReentryTouch();

   if(currentMode == 1)
   {
      lastClosePrice = SymbolInfoDouble(_Symbol, SYMBOL_BID);
      LogBasketClose("SUPERTREND FLIP | " + (prevSTDirection == -1 ? "UPTREND->DOWNTREND" : "DOWNTREND->UPTREND") +
                     " | New ST " + DoubleToString(stValue, _Digits), POSITION_TYPE_BUY);
      CloseAll(POSITION_TYPE_BUY, MagicNumber);
   }
   else if(currentMode == 2)
   {
      lastClosePrice = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
      LogBasketClose("SUPERTREND FLIP | " + (prevSTDirection == -1 ? "UPTREND->DOWNTREND" : "DOWNTREND->UPTREND") +
                     " | New ST " + DoubleToString(stValue, _Digits), POSITION_TYPE_SELL);
      CloseAll(POSITION_TYPE_SELL, MagicNumber);
   }

   waitingForRecovery = false;
   currentMode        = 0;
   lastExitReason     = "SuperTrend Flip";

   if(allowed)
   {
      waitingForBuffer = true;
      bufferSTLine     = stValue;
      bufferDirection  = newMode;

      Print("Waiting buffer ", DoubleToString(g_EntryBuffer, 2),
            " from ST ", DoubleToString(stValue, _Digits),
            " -> ", (newMode == 1 ? "BUY" : "SELL"));
   }
   else
   {
      Print("Flip to ", (newMode == 1 ? "BUY" : "SELL"), " but side not allowed. Idle.");
      waitingForBuffer = false;
   }
}

//+------------------------------------------------------------------+
void HandleBufferEntry()
{
   if(!waitingForBuffer) return;

   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);

   bool confirmed = false;
   if(bufferDirection == 1 && ask >= bufferSTLine + g_EntryBuffer) confirmed = true;
   if(bufferDirection == 2 && bid <= bufferSTLine - g_EntryBuffer) confirmed = true;

   if(!confirmed) return;
   if(!CanOpenNewTrade()) return;

   if(!PlaceFirstEntry(bufferDirection)) return;   // retry next tick if order failed

   currentMode      = bufferDirection;
   waitingForBuffer = false;
   g_waitingReentry = false;
   g_activeTrendDir = (bufferDirection == 1) ? 1 : -1;

   Print("BUFFER CONFIRMED | Starting ", (currentMode == 1 ? "BUY" : "SELL"),
         " grid @ ", DoubleToString(currentMode == 1 ? ask : bid, _Digits));
}

//+------------------------------------------------------------------+
//| ENTRY 3 - Fast Flip                                              |
//+------------------------------------------------------------------+
void CheckFastFlip()
{
   if(g_FastFlip <= 0) return;
   if(stValue <= 0 || stDirection == 0) return;

   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);

   // re-arm the "flat" fast flip once price is back on the trend side of the ST line
   if((stDirection == -1 && bid > stValue) || (stDirection == 1 && ask < stValue))
      g_fastFlipArmed = true;

   int  newMode  = 0;
   bool fromFlat = false;

   // A) in a trade: price crosses ST by FastFlip against it -> reverse
   if(currentMode == 1 && bid <= stValue - g_FastFlip)      newMode = 2;
   else if(currentMode == 2 && ask >= stValue + g_FastFlip) newMode = 1;
   // B) NOT in a trade (basket already stopped out / waiting): the crash must still be caught.
   //    Uptrend ST + price falls FastFlip below ST -> SELL | Downtrend ST + price rises FastFlip above ST -> BUY
   else if(currentMode == 0 && g_fastFlipArmed)
   {
      if(stDirection == -1 && bid <= stValue - g_FastFlip)      newMode = 2;
      else if(stDirection == 1 && ask >= stValue + g_FastFlip)  newMode = 1;
      fromFlat = (newMode != 0);
   }

   if(newMode == 0) return;

   bool allowed = (newMode == 1 && AllowBuy) || (newMode == 2 && AllowSell);
   if(!allowed) return;
   if(!CanOpenNewTrade()) return;

   ENUM_POSITION_TYPE closeType = (newMode == 1) ? POSITION_TYPE_SELL : POSITION_TYPE_BUY;

   Print("FAST FLIP", (fromFlat ? " (from flat)" : ""), "! ",
         (newMode == 2 ? "->SELL" : "->BUY"),
         " | ST: ", DoubleToString(stValue, _Digits),
         " | Trigger: ", DoubleToString(newMode == 2 ? stValue - g_FastFlip : stValue + g_FastFlip, _Digits),
         " | Price: ", DoubleToString(newMode == 2 ? bid : ask, _Digits));

   lastClosePrice = (newMode == 2) ? bid : ask;
   LogBasketClose("FAST FLIP | price crossed ST " + DoubleToString(stValue, _Digits) +
                  " by " + DoubleToString(g_FastFlip, 1) + " against the basket | reversing to " +
                  (newMode == 2 ? "SELL" : "BUY"), closeType);
   CloseAll(closeType, MagicNumber);

   g_lastBasketCount  = 0;   // basket closed by us, skip closure handler
   lastExitReason     = "Fast Flip (" + DoubleToString(g_FastFlip, 1) + ")";
   waitingForRecovery = false;
   waitingForBuffer   = false;
   currentMode        = 0;
   if(fromFlat) g_fastFlipArmed = false;   // one flat-fast-flip until price returns to the trend side

   g_activeTrendDir  = (newMode == 1) ? 1 : -1;
   g_basketBestEntry = 0.0;
   g_waitingReentry  = false;
   g_reentryCount    = 0;
   ResetReentryTouch();

   if(PlaceFirstEntry(newMode))
   {
      currentMode = newMode;
      Print("Fast Flip -> ", (newMode == 1 ? "BUY" : "SELL"), " grid started immediately.");
   }
   else
   {
      // order failed: retry through buffer logic (confirms at once)
      waitingForBuffer = true;
      bufferDirection  = newMode;
      bufferSTLine     = (newMode == 1) ? ask - g_EntryBuffer - _Point : bid + g_EntryBuffer + _Point;
      Print("Fast Flip order failed, will retry.");
   }
}

//+------------------------------------------------------------------+
//| Big Candle Exit                                                  |
//+------------------------------------------------------------------+
void CheckBigCandleExit()
{
   if(currentMode == 0) return;
   if(g_BigCandle <= 0) return;

   datetime currentBar = iTime(_Symbol, TF, 0);
   if(currentBar == bigCandleExitBar) return;

   ENUM_POSITION_TYPE posType = (currentMode == 1) ? POSITION_TYPE_BUY : POSITION_TYPE_SELL;
   if(CountPositions(posType, MagicNumber) == 0) return;

   double prevHigh = iHigh(_Symbol, TF, 1);
   double prevLow  = iLow(_Symbol, TF, 1);
   if(prevHigh <= 0 || prevLow <= 0) return;

   double candleSize = prevHigh - prevLow;
   if(candleSize < g_BigCandle) return;

   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);

   bool pullback = false;
   if(currentMode == 1 && bid < prevHigh - g_Pullback) pullback = true;
   if(currentMode == 2 && ask > prevLow + g_Pullback)  pullback = true;
   if(!pullback) return;

   double basketProfit = GetBasketProfit(posType, MagicNumber);
   if(basketProfit <= 0) return;

   lastClosePrice = (currentMode == 1) ? bid : ask;

   Print("BIG CANDLE EXIT | Size: ", DoubleToString(candleSize, 1),
         " | PnL: ", DoubleToString(basketProfit, 2));

   LogBasketClose("BIG CANDLE EXIT | prev candle size " + DoubleToString(candleSize, 1) +
                  " >= " + DoubleToString(g_BigCandle, 1) +
                  " | pullback >= " + DoubleToString(g_Pullback, 1) +
                  " from candle " + (currentMode == 1 ? "High " + DoubleToString(prevHigh, _Digits)
                                                      : "Low "  + DoubleToString(prevLow, _Digits)) +
                  " | basket in profit " + DoubleToString(basketProfit, 2), posType);
   CloseAll(posType, MagicNumber);
   lastExitReason   = "Big Candle Exit (" + DoubleToString(candleSize, 1) + ")";
   bigCandleExitBar = currentBar;

   currentMode        = 0;
   waitingForRecovery = true;
   g_waitingReentry   = false;
}

//+------------------------------------------------------------------+
//| Max Basket Loss                                                  |
//+------------------------------------------------------------------+
void CheckBasketLoss()
{
   if(currentMode == 0) return;
   if(MaxBasketLossUSD <= 0) return;

   ENUM_POSITION_TYPE targetType = (currentMode == 1) ? POSITION_TYPE_BUY : POSITION_TYPE_SELL;
   double totalProfit = GetBasketProfit(targetType, MagicNumber);

   if(totalProfit <= -MaxBasketLossUSD)
   {
      Print("MAX BASKET LOSS HIT! Loss: ", DoubleToString(MathAbs(totalProfit), 2));

      LogBasketClose("MAX BASKET LOSS | floating " + DoubleToString(totalProfit, 2) +
                     " <= -" + DoubleToString(MaxBasketLossUSD, 2) + " | EA HALTED", targetType);
      CloseAll(targetType, MagicNumber);
      lastExitReason = "Max Basket Loss (" + DoubleToString(MathAbs(totalProfit), 2) + ")";

      currentMode        = 0;
      waitingForBuffer   = false;
      waitingForRecovery = false;
      g_waitingReentry   = false;
      g_halted           = true;

      Print("Trading HALTED after Max Basket Loss. Remove/re-attach EA to continue.");
   }
}

//+------------------------------------------------------------------+
//| Recovery after Big Candle exit                                   |
//+------------------------------------------------------------------+
void HandleRecovery()
{
   if(!waitingForRecovery) return;
   if(lastClosePrice == 0) return;

   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);

   int newMode = 0;
   if(stDirection == -1 && AllowBuy  && bid > lastClosePrice + g_RecoveryBuffer) newMode = 1;
   if(stDirection ==  1 && AllowSell && ask < lastClosePrice - g_RecoveryBuffer) newMode = 2;

   if(newMode == 0) return;
   if(!CanOpenNewTrade()) return;
   if(!PlaceFirstEntry(newMode)) return;

   currentMode        = newMode;
   waitingForRecovery = false;
   g_waitingReentry   = false;
   g_activeTrendDir   = (newMode == 1) ? 1 : -1;
   lastExitReason     = "None";

   Print("RECOVERY -> Starting ", (newMode == 1 ? "BUY" : "SELL"), " grid");
}

//+------------------------------------------------------------------+
//| First entry of a basket (resets ladder anchor in PlaceOrder)     |
//+------------------------------------------------------------------+
bool PlaceFirstEntry(int dir)
{
   ENUM_ORDER_TYPE t = (dir == 1) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   if(!PlaceOrder(t, GetCurrentCycleLot(), 1)) return false;
   g_lastBasketCount = 1;
   g_cycleMaxLevels  = MathMax(g_cycleMaxLevels, 1);
   return true;
}

//+------------------------------------------------------------------+
//| LADDER GRID: levels = anchor + n * gap, nothing is skipped       |
//+------------------------------------------------------------------+
void ManageGrid()
{
   if(currentMode == 0 || g_gridAnchor <= 0 || g_gridFilled <= 0) return;
   if(g_GridGap <= 0) return;

   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);

   double move = (currentMode == 1) ? (ask - g_gridAnchor) : (g_gridAnchor - bid);
   if(move <= 0) return;

   int levelsDue   = (int)MathFloor(move / g_GridGap + 1e-9);
   int targetCount = MathMin(levelsDue + 1, MaxGridLevels);

   ENUM_ORDER_TYPE type = (currentMode == 1) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;

   while(g_gridFilled < targetCount)
   {
      if(!CanOpenNewTrade()) return;
      if(!PlaceOrder(type, GetNextLotSize(g_gridFilled), g_gridFilled + 1)) return;
   }
}

//+------------------------------------------------------------------+
//| Lots                                                             |
//+------------------------------------------------------------------+
double NormalizeLot(double lot)
{
   double minLot  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxLot  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double stepLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);

   if(stepLot > 0)
      lot = MathFloor(lot / stepLot + 1e-9) * stepLot;
   if(lot < minLot) lot = minLot;
   if(lot > maxLot) lot = maxLot;

   return NormalizeDouble(lot, 2);
}

double GetCurrentCycleLot()
{
   double lot = InitialLot;
   if(InpEnableCycleMartingale && g_martingaleLevel > 0)
      lot = InitialLot * MathPow(InpCycleMartingaleMult, g_martingaleLevel);
   if(InpMaxMartingaleLot > 0.0 && lot > InpMaxMartingaleLot)
      lot = InpMaxMartingaleLot;
   return NormalizeLot(lot);
}

double GetNextLotSize(int currentPositions)
{
   return GetCurrentCycleLot();
}

//+------------------------------------------------------------------+
//| Filters (new entries only)                                       |
//+------------------------------------------------------------------+
// "HH:MM" -> minutes since midnight, -1 if invalid
int ParseHHMM(string t)
{
   StringTrimLeft(t); StringTrimRight(t);
   string parts[];
   if(StringSplit(t, ':', parts) != 2) return -1;
   int h = (int)StringToInteger(parts[0]);
   int m = (int)StringToInteger(parts[1]);
   if(h < 0 || h > 24 || m < 0 || m > 59) return -1;
   if(h == 24 && m != 0) return -1;
   return (h % 24) * 60 + m;
}

int g_sydStart = 0, g_sydEnd = 0, g_nyStart = 0, g_nyEnd = 0;

void ParseSessionTimes()
{
   g_sydStart = ParseHHMM(SydneyStartTime);
   g_sydEnd   = ParseHHMM(SydneyEndTime);
   g_nyStart  = ParseHHMM(NewYorkStartTime);
   g_nyEnd    = ParseHHMM(NewYorkEndTime);

   if(UseSessionFilter && (g_sydStart < 0 || g_sydEnd < 0 || g_nyStart < 0 || g_nyEnd < 0))
      Print("WARNING: invalid session time. Use HH:MM (e.g. 22:30). Sydney ", SydneyStartTime, "-", SydneyEndTime,
            " | New York ", NewYorkStartTime, "-", NewYorkEndTime, ". Invalid sessions are treated as CLOSED.");
}

// minute-of-day inside [start, end) ; supports overnight (start > end); start == end = whole day
bool IsMinuteInSession(int nowMin, int startMin, int endMin)
{
   if(startMin < 0 || endMin < 0) return false;
   if(startMin == endMin) return true;
   if(startMin < endMin)
      return (nowMin >= startMin && nowMin < endMin);
   return (nowMin >= startMin || nowMin < endMin);
}

bool IsWithinTradingSession()
{
   if(!UseSessionFilter) return true;

   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   int nowMin = dt.hour * 60 + dt.min;

   bool inSydney  = TradeSydneySession  && IsMinuteInSession(nowMin, g_sydStart, g_sydEnd);
   bool inNewYork = TradeNewYorkSession && IsMinuteInSession(nowMin, g_nyStart, g_nyEnd);
   return (inSydney || inNewYork);
}

bool IsSpreadAcceptable()
{
   if(!UseSpreadFilter) return true;
   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   if(point <= 0) return true;
   double spreadPoints = (SymbolInfoDouble(_Symbol, SYMBOL_ASK) - SymbolInfoDouble(_Symbol, SYMBOL_BID)) / point;
   return (spreadPoints <= MaxSpreadPoints);
}

bool CanOpenNewTrade()
{
   if(g_halted) return false;
   if(g_monthHalt) return false;
   if(g_dayHalt) return false;
   if(g_manualPause) return false;
   return (IsWithinTradingSession() && IsSpreadAcceptable());
}

//+------------------------------------------------------------------+
//| Place Order                                                      |
//+------------------------------------------------------------------+
// Remote start/stop from the web dashboard (global variable set by MT5_Controller_EA).
// Missing variable = running. 0 = STOP: no new entries; open trades are still managed.
bool RemoteAlgoEnabled()
{
   if(!GlobalVariableCheck("MT5ALGO_ENABLED")) return true;
   return GlobalVariableGet("MT5ALGO_ENABLED") > 0.5;
}

bool PlaceOrder(ENUM_ORDER_TYPE type, double volume, int entryNum)
{
   if(!RemoteAlgoEnabled())
   {
      static datetime lastMsg = 0;
      if(TimeCurrent() - lastMsg > 60) { Print("Remote STOP active: new entry blocked."); lastMsg = TimeCurrent(); }
      return false;
   }
   MqlTradeRequest req;
   MqlTradeResult  res;
   ZeroMemory(req);
   ZeroMemory(res);

   bool   isBuy = (type == ORDER_TYPE_BUY);
   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double ask   = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid   = SymbolInfoDouble(_Symbol, SYMBOL_BID);

   req.action       = TRADE_ACTION_DEAL;
   req.symbol       = _Symbol;
   req.volume       = volume;
   req.type         = type;
   req.magic        = MagicNumber;
   req.deviation    = SlippagePoints;
   req.type_filling = GetFillingMode();
   req.comment      = "STGrid_V2 #" + IntegerToString(entryNum);
   req.price        = isBuy ? ask : bid;

   if(TakeProfitPoints > 0)
      req.tp = NormalizeDouble(isBuy ? req.price + TakeProfitPoints : req.price - TakeProfitPoints, _Digits);

   // SL on trade #1 and #2 = previous candle Low (BUY) / High (SELL), kept valid for broker stops level
   if(entryNum <= 2)
   {
      double sl = 0;
      if(FirstEntrySLMode == FIRST_SL_PREV_CANDLE)
         sl = isBuy ? iLow(_Symbol, TF, 1) : iHigh(_Symbol, TF, 1);
      else if(stValue > 0)
         sl = stValue;
      if(sl <= 0)
         sl = isBuy ? req.price - 100 * point : req.price + 100 * point;   // last-resort fallback

      // cap the risk of trade #1/#2: SL can never be farther than MaxFirstSLPoints from entry
      if(MaxFirstSLPoints > 0)
      {
         if(isBuy && (req.price - sl) > MaxFirstSLPoints)
         {
            sl = req.price - MaxFirstSLPoints;
            Print("First SL capped to max distance ", DoubleToString(MaxFirstSLPoints, 2), " -> ", DoubleToString(sl, _Digits));
         }
         else if(!isBuy && (sl - req.price) > MaxFirstSLPoints)
         {
            sl = req.price + MaxFirstSLPoints;
            Print("First SL capped to max distance ", DoubleToString(MaxFirstSLPoints, 2), " -> ", DoubleToString(sl, _Digits));
         }
      }

      double minDist = MathMax(MinStopDistance(), FirstSLMinDistancePoints);

      if(isBuy)
      {
         double maxSL = bid - minDist - point;
         if(sl > maxSL) { sl = maxSL; Print("First SL too close/wrong side, pushed to ", DoubleToString(sl, _Digits)); }
      }
      else
      {
         double minSL = ask + minDist + point;
         if(sl < minSL) { sl = minSL; Print("First SL too close/wrong side, pushed to ", DoubleToString(sl, _Digits)); }
      }
      req.sl = NormalizeDouble(sl, _Digits);
   }
   else
   {
      // trade #3+: same SL as the level-1 trade (its current SL) until the trail moves it
      double fsl = GetFirstEntrySL(isBuy ? POSITION_TYPE_BUY : POSITION_TYPE_SELL);
      if(fsl > 0)
      {
         double minDist2 = MinStopDistance();
         bool   slOk     = isBuy ? (fsl < bid - minDist2 - point)
                                 : (fsl > ask + minDist2 + point);
         if(slOk)
            req.sl = NormalizeDouble(fsl, _Digits);
         else
            Print("Entry #", entryNum, ": level-1 SL ", DoubleToString(fsl, _Digits),
                  " is not valid vs current price -> opened without SL (trail will handle it)");
      }
   }

   bool sent = OrderSend(req, res);

   if(sent && TradeOk(res))
   {
      double fill = (res.price > 0) ? res.price : req.price;

      if(entryNum == 1)
      {
         g_gridAnchor      = fill;
         g_gridFilled      = 1;
         g_basketBestEntry = fill;
         g_candleLockActive = false;   // new basket -> lock starts disengaged
      }
      else
      {
         g_gridFilled++;
         if(isBuy)  g_basketBestEntry = MathMax(g_basketBestEntry, fill);   // highest entry
         else       g_basketBestEntry = (g_basketBestEntry <= 0) ? fill : MathMin(g_basketBestEntry, fill); // lowest entry
      }

      Print((isBuy ? "BUY" : "SELL"), " Grid Entry #", entryNum,
            " @ ", DoubleToString(fill, _Digits),
            " | Lot: ", DoubleToString(volume, 2),
            " | Best entry: ", DoubleToString(g_basketBestEntry, _Digits));
      return true;
   }

   Print((isBuy ? "BUY" : "SELL"), " Entry #", entryNum, " FAILED: ", res.comment,
         " | RetCode: ", res.retcode,
         " | Lot: ", DoubleToString(volume, 2),
         " | Filling: ", EnumToString(req.type_filling));
   return false;
}

//+------------------------------------------------------------------+
bool ClosePosition(ulong ticket, bool async = false)
{
   MqlTradeRequest req;
   MqlTradeResult  res;
   ZeroMemory(req);
   ZeroMemory(res);

   if(!PositionSelectByTicket(ticket)) return false;

   req.action       = TRADE_ACTION_DEAL;
   req.position     = ticket;
   req.symbol       = _Symbol;
   req.volume       = PositionGetDouble(POSITION_VOLUME);
   req.deviation    = SlippagePoints;
   req.magic        = MagicNumber;
   req.type_filling = GetFillingMode();

   ENUM_POSITION_TYPE type = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
   if(type == POSITION_TYPE_BUY)
   {
      req.price = SymbolInfoDouble(_Symbol, SYMBOL_BID);
      req.type  = ORDER_TYPE_SELL;
   }
   else
   {
      req.price = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
      req.type  = ORDER_TYPE_BUY;
   }

   if(async)
   {
      // fire-and-forget: the request is only queued; the caller verifies afterwards
      return OrderSendAsync(req, res);
   }

   bool sent = OrderSend(req, res);
   if(sent && TradeOk(res)) return true;

   Print("Close failed ticket ", ticket, " | ", res.comment, " | RetCode: ", res.retcode);
   return false;
}

// BULK close: all close orders are fired at once (async), then verified; leftovers are retried one by one.
// Much faster than closing position-by-position, like the MT5 "Close All" menu.
void CloseAll(ENUM_POSITION_TYPE type, int magic)
{
   ulong tickets[];
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket <= 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != magic) continue;
      if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) != type) continue;
      int n = ArraySize(tickets);
      ArrayResize(tickets, n + 1);
      tickets[n] = ticket;
   }
   int total = ArraySize(tickets);
   if(total == 0) return;

   // 1) send every close request immediately, without waiting for each answer
   for(int i = 0; i < total; i++)
      ClosePosition(tickets[i], true);

   // 2) wait (max 3s) until all of them are really closed
   uint t0 = GetTickCount();
   while(GetTickCount() - t0 < 3000)
   {
      if(CountPositions(type, magic) == 0) break;
      Sleep(20);
   }

   // 3) anything still open -> retry normally (synchronous)
   for(int i = 0; i < total; i++)
   {
      if(PositionSelectByTicket(tickets[i]))
         ClosePosition(tickets[i], false);
   }

   int left = CountPositions(type, magic);
   int closed = total - left;
   if(closed > 0)
      Print("Closed ", closed, " ", (type == POSITION_TYPE_BUY ? "BUY" : "SELL"), " positions (bulk, ",
            (GetTickCount() - t0), " ms)");
}

int CountPositions(ENUM_POSITION_TYPE type, int magic)
{
   int count = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket <= 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != magic) continue;
      if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == type) count++;
   }
   return count;
}

//+------------------------------------------------------------------+
//| Basket closure: martingale accounting + re-entry arming          |
//+------------------------------------------------------------------+
void CheckBasketClosure()
{
   int openNow = CountPositions(POSITION_TYPE_BUY, MagicNumber) +
                 CountPositions(POSITION_TYPE_SELL, MagicNumber);

   if(openNow > 0)
      g_cycleMaxLevels = MathMax(g_cycleMaxLevels, openNow);

   if(g_lastBasketCount > 0 && openNow == 0)
   {
      int dealsNeeded = MathMax(g_lastBasketCount, g_gridFilled);
      int cycleTrades = MathMax(MathMax(g_cycleMaxLevels, g_lastBasketCount), g_gridFilled);

      double basketNetProfit = 0.0;
      int dealsCount = 0;
      int cntSL = 0, cntTP = 0, cntSO = 0, cntExpert = 0, cntOther = 0;
      double minExit = 0.0, maxExit = 0.0;

      if(HistorySelect(TimeCurrent() - 86400, TimeCurrent() + 60))
      {
         int totalDeals = HistoryDealsTotal();
         for(int i = totalDeals - 1; i >= 0; i--)
         {
            ulong deal = HistoryDealGetTicket(i);
            if(deal > 0 && HistoryDealGetString(deal, DEAL_SYMBOL) == _Symbol &&
               HistoryDealGetInteger(deal, DEAL_MAGIC) == MagicNumber &&
               HistoryDealGetInteger(deal, DEAL_ENTRY) == DEAL_ENTRY_OUT)
            {
               basketNetProfit += HistoryDealGetDouble(deal, DEAL_PROFIT) +
                                  HistoryDealGetDouble(deal, DEAL_SWAP) +
                                  HistoryDealGetDouble(deal, DEAL_COMMISSION);
               ENUM_DEAL_REASON rsn = (ENUM_DEAL_REASON)HistoryDealGetInteger(deal, DEAL_REASON);
               if(rsn == DEAL_REASON_SL)          cntSL++;
               else if(rsn == DEAL_REASON_TP)     cntTP++;
               else if(rsn == DEAL_REASON_SO)     cntSO++;
               else if(rsn == DEAL_REASON_EXPERT) cntExpert++;
               else                               cntOther++;

               double xp = HistoryDealGetDouble(deal, DEAL_PRICE);
               if(minExit <= 0.0 || xp < minExit) minExit = xp;
               if(xp > maxExit) maxExit = xp;

               dealsCount++;
               if(dealsCount >= dealsNeeded)
                  break;
            }
         }
      }

      bool wasWin = (basketNetProfit > 0.0);
      g_lastCycleProfit = basketNetProfit;

      // ---- Journal: WHY did this basket close? ----
      string primary;
      if(cntExpert > 0)     primary = "EA EXIT -> " + lastExitReason;
      else if(cntSL > 0)    primary = "STOP LOSS HIT by broker (first-trade SL / trail SL)";
      else if(cntTP > 0)    primary = "TAKE PROFIT HIT";
      else if(cntSO > 0)    primary = "STOP OUT (margin call)";
      else if(cntOther > 0) primary = "CLOSED MANUALLY / by client";
      else                  primary = "UNKNOWN (no deal history found)";

      if(cntExpert == 0 && (cntSL > 0 || cntTP > 0 || cntSO > 0 || cntOther > 0))
         lastExitReason = primary;

      if(InpLogBasketClose)
      {
         Print("===== BASKET CLOSED =====");
         Print("Reason  : ", primary);
         Print("Deals   : SL ", cntSL, " | TP ", cntTP, " | StopOut ", cntSO,
               " | EA/Expert ", cntExpert, " | Other ", cntOther,
               " | Exit price range ", DoubleToString(minExit, _Digits), " - ", DoubleToString(maxExit, _Digits));
         Print("Result  : ", (wasWin ? "PROFIT " : "LOSS "), DoubleToString(basketNetProfit, 2),
               " | Trades in basket ", cycleTrades,
               " | Trail ", (InpUseCandleTrail ? "CANDLE" : "GRID"),
               " | No-loss lock ", (g_candleLockActive ? "ON" : "OFF"));
         Print("=========================");
      }

      // ---- Cycle martingale ----
      if(InpEnableCycleMartingale)
      {
         if(wasWin)
         {
            if(g_martingaleLevel > 0)
               Print("Cycle WIN +", DoubleToString(basketNetProfit, 2), " -> martingale reset.");
            g_martingaleLevel = 0;
         }
         else if(cycleTrades >= InpMinBasketTrades)
         {
            g_martingaleLevel++;
            if(InpMaxMartingaleLevel > 0 && g_martingaleLevel > InpMaxMartingaleLevel)
               g_martingaleLevel = InpMaxMartingaleLevel;
            Print("Basket LOSS ", DoubleToString(basketNetProfit, 2), " (", cycleTrades,
                  " trades). Martingale level: ", g_martingaleLevel,
                  " | Next lot: ", DoubleToString(GetCurrentCycleLot(), 2));
         }
         else
         {
            Print("Small/chop loss ", DoubleToString(basketNetProfit, 2), " (", cycleTrades,
                  " trades) < Min Basket. Martingale unchanged (level ", g_martingaleLevel, ").");
         }
      }

      g_cycleMaxLevels      = 0;
      g_lastBasketCloseTime = TimeCurrent();
      g_gridAnchor          = 0.0;
      g_gridFilled          = 0;

      // ---- Re-entry arming ----
      // Only when NO other entry flow (buffer / recovery) is active and EA not halted.
      bool otherFlowActive = (waitingForBuffer || waitingForRecovery);
      int  curTrendDir     = (stDirection == -1) ? 1 : (stDirection == 1 ? -1 : 0);
      bool sideAllowed     = (g_activeTrendDir > 0 && AllowBuy) || (g_activeTrendDir < 0 && AllowSell);

      if(InpAllowReentryOnSL && !otherFlowActive && !g_halted && !g_monthHalt && !g_dayHalt && !g_manualPause &&
         g_activeTrendDir != 0 && curTrendDir == g_activeTrendDir && sideAllowed)
      {
         if(wasWin)
            g_reentryCount = 0;

         currentMode = 0;

         if(InpMaxReentries == 0 || g_reentryCount < InpMaxReentries)
         {
            g_waitingReentry = true;
            ResetReentryTouch();

            Print("Basket closed (", (wasWin ? "Profit " : "Loss "), DoubleToString(basketNetProfit, 2),
                  "). Trend still ", (g_activeTrendDir > 0 ? "BUY" : "SELL"),
                  ". Re-entry armed #", g_reentryCount + 1,
                  " | Break level (basket best entry): ", DoubleToString(g_basketBestEntry, _Digits));
         }
         else
         {
            g_waitingReentry = false;
            Print("Max re-entries (", InpMaxReentries, ") reached. Waiting for next ST flip.");
         }
      }
      else
      {
         g_waitingReentry = false;
         if(!otherFlowActive)
            currentMode = 0;
      }
   }

   g_lastBasketCount = openNow;
}

//+------------------------------------------------------------------+
//| Re-entry order helper                                            |
//+------------------------------------------------------------------+
bool TryReentry(int dir, string why)
{
   ENUM_ORDER_TYPE t = (dir == 1) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   if(!PlaceOrder(t, GetCurrentCycleLot(), 1)) return false;

   currentMode       = dir;
   g_lastBasketCount = 1;
   g_cycleMaxLevels  = 1;
   g_reentryCount++;
   g_waitingReentry  = false;
   ResetReentryTouch();

   Print("RE-ENTRY ", (dir == 1 ? "BUY" : "SELL"), " | ", why, " | #", g_reentryCount);
   return true;
}

//+------------------------------------------------------------------+
//| Re-entry conditions                                              |
//|  (i)  break of last basket's best entry price                    |
//|  (ii) ST touch alert candle, then break of that candle           |
//+------------------------------------------------------------------+
void CheckReentry()
{
   if(!g_waitingReentry) return;

   int curTrendDir = (stDirection == -1) ? 1 : (stDirection == 1 ? -1 : 0);
   if(curTrendDir != g_activeTrendDir || g_activeTrendDir == 0)
   {
      g_waitingReentry = false;
      Print("Trend flipped. Re-entry setup cancelled.");
      return;
   }

   if(!CanOpenNewTrade()) return;

   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);

   // ---- (i) basket best entry breakout ----
   if(InpReentryOnBreakout && g_basketBestEntry > 0.0)
   {
      if(g_activeTrendDir > 0)
      {
         if(ask > g_basketBestEntry)
         {
            if(TryReentry(1, "(i) Ask " + DoubleToString(ask, _Digits) +
                             " > highest entry " + DoubleToString(g_basketBestEntry, _Digits)))
               return;
         }
      }
      else
      {
         if(bid < g_basketBestEntry)
         {
            if(TryReentry(2,   // SELL = mode 2
                          "(i) Bid " + DoubleToString(bid, _Digits) +
                          " < lowest entry " + DoubleToString(g_basketBestEntry, _Digits)))
               return;
         }
      }
   }

   // ---- (ii) ST touch + alert candle breakout ----
   if(InpReentryOnSTTouch && stValue > 0)
   {
      MqlRates rates[];
      ArraySetAsSeries(rates, true);
      int copied = CopyRates(_Symbol, TF, 1, 10, rates);   // closed candles only
      if(copied < 1) return;

      int tfSeconds = PeriodSeconds(TF);
      if(tfSeconds <= 0) tfSeconds = PeriodSeconds(_Period);

      for(int k = 0; k < copied; k++)
      {
         datetime barCloseTime = rates[k].time + tfSeconds;
         if(g_lastBasketCloseTime > 0 && barCloseTime <= g_lastBasketCloseTime)
            break;   // candles before basket close are ignored

         double stAt = STAtBar(rates[k].time);   // ST line value ON THAT candle (not today's value)
         if(stAt <= 0) continue;
         bool touched = (g_activeTrendDir > 0) ? (rates[k].low  <= stAt + g_STTouchBuffer)
                                               : (rates[k].high >= stAt - g_STTouchBuffer);
         if(touched)
         {
            if(g_stTouchTime != rates[k].time)
            {
               g_stTouched         = true;
               g_stTouchTime       = rates[k].time;
               g_stTouchCandleHigh = rates[k].high;
               g_stTouchCandleLow  = rates[k].low;
               Print("ST alert candle set: ", TimeToString(rates[k].time, TIME_MINUTES),
                     " | High ", DoubleToString(g_stTouchCandleHigh, _Digits),
                     " | Low ", DoubleToString(g_stTouchCandleLow, _Digits));
            }
            break;
         }
      }

      if(g_stTouched)
      {
         if(g_activeTrendDir > 0 && g_stTouchCandleHigh > 0.0 && ask > g_stTouchCandleHigh)
         {
            TryReentry(1, "(ii) Ask > alert candle high " + DoubleToString(g_stTouchCandleHigh, _Digits));
         }
         else if(g_activeTrendDir < 0 && g_stTouchCandleLow > 0.0 && bid < g_stTouchCandleLow)
         {
            TryReentry(2, "(ii) Bid < alert candle low " + DoubleToString(g_stTouchCandleLow, _Digits));
         }
      }
   }
}

//+------------------------------------------------------------------+
//| First entry SL trailing (optional, Grid Trail mode only)         |
//+------------------------------------------------------------------+
void UpdateFirstEntrySL(bool isNewCandle)
{
   if(currentMode == 0) return;

   ENUM_POSITION_TYPE posType = (currentMode == 1) ? POSITION_TYPE_BUY : POSITION_TYPE_SELL;
   if(CountPositions(posType, MagicNumber) != 1) return;

   ulong ticket = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t <= 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != MagicNumber) continue;
      if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) != posType) continue;
      ticket = t;
      break;
   }
   if(ticket == 0) return;
   if(!PositionSelectByTicket(ticket)) return;

   double currentSL = PositionGetDouble(POSITION_SL);
   if(currentSL > 0 && !isNewCandle) return;

   double size0 = iHigh(_Symbol, TF, 0) - iLow(_Symbol, TF, 0);
   double size1 = iHigh(_Symbol, TF, 1) - iLow(_Symbol, TF, 1);

   bool is0Big = (g_BigCandle > 0 && size0 >= g_BigCandle);
   bool is1Big = (g_BigCandle > 0 && size1 >= g_BigCandle);

   double targetSL = 0;

   if(is0Big)
   {
      double high0 = iHigh(_Symbol, TF, 0);
      double low0  = iLow(_Symbol, TF, 0);
      targetSL = low0 + (high0 - low0) * 0.5;
   }
   else if(is1Big)
   {
      double high1 = iHigh(_Symbol, TF, 1);
      double low1  = iLow(_Symbol, TF, 1);
      targetSL = low1 + (high1 - low1) * 0.5;
   }
   else
   {
      targetSL = (currentMode == 1) ? iLow(_Symbol, TF, 1) : iHigh(_Symbol, TF, 1);
   }

   targetSL = NormalizeDouble(targetSL, _Digits);

   double currentPrice = (currentMode == 1) ? SymbolInfoDouble(_Symbol, SYMBOL_BID) : SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   if(currentMode == 1 && targetSL >= currentPrice) return;
   if(currentMode == 2 && targetSL <= currentPrice) return;
   if(!SLDistanceOK(targetSL, currentMode == 1)) return;

   if(currentSL > 0)
   {
      if(currentMode == 1 && targetSL <= currentSL) return;
      if(currentMode == 2 && targetSL >= currentSL) return;
   }
   if(currentSL > 0 && MathAbs(currentSL - targetSL) < _Point) return;

   MqlTradeRequest req;
   MqlTradeResult  res;
   ZeroMemory(req);
   ZeroMemory(res);

   req.action   = TRADE_ACTION_SLTP;
   req.position = ticket;
   req.symbol   = _Symbol;
   req.sl       = targetSL;
   req.tp       = PositionGetDouble(POSITION_TP);

   if(OrderSend(req, res) && TradeOk(res))
      Print("First Entry SL -> ", DoubleToString(targetSL, _Digits));
   else
      Print("First Entry SL modify failed: ", res.comment, " | RetCode: ", res.retcode);
}

//+------------------------------------------------------------------+
//| Basket breakeven = volume-weighted average entry price.          |
//| SL at/above it (BUY) or at/below it (SELL) -> basket P/L >= 0.   |
//+------------------------------------------------------------------+
double GetBasketBreakeven(ENUM_POSITION_TYPE type, int magic)
{
   double sumPV = 0.0, sumV = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket <= 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != magic) continue;
      if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) != type) continue;

      double v = PositionGetDouble(POSITION_VOLUME);
      sumPV += PositionGetDouble(POSITION_PRICE_OPEN) * v;
      sumV  += v;
   }
   if(sumV <= 0.0) return 0.0;
   return sumPV / sumV;
}

// SL on the right side of price AND outside broker stops level
bool TrailSLValid(double sl, bool isBuy, double price)
{
   if(sl <= 0.0) return false;
   if(isBuy  && sl >= price) return false;
   if(!isBuy && sl <= price) return false;
   return SLDistanceOK(sl, isBuy);
}

//+------------------------------------------------------------------+
//| CANDLE TRAIL (alternative to Grid Trail)                         |
//|                                                                  |
//|  A) NORMAL target (needs confirmation):                          |
//|     prev candle (1) must CLOSE beyond the high (BUY) / low       |
//|     (SELL) of the candle before it (2).                          |
//|     SL = prev candle Low (BUY) / High (SELL);                    |
//|     if prev candle is BIG -> half of its High-Low range.         |
//|                                                                  |
//|  B) NO-LOSS LOCK (no confirmation needed):                       |
//|     if the CURRENT candle (0) is BIG, SL goes to a level where   |
//|     the whole basket cannot close in loss:                       |
//|       breakeven (+buffer), or InpLockCandlePct % of the current  |
//|       candle if that is better (higher BUY / lower SELL).        |
//|     Once engaged it stays on for this basket, and breakeven is   |
//|     recomputed every tick (new grid trades included).            |
//|                                                                  |
//|  If both A and B are valid, the TIGHTER SL wins.                 |
//|  Applied to ALL open trades of the basket, SL only moves forward.|
//+------------------------------------------------------------------+
void TrailCandleSL(bool lockOnly = false)
{
   if(currentMode == 0) return;

   bool isBuy = (currentMode == 1);
   ENUM_POSITION_TYPE posType = isBuy ? POSITION_TYPE_BUY : POSITION_TYPE_SELL;
   if(CountPositions(posType, MagicNumber) == 0) return;

   double h0 = iHigh (_Symbol, TF, 0);
   double l0 = iLow  (_Symbol, TF, 0);
   double h1 = iHigh (_Symbol, TF, 1);
   double l1 = iLow  (_Symbol, TF, 1);
   double c1 = iClose(_Symbol, TF, 1);
   double h2 = iHigh (_Symbol, TF, 2);
   double l2 = iLow  (_Symbol, TF, 2);
   if(!lockOnly && (h1 <= 0 || l1 <= 0 || c1 <= 0 || h2 <= 0 || l2 <= 0)) return;

   double price = isBuy ? SymbolInfoDouble(_Symbol, SYMBOL_BID)
                        : SymbolInfoDouble(_Symbol, SYMBOL_ASK);

   // ---------- A) normal candle target ----------
   bool   haveNormal   = false;
   double normalTarget = 0.0;
   bool   big1         = false;

   bool confirmed = !lockOnly && (isBuy ? (c1 > h2) : (c1 < l2));
   if(confirmed)
   {
      double size1 = h1 - l1;
      big1 = (g_BigCandle > 0 && size1 >= g_BigCandle);

      double t;
      if(big1) t = l1 + size1 * 0.5;       // half of the big candle (High-Low range)
      else     t = isBuy ? l1 : h1;        // prev candle Low / High

      t = NormalizeDouble(t, _Digits);
      if(TrailSLValid(t, isBuy, price))
      {
         haveNormal   = true;
         normalTarget = t;
      }
   }

   // ---------- B) no-loss lock (current candle big) ----------
   bool   haveLock   = false;
   double lockTarget = 0.0;
   bool   lockIsHalf = false;

   if(InpCandleLockOnBig && g_BigCandle > 0 && h0 > 0 && l0 > 0)
   {
      double size0 = h0 - l0;
      if(size0 >= g_BigCandle)
      {
         if(!g_candleLockActive)
            Print("CANDLE LOCK engaged | current candle size ", DoubleToString(size0, 1), " >= BigCandle ", DoubleToString(g_BigCandle, 1));
         g_candleLockActive = true;
      }

      if(g_candleLockActive)
      {
         double be = GetBasketBreakeven(posType, MagicNumber);
         if(be > 0.0)
         {
            double a = NormalizeDouble(isBuy ? be + InpLockBufferPoints : be - InpLockBufferPoints, _Digits);

            // half of CURRENT candle is only used while the current candle is still big
            double b = 0.0;
            if((h0 - l0) >= g_BigCandle)
            {
               double frac = MathMax(1.0, MathMin(99.0, InpLockCandlePct)) / 100.0;
               double rng  = h0 - l0;
               b = NormalizeDouble(isBuy ? l0 + rng * frac     // BUY : frac of the range measured from the Low
                                         : h0 - rng * frac,    // SELL: frac of the range measured from the High
                                   _Digits);
            }

            bool bBetter = (b > 0.0) && (isBuy ? (b >= a) : (b <= a));

            if(bBetter && TrailSLValid(b, isBuy, price))
            {
               haveLock   = true;
               lockTarget = b;
               lockIsHalf = true;
            }
            else if(TrailSLValid(a, isBuy, price))
            {
               haveLock   = true;
               lockTarget = a;
            }
            else if(b > 0.0 && TrailSLValid(b, isBuy, price))
            {
               haveLock   = true;
               lockTarget = b;
               lockIsHalf = true;
            }
         }
      }
   }

   if(!haveNormal && !haveLock) return;

   // ---------- pick the tighter SL ----------
   double target;
   string why;
   if(haveNormal && haveLock)
   {
      bool lockWins = isBuy ? (lockTarget >= normalTarget) : (lockTarget <= normalTarget);
      target = lockWins ? lockTarget : normalTarget;
      why    = lockWins ? (lockIsHalf ? "NO-LOSS LOCK (" + DoubleToString(InpLockCandlePct, 0) + "% of current candle)" : "NO-LOSS LOCK (basket breakeven)")
                        : (big1 ? "BIG prev candle half" : "Prev candle");
   }
   else if(haveLock)
   {
      target = lockTarget;
      why    = lockIsHalf ? "NO-LOSS LOCK (" + DoubleToString(InpLockCandlePct, 0) + "% of current candle)" : "NO-LOSS LOCK (basket breakeven)";
   }
   else
   {
      target = normalTarget;
      why    = big1 ? "BIG prev candle half" : "Prev candle";
   }

   int modified = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket <= 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != MagicNumber) continue;
      if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) != posType) continue;

      double currentSL = PositionGetDouble(POSITION_SL);
      double currentTP = PositionGetDouble(POSITION_TP);

      // only move SL forward (tighter), never backward
      if(currentSL > 0)
      {
         if(isBuy  && target <= currentSL) continue;
         if(!isBuy && target >= currentSL) continue;
      }

      MqlTradeRequest req;
      MqlTradeResult  res;
      ZeroMemory(req);
      ZeroMemory(res);

      req.action   = TRADE_ACTION_SLTP;
      req.position = ticket;
      req.symbol   = _Symbol;
      req.sl       = target;
      req.tp       = currentTP;

      if(OrderSend(req, res) && TradeOk(res))
         modified++;
      else
         Print("Candle Trail modify failed ticket ", ticket, " | ", res.comment, " | RetCode: ", res.retcode);
   }

   if(modified > 0)
      Print("CANDLE TRAIL | ", why,
            " | SL -> ", DoubleToString(target, _Digits), " | Modified: ", modified);
}

//+------------------------------------------------------------------+
//| Trail Grid SL                                                    |
//+------------------------------------------------------------------+
void TrailGridSL()
{
   if(GridTrailBehind <= 0) return;
   if(currentMode == 0) return;

   ENUM_POSITION_TYPE posType = (currentMode == 1) ? POSITION_TYPE_BUY : POSITION_TYPE_SELL;
   int openCount = CountPositions(posType, MagicNumber);
   if(openCount < MathMax(2, GridTrailMinTrades)) return;

   double   entryPrices[];
   ulong    tickets[];
   datetime openTimes[];
   ArrayResize(entryPrices, 0);
   ArrayResize(tickets, 0);
   ArrayResize(openTimes, 0);

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket <= 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != MagicNumber) continue;
      if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) != posType) continue;

      int sz = ArraySize(entryPrices);
      ArrayResize(entryPrices, sz + 1);
      ArrayResize(tickets, sz + 1);
      ArrayResize(openTimes, sz + 1);
      entryPrices[sz] = PositionGetDouble(POSITION_PRICE_OPEN);
      tickets[sz]     = ticket;
      openTimes[sz]   = (datetime)PositionGetInteger(POSITION_TIME);
   }

   int total = ArraySize(entryPrices);
   if(total < MathMax(2, GridTrailMinTrades)) return;

   // sort by open time (ascending), tie-break by ticket
   for(int i = 0; i < total - 1; i++)
   {
      for(int j = i + 1; j < total; j++)
      {
         if(openTimes[j] < openTimes[i] || (openTimes[j] == openTimes[i] && tickets[j] < tickets[i]))
         {
            datetime tmpTime = openTimes[i];  openTimes[i]  = openTimes[j];  openTimes[j]  = tmpTime;
            double   tmpPrc  = entryPrices[i]; entryPrices[i] = entryPrices[j]; entryPrices[j] = tmpPrc;
            ulong    tmpTkt  = tickets[i];    tickets[i]    = tickets[j];    tickets[j]    = tmpTkt;
         }
      }
   }

   // SL = entry price of the trade GridTrailBehind positions back from the newest one.
   // Example: Behind=2, 3 trades -> first entry | 4 trades -> entry #2 | 8 trades -> entry #6 ...
   int slIndex = total - 1 - GridTrailBehind;
   if(slIndex < 0) slIndex = 0;

   double currentPrice = (currentMode == 1) ? SymbolInfoDouble(_Symbol, SYMBOL_BID) : SymbolInfoDouble(_Symbol, SYMBOL_ASK);

   // If that level is on the wrong side of price (price pulled back through it),
   // fall back to the nearest older entry that is still a valid SL.
   double newSL = 0;
   bool   found = false;
   for(int idx = slIndex; idx >= 0; idx--)
   {
      double cand = NormalizeDouble(entryPrices[idx], _Digits);
      bool sideOk = (currentMode == 1) ? (cand < currentPrice) : (cand > currentPrice);
      if(sideOk && SLDistanceOK(cand, currentMode == 1))
      {
         newSL   = cand;
         slIndex = idx;
         found   = true;
         break;
      }
   }
   if(!found) return;

   int modified = 0;
   for(int i = 0; i < total; i++)
   {
      if(!PositionSelectByTicket(tickets[i])) continue;

      double currentSL = PositionGetDouble(POSITION_SL);
      double currentTP = PositionGetDouble(POSITION_TP);

      if(currentMode == 1 && currentSL > 0 && newSL <= currentSL) continue;
      if(currentMode == 2 && currentSL > 0 && newSL >= currentSL) continue;

      MqlTradeRequest req;
      MqlTradeResult  res;
      ZeroMemory(req);
      ZeroMemory(res);

      req.action   = TRADE_ACTION_SLTP;
      req.position = tickets[i];
      req.symbol   = _Symbol;
      req.sl       = newSL;
      req.tp       = currentTP;

      if(OrderSend(req, res) && TradeOk(res))
         modified++;
      else
         Print("Trail SL modify failed ticket ", tickets[i], " | ", res.comment, " | RetCode: ", res.retcode);
   }

   if(modified > 0)
      Print("GRID TRAIL SL | Trades: ", total, " | SL -> Entry #", (slIndex + 1),
            " @ ", DoubleToString(newSL, _Digits), " | Modified: ", modified);
}

//+------------------------------------------------------------------+
double GetBasketProfit(ENUM_POSITION_TYPE type, int magic)
{
   double totalProfit = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket <= 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != magic) continue;
      if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == type)
         totalProfit += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
   }
   return totalProfit;
}

double GetTotalLots(ENUM_POSITION_TYPE type, int magic)
{
   double totalLots = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket <= 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != magic) continue;
      if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == type)
         totalLots += PositionGetDouble(POSITION_VOLUME);
   }
   return totalLots;
}

//+------------------------------------------------------------------+
//| Dashboard                                                        |
//+------------------------------------------------------------------+
void UpdateDashboard()
{
   if(!InpShowDashboard)
   {
      static bool cleared = false;
      if(!cleared) { Comment(""); cleared = true; }
      return;
   }

   double totalProfit = GetBasketProfit(POSITION_TYPE_BUY, MagicNumber) + GetBasketProfit(POSITION_TYPE_SELL, MagicNumber);


   if(totalProfit < maxDrawdown)      maxDrawdown = totalProfit;
   if(totalProfit > maxBasketProfit)  maxBasketProfit = totalProfit;

   string stDirStr = "UNKNOWN";
   if(stDirection == -1)     stDirStr = "UPTREND (BUY)";
   else if(stDirection == 1) stDirStr = "DOWNTREND (SELL)";

   string modeStr = "IDLE";
   if(currentMode == 1) modeStr = "BUY";
   else if(currentMode == 2) modeStr = "SELL";
   if(waitingForBuffer)
      modeStr = (bufferDirection == 1 ? "BUY" : "SELL") + " (WAIT BUFFER " + DoubleToString(g_EntryBuffer, 1) + ")";
   if(waitingForRecovery)
      modeStr = (stDirection == -1 ? "BUY" : "SELL") + " (WAIT RECOVERY)";
   if(g_waitingReentry)
      modeStr = (g_activeTrendDir > 0 ? "BUY" : "SELL") + " (WAIT RE-ENTRY #" + IntegerToString(g_reentryCount + 1) + ")";
   if(g_manualPause)
      modeStr = "PAUSED (Manual - press RESUME TRADING)";
   if(g_dayHalt)
      modeStr = g_dayHaltLoss ? "PAUSED (Daily LOSS limit hit - restarts next day)"
                              : "PAUSED (Daily target hit - restarts next day)";
   if(g_monthHalt)
      modeStr = g_monthHaltLoss ? "PAUSED (Monthly LOSS limit hit - restarts next month)"
                                : "PAUSED (Monthly target hit - restarts next month)";
   if(g_halted)
      modeStr = "HALTED (Max Basket Loss)";

   string reentryStr = "Idle";
   if(g_waitingReentry)
   {
      reentryStr = "Waiting #" + IntegerToString(g_reentryCount + 1);
      if(g_stTouched) reentryStr += " [Alert Candle Set]";
   }

   string bestStr = (g_basketBestEntry > 0) ? DoubleToString(g_basketBestEntry, _Digits) : "-";
   string bestLbl = (g_activeTrendDir < 0) ? "Lowest Entry " : "Highest Entry";


   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double spreadPts = (point > 0) ? (SymbolInfoDouble(_Symbol, SYMBOL_ASK) - SymbolInfoDouble(_Symbol, SYMBOL_BID)) / point : 0;

   string dash = "";
   dash += "SuperTrend : " + stDirStr + "\n";
   dash += "ST Value   : " + DoubleToString(stValue, _Digits) + "\n";
   dash += "ATR/Factor : " + IntegerToString(ATR_Period) + " / " + DoubleToString(ST_Factor, 1) + "\n";
   dash += "Mode       : " + modeStr + "\n";
   dash += "Trail Mode : " + (InpUseCandleTrail ? "CANDLE (prev candle)" : "GRID (N trades back)") + "\n";
   if(DailyProfitTargetPct > 0 || DailyLossLimitPct > 0)
      dash += "Day P/L    : " + DoubleToString(g_dayPLPct, 2) + "% (+" + DoubleToString(DailyProfitTargetPct, 2) +
              "% / -" + DoubleToString(DailyLossLimitPct, 2) + "%)" +
              (g_dayHalt ? (g_dayHaltLoss ? " | LOSS LIMIT - PAUSED" : " | TARGET HIT - PAUSED") : "") + "\n";
   if(MonthlyProfitTargetPct > 0 || MonthlyLossLimitPct > 0)
      dash += "Month P/L  : " + DoubleToString(g_monthPLPct, 2) + "% (+" + DoubleToString(MonthlyProfitTargetPct, 2) +
              "% / -" + DoubleToString(MonthlyLossLimitPct, 2) + "%)" +
              (g_monthHalt ? (g_monthHaltLoss ? " | LOSS LIMIT - PAUSED" : " | TARGET HIT - PAUSED") : "") + "\n";
   dash += "------------------------------\n";
   dash += "Cycle Mart : Level " + IntegerToString(g_martingaleLevel) + " | Lot: " + DoubleToString(GetCurrentCycleLot(), 2) + "\n";
   dash += "Re-Entry   : " + reentryStr + "\n";
   dash += bestLbl + ": " + bestStr + "\n";
   dash += "Entry Buf  : " + DoubleToString(g_EntryBuffer, 1) + " | Fast Flip: " + DoubleToString(g_FastFlip, 1) + "\n";
   dash += "BigCandle  : >= " + DoubleToString(g_BigCandle, 1) + " | Pullback: " + DoubleToString(g_Pullback, 1) + "\n";
   dash += "------------------------------\n";
   dash += "Total P/L  : " + DoubleToString(totalProfit, 2) + "\n";
   dash += "Max DD     : " + DoubleToString(maxDrawdown, 2) + " | High Profit: " + DoubleToString(maxBasketProfit, 2) + "\n";
   dash += "------------------------------\n";
   dash += "Session OK : " + (IsWithinTradingSession() ? "YES" : "NO") + "\n";
   dash += "Spread OK  : " + (IsSpreadAcceptable() ? "YES" : "NO") + " | Now: " + DoubleToString(spreadPts, 1) + " pts\n";
   dash += "Min Lot    : " + DoubleToString(SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN), 2) + "\n";
   dash += "Last Exit  : " + lastExitReason + "\n";

   Comment(dash);
}
//+------------------------------------------------------------------+