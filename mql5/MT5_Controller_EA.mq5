//+------------------------------------------------------------------+
//|                                        MT5_Controller_EA.mq5     |
//|  Controller EA for "MT5 Algo Manager & Price Alert Dashboard"    |
//|                                                                  |
//|  - Sends heartbeat + account info to the Python backend          |
//|  - Streams live bid/ask ticks for the symbols the backend wants  |
//|  - Receives ALGO_ON / ALGO_OFF commands and acknowledges them    |
//|  - Reports the ACTUAL algo state back (for verification)         |
//|                                                                  |
//|  SETUP: Tools > Options > Expert Advisors >                      |
//|         [x] Allow WebRequest for listed URL  -> add ServerUrl    |
//+------------------------------------------------------------------+
#property copyright "MT5 Algo Manager"
#property version   "1.10"
#property strict

#include <Trade\Trade.mqh>
CTrade g_trade;

input string ServerUrl         = "http://127.0.0.1:8000"; // Backend base URL (no trailing slash)
input string ApiKey            = "";                      // Must equal API_KEY in backend .env
input string TerminalToken     = "";                      // Token shown when terminal was registered
input int    HeartbeatSec      = 5;                       // Heartbeat interval (keep < TERMINAL_TIMEOUT_SECONDS)
input int    TickSendSec       = 1;                       // How often ticks are pushed
input int    RequestTimeoutMs  = 4000;                    // WebRequest timeout
input string SymbolSuffix      = "";                      // Broker suffix, e.g. ".m" or "z" (XAUUSD -> XAUUSD.m)
input string AlgoGlobalVar     = "MT5ALGO_ENABLED";       // Global Variable your trading EAs must check
input bool   InitialAlgoState  = true;                    // Used only the first time (variable not yet created)

string   g_watch[];                 // symbols (without suffix) requested by backend
datetime g_lastHeartbeat = 0;
datetime g_lastTickSend  = 0;
int      g_failCount     = 0;
bool     g_wasOnline     = false;

//+------------------------------------------------------------------+
//| Algo state is stored in a terminal Global Variable. Trading EAs  |
//| / scripts must read it:  if(GlobalVariableGet("MT5ALGO_ENABLED") |
//| < 0.5) return;   (see README "Integrating your trading EA")      |
//+------------------------------------------------------------------+
bool AlgoEnabled()
  {
   if(!GlobalVariableCheck(AlgoGlobalVar))
      return InitialAlgoState;
   return GlobalVariableGet(AlgoGlobalVar) > 0.5;
  }

void SetAlgo(bool enabled)
  {
   GlobalVariableSet(AlgoGlobalVar, enabled ? 1.0 : 0.0);
  }

//+------------------------------------------------------------------+
int OnInit()
  {
   if(StringLen(ApiKey) == 0 || StringLen(TerminalToken) == 0)
     {
      Alert("Controller EA: ApiKey and TerminalToken inputs are required.");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(!GlobalVariableCheck(AlgoGlobalVar))
      SetAlgo(InitialAlgoState);

   EventSetTimer(1);
   PrintFormat("Controller EA started. Backend=%s algo=%s", ServerUrl, AlgoEnabled() ? "ON" : "OFF");
   SendHeartbeat();
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
  }

//--- main loop (1 second timer: works even when market is closed / no ticks)
void OnTimer()
  {
   datetime now = TimeLocal();
   if(now - g_lastHeartbeat >= HeartbeatSec)
      SendHeartbeat();
   if(now - g_lastTickSend >= TickSendSec && ArraySize(g_watch) > 0)
      SendTicks();
  }

//+------------------------------------------------------------------+
//| JSON helpers (MQL5 has no JSON parser; backend output is compact)|
//+------------------------------------------------------------------+
string JsonEscape(string s)
  {
   StringReplace(s, "\\", "\\\\");
   StringReplace(s, "\"", "\\\"");
   return s;
  }

string JsonGetString(string obj, string key)
  {
   int p = StringFind(obj, "\"" + key + "\"");
   if(p < 0) return "";
   int c  = StringFind(obj, ":", p);
   int q1 = StringFind(obj, "\"", c);
   if(c < 0 || q1 < 0) return "";
   int q2 = StringFind(obj, "\"", q1 + 1);
   if(q2 < 0) return "";
   return StringSubstr(obj, q1 + 1, q2 - q1 - 1);
  }

long JsonGetInt(string obj, string key)
  {
   int p = StringFind(obj, "\"" + key + "\"");
   if(p < 0) return 0;
   int c = StringFind(obj, ":", p);
   if(c < 0) return 0;
   int e = c + 1, n = StringLen(obj);
   while(e < n)
     {
      ushort ch = StringGetCharacter(obj, e);
      if(ch == ',' || ch == '}') break;
      e++;
     }
   string s = StringSubstr(obj, c + 1, e - c - 1);
   StringTrimLeft(s);
   StringTrimRight(s);
   return StringToInteger(s);
  }

double JsonGetDouble(string obj, string key)
  {
   int p = StringFind(obj, "\"" + key + "\"");
   if(p < 0) return 0.0;
   int c = StringFind(obj, ":", p);
   if(c < 0) return 0.0;
   int e = c + 1, n = StringLen(obj);
   while(e < n)
     {
      ushort ch = StringGetCharacter(obj, e);
      if(ch == ',' || ch == '}') break;
      e++;
     }
   string s = StringSubstr(obj, c + 1, e - c - 1);
   StringTrimLeft(s);
   StringTrimRight(s);
   return StringToDouble(s);
  }

int JsonGetStringArray(string json, string key, string &out[])
  {
   ArrayResize(out, 0);
   int p = StringFind(json, "\"" + key + "\"");
   if(p < 0) return 0;
   int a = StringFind(json, "[", p);
   if(a < 0) return 0;
   int b = StringFind(json, "]", a);
   if(b < 0) return 0;
   string inner = StringSubstr(json, a + 1, b - a - 1);
   string parts[];
   int n = StringSplit(inner, ',', parts);
   int cnt = 0;
   for(int i = 0; i < n; i++)
     {
      string s = parts[i];
      StringReplace(s, "\"", "");
      StringTrimLeft(s);
      StringTrimRight(s);
      if(StringLen(s) > 0)
        {
         ArrayResize(out, cnt + 1);
         out[cnt++] = s;
        }
     }
   return cnt;
  }

//+------------------------------------------------------------------+
//| HTTP                                                             |
//+------------------------------------------------------------------+
bool HttpPost(string path, string body, string &response)
  {
   char   data[], result[];
   string reqHeaders = "Content-Type: application/json\r\n"
                       "X-API-Key: " + ApiKey + "\r\n"
                       "X-Terminal-Token: " + TerminalToken + "\r\n";
   string respHeaders;
   int len = StringToCharArray(body, data, 0, WHOLE_ARRAY, CP_UTF8) - 1; // drop trailing 0
   if(len < 0) len = 0;
   ArrayResize(data, len);

   ResetLastError();
   int code = WebRequest("POST", ServerUrl + path, reqHeaders, RequestTimeoutMs, data, result, respHeaders);
   if(code == -1)
     {
      int err = GetLastError();
      if(err == 4014)
         Print("WebRequest blocked: add ", ServerUrl, " in Tools > Options > Expert Advisors > Allow WebRequest");
      else
         PrintFormat("WebRequest error %d (backend unreachable?)", err);
      return false;
     }
   response = CharArrayToString(result, 0, WHOLE_ARRAY, CP_UTF8);
   if(code != 200)
     {
      PrintFormat("Backend returned HTTP %d for %s: %s", code, path, response);
      return false;
     }
   return true;
  }

void MarkOnline(bool ok)
  {
   if(ok)
     {
      if(!g_wasOnline) Print("Connected to backend.");
      g_wasOnline = true;
      g_failCount = 0;
     }
   else
     {
      g_failCount++;
      if(g_wasOnline) Print("Lost connection to backend. Will keep retrying every heartbeat.");
      g_wasOnline = false;
     }
  }

double GvOrZero(string name)
  {
   return GlobalVariableCheck(name) ? GlobalVariableGet(name) : 0.0;
  }

//+------------------------------------------------------------------+
//| Calculate open positions count, no-SL count, SL risk, and trend  |
//+------------------------------------------------------------------+
void CalcOpenRisk(int &openCount, int &noSlCount, double &slRisk, string &trend)
  {
   openCount = PositionsTotal();
   noSlCount = 0;
   slRisk    = 0.0;
   int buys = 0, sells = 0;
   for(int i = 0; i < openCount; i++)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket)) continue;
      ENUM_POSITION_TYPE ptype = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      if(ptype == POSITION_TYPE_BUY) buys++; else sells++;
      double sl = PositionGetDouble(POSITION_SL);
      if(sl <= 0.0)
        {
         noSlCount++;
         continue;
        }
      ENUM_ORDER_TYPE    otype = (ptype == POSITION_TYPE_BUY) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
      string sym       = PositionGetString(POSITION_SYMBOL);
      double vol       = PositionGetDouble(POSITION_VOLUME);
      double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      double profitAtSl = 0.0;
      if(OrderCalcProfit(otype, sym, vol, openPrice, sl, profitAtSl))
         slRisk += profitAtSl + PositionGetDouble(POSITION_SWAP);
     }
   // Trend = SuperTrend direction published by the Supertrend EA (always known, even with no trades).
   // Falls back to the open trades' side only if the Supertrend EA is not publishing.
   double tv = GlobalVariableCheck("CGEA_TREND") ? GlobalVariableGet("CGEA_TREND") : 0.0;
   if(tv > 0.5)       trend = "BUY";
   else if(tv < -0.5) trend = "SELL";
   else if(buys > 0 && sells == 0) trend = "BUY";
   else if(sells > 0 && buys == 0) trend = "SELL";
   else if(buys > 0 && sells > 0)  trend = "MIXED";
   else                            trend = "";
  }

//+------------------------------------------------------------------+
//| Heartbeat: account info + actual algo state; response carries    |
//| watch_symbols and (Phase 4) commands                             |
//+------------------------------------------------------------------+
void SendHeartbeat()
  {
   g_lastHeartbeat = TimeLocal(); // set first: failed attempts are retried on the next interval

   int openCount = 0, noSlCount = 0;
   double slRisk = 0.0;
   string trend = "";
   CalcOpenRisk(openCount, noSlCount, slRisk, trend);

   string ex = StringFormat(
      ",\"tb_px\":%.5f,\"tb_pnl\":%.2f,\"tb_n\":%d,\"ts_px\":%.5f,\"ts_pnl\":%.2f,\"ts_n\":%d,\"ff_px\":%.5f,\"ff_pnl\":%.2f}",
      GvOrZero("CGEA_TB_PX"), GvOrZero("CGEA_TB_PNL"), (int)GvOrZero("CGEA_TB_N"),
      GvOrZero("CGEA_TS_PX"), GvOrZero("CGEA_TS_PNL"), (int)GvOrZero("CGEA_TS_N"),
      GvOrZero("CGEA_FF_PX"), GvOrZero("CGEA_FF_PNL"));

   string body = StringFormat(
      "{\"account_login\":\"%I64d\",\"account_name\":\"%s\",\"broker\":\"%s\",\"server\":\"%s\","
      "\"currency\":\"%s\",\"balance\":%.2f,\"equity\":%.2f,\"floating_pnl\":%.2f,"
      "\"sl_risk\":%.2f,\"open_positions\":%d,\"no_sl_positions\":%d,\"trend\":\"%s\",\"algo_enabled\":%s",
      AccountInfoInteger(ACCOUNT_LOGIN),
      JsonEscape(AccountInfoString(ACCOUNT_NAME)),
      JsonEscape(AccountInfoString(ACCOUNT_COMPANY)),
      JsonEscape(AccountInfoString(ACCOUNT_SERVER)),
      JsonEscape(AccountInfoString(ACCOUNT_CURRENCY)),
      AccountInfoDouble(ACCOUNT_BALANCE),
      AccountInfoDouble(ACCOUNT_EQUITY),
      AccountInfoDouble(ACCOUNT_PROFIT),
      slRisk,
      openCount,
      noSlCount,
      trend,
      AlgoEnabled() ? "true" : "false");
   body += ex;   // expected-profit fields + closing brace

   string resp;
   bool ok = HttpPost("/api/mt5/heartbeat", body, resp);
   MarkOnline(ok);
   if(!ok) return;

   JsonGetStringArray(resp, "watch_symbols", g_watch);
   ProcessCommands(resp);
  }

//+------------------------------------------------------------------+
//| Ticks                                                            |
//+------------------------------------------------------------------+
void SendTicks()
  {
   g_lastTickSend = TimeLocal();
   string items = "";
   int count = 0;
   for(int i = 0; i < ArraySize(g_watch); i++)
     {
      string sym = g_watch[i] + SymbolSuffix;
      if(!SymbolSelect(sym, true)) continue;      // symbol not offered by this broker
      MqlTick t;
      if(!SymbolInfoTick(sym, t) || t.bid <= 0 || t.ask <= 0) continue;
      int digits = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
      if(count > 0) items += ",";
      items += StringFormat("{\"symbol\":\"%s\",\"bid\":%s,\"ask\":%s,\"time\":%I64d}",
                            g_watch[i], DoubleToString(t.bid, digits), DoubleToString(t.ask, digits), (long)t.time);
      count++;
     }
   if(count == 0) return;
   string resp;
   MarkOnline(HttpPost("/api/mt5/ticks", "{\"ticks\":[" + items + "]}", resp));
  }

//+------------------------------------------------------------------+
//| Trade actions: CLOSE_ALL and SET_ALL_SL                          |
//+------------------------------------------------------------------+
bool CloseAllTrades(string &msg)
  {
   int total = PositionsTotal();
   if(total == 0) { msg = "No open positions"; return true; }

   // collect tickets first, then fire all close requests at once (async) = bulk close
   ulong tickets[];
   ArrayResize(tickets, 0);
   for(int i = total - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      int n = ArraySize(tickets);
      ArrayResize(tickets, n + 1);
      tickets[n] = ticket;
     }
   uint t0 = GetTickCount();
   g_trade.SetAsyncMode(true);
   for(int i = 0; i < ArraySize(tickets); i++)
      g_trade.PositionClose(tickets[i]);
   g_trade.SetAsyncMode(false);

   // wait (max 3s) for all of them to disappear
   while(GetTickCount() - t0 < 3000 && PositionsTotal() > 0)
      Sleep(20);

   // retry leftovers one by one
   int failed = 0;
   for(int i = 0; i < ArraySize(tickets); i++)
     {
      if(!PositionSelectByTicket(tickets[i])) continue;
      if(!g_trade.PositionClose(tickets[i])) failed++;
     }
   int closed = ArraySize(tickets) - failed;
   msg = StringFormat("Closed %d, failed %d (%d ms)", closed, failed, (int)(GetTickCount() - t0));
   return (failed == 0);
  }

bool SetAllStopLoss(double slPrice, string &msg)
  {
   int total = PositionsTotal();
   if(total == 0) { msg = "No open positions"; return true; }
   int updated = 0, failed = 0;
   for(int i = total - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket)) continue;
      string sym = PositionGetString(POSITION_SYMBOL);
      int digits = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
      double tp  = PositionGetDouble(POSITION_TP);
      double normSl = (slPrice > 0.0) ? NormalizeDouble(slPrice, digits) : 0.0;
      if(g_trade.PositionModify(ticket, normSl, tp)) updated++;
      else failed++;
     }
   msg = StringFormat("SL updated on %d, failed %d", updated, failed);
   return (failed == 0);
  }

//+------------------------------------------------------------------+
//| Commands: {"commands":[{"id":7,"type":"ALGO_OFF"}, ...]}         |
//| Executes, then acknowledges with the verified ACTUAL state.      |
//+------------------------------------------------------------------+
void ProcessCommands(string resp)
  {
   int p = StringFind(resp, "\"commands\"");
   if(p < 0) return;
   int a = StringFind(resp, "[", p);
   if(a < 0) return;
   int pos = a;
   bool refreshHeartbeat = false;
   while(true)
     {
      int o = StringFind(resp, "{", pos);
      if(o < 0) break;
      int c = StringFind(resp, "}", o);
      if(c < 0) break;
      string obj = StringSubstr(resp, o, c - o + 1);
      pos = c + 1;

      long   id   = JsonGetInt(obj, "id");
      string type = JsonGetString(obj, "type");
      if(id <= 0) continue;

      bool success = true;
      string message = "";
      if(type == "ALGO_ON")        SetAlgo(true);
      else if(type == "ALGO_OFF")  SetAlgo(false);
      else if(type == "CLOSE_ALL") { success = CloseAllTrades(message); refreshHeartbeat = true; }
      else if(type == "SET_ALL_SL")
        {
         double slVal = JsonGetDouble(obj, "sl");
         success = SetAllStopLoss(slVal, message);
         refreshHeartbeat = true;
        }
      else if(type == "SET_CYCLE_TARGET")
        {
         // handed to the Supertrend EA through terminal global variables (it moves the BUY/SELL lines)
         double px = JsonGetDouble(obj, "price");
         string side = JsonGetString(obj, "side");
         StringToLower(side);
         if(side == "" || side == "both" || side == "buy")  GlobalVariableSet("CGEA_CT_BUY",  px);
         if(side == "" || side == "both" || side == "sell") GlobalVariableSet("CGEA_CT_SELL", px);
         string sd = (side == "buy" ? "BUY" : (side == "sell" ? "SELL" : "BUY+SELL"));
         message = (px > 0.0) ? StringFormat("%s cycle target set to %.5f", sd, px) : StringFormat("%s cycle target cleared", sd);
        }
      else { success = false; message = "unknown command " + type; }

      bool actual = AlgoEnabled(); // verify the real state after executing
      string body = StringFormat("{\"command_id\":%I64d,\"success\":%s,\"algo_enabled\":%s,\"message\":\"%s\"}",
                                 id, success ? "true" : "false", actual ? "true" : "false", JsonEscape(message));
      string ackResp;
      HttpPost("/api/mt5/commands/ack", body, ackResp);
      PrintFormat("Command %I64d %s executed -> ok=%s (%s)", id, type, success ? "true" : "false", message);
     }
   if(refreshHeartbeat)
      SendHeartbeat();
  }
//+------------------------------------------------------------------+
