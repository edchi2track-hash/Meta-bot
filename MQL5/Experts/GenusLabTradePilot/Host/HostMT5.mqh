// HostMT5: the only code that touches the MT5 API. Implements the Host_* contract used by the engine.
#ifndef TP_HOSTMT5_MQH
#define TP_HOSTMT5_MQH
#include "../Core/Types.mqh"
#include "../Core/MarketDataClock.mqh"
#include "../Core/NewsProvider.mqh"
#include "../Core/StateStore.mqh"
#include "../Core/AuditReporter.mqh"

string g_hostSym[TP_MAX_SYMBOLS];
int    g_hostSymCount = 0;
long   g_hostMagic = 0;
string g_hostFolder = "TradePilot";
string g_hostTag = "";
int    g_ownerHandle = INVALID_HANDLE;
bool   g_auditHeaderDone[3];
TP_Persist g_hostProbe;

void HostMT5_Init(long magic, string runTag)
{
   g_hostMagic = magic;
   g_hostTag = runTag;
   for(int i = 0; i < 3; i++) g_auditHeaderDone[i] = false;
   if(MQLInfoInteger(MQL_TESTER))
   {
      // Each test is a separate history: no state or audit rows may leak in from an earlier run.
      FileDelete(g_hostFolder + "\\" + g_hostTag + "_decisions.csv", FILE_COMMON);
      FileDelete(g_hostFolder + "\\" + g_hostTag + "_trades.csv", FILE_COMMON);
      FileDelete(g_hostFolder + "\\" + g_hostTag + "_events.csv", FILE_COMMON);
   }
}

int HostMT5_SymIndex(string name)
{
   for(int i = 0; i < g_hostSymCount; i++)
      if(g_hostSym[i] == name) return i;
   return -1;
}

string HostMT5_AccountKey()
{
   return AccountInfoString(ACCOUNT_SERVER) + "_" + IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN));
}

string HostMT5_SafeFileName(string s)
{
   string r = s;
   StringReplace(r, " ", "_");
   StringReplace(r, ":", "_");
   StringReplace(r, "/", "_");
   StringReplace(r, "\\", "_");
   return r;
}

// ---------- clock and account ----------
i64    Host_ServerNow() { return (i64)TimeTradeServer(); }
bool   Host_Connected()
{
   if(MQLInfoInteger(MQL_TESTER)) return true;
   return (bool)TerminalInfoInteger(TERMINAL_CONNECTED);
}
string Host_AccountId() { return HostMT5_AccountKey(); }
double Host_Equity() { return AccountInfoDouble(ACCOUNT_EQUITY); }
double Host_Balance() { return AccountInfoDouble(ACCOUNT_BALANCE); }

// ---------- market data ----------
bool Host_GetSpec(int sym, TP_SymbolSpec &s)
{
   string n = g_hostSym[sym];
   s.ok = false;
   if(!SymbolSelect(n, true)) return false;
   s.tick = SymbolInfoDouble(n, SYMBOL_TRADE_TICK_SIZE);
   s.point = SymbolInfoDouble(n, SYMBOL_POINT);
   s.volMin = SymbolInfoDouble(n, SYMBOL_VOLUME_MIN);
   s.volMax = SymbolInfoDouble(n, SYMBOL_VOLUME_MAX);
   s.volStep = SymbolInfoDouble(n, SYMBOL_VOLUME_STEP);
   s.stopsLevelPts = (int)SymbolInfoInteger(n, SYMBOL_TRADE_STOPS_LEVEL);
   s.freezeLevelPts = (int)SymbolInfoInteger(n, SYMBOL_TRADE_FREEZE_LEVEL);
   long orderMode = SymbolInfoInteger(n, SYMBOL_ORDER_MODE);
   s.slTpWithEntry = ((orderMode & SYMBOL_ORDER_SL) != 0 && (orderMode & SYMBOL_ORDER_TP) != 0);
   s.ok = (s.tick > 0 && s.point > 0 && s.volStep > 0 && s.volMin > 0);
   return s.ok;
}

bool Host_GetQuote(int sym, TP_Quote &q)
{
   MqlTick t;
   q.ok = false;
   if(!SymbolInfoTick(g_hostSym[sym], t)) return false;
   q.bid = t.bid;
   q.ask = t.ask;
   q.time = (i64)t.time;
   q.ok = (t.bid > 0 && t.ask > 0);
   return q.ok;
}

bool Host_CopyBars(int sym, int tfSec, int count, TP_BarSeries &out)
{
   MqlRates r[];
   ArraySetAsSeries(r, false);
   ENUM_TIMEFRAMES tf = (tfSec == TP_DAY_SEC) ? PERIOD_D1 : ((tfSec == TP_H1_SEC) ? PERIOD_H1 : PERIOD_M15);
   int want = (count > TP_SERIES_MAX) ? TP_SERIES_MAX : count;
   int got = CopyRates(g_hostSym[sym], tf, 0, want, r);
   out.n = 0;
   if(got <= 0) return false;
   for(int i = 0; i < got; i++)
   {
      out.b[i].t = (i64)r[i].time;
      out.b[i].o = r[i].open;
      out.b[i].h = r[i].high;
      out.b[i].l = r[i].low;
      out.b[i].c = r[i].close;
      out.b[i].tv = (double)r[i].tick_volume;
      out.b[i].spreadPts = (double)r[i].spread;
   }
   out.n = got;
   return true;
}

bool Host_CalcProfit(int sym, bool isBuy, double vol, double open, double close, double &profit)
{
   profit = 0;
   return OrderCalcProfit(isBuy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, g_hostSym[sym], vol, open, close, profit);
}

// ---------- positions, orders, deals ----------
int Host_PosCount() { return PositionsTotal(); }

bool Host_PosGet(int i, TP_BrokerPos &p)
{
   ulong t = PositionGetTicket(i);
   if(t == 0 || !PositionSelectByTicket(t)) return false;
   p.ticket = (ulong)PositionGetInteger(POSITION_IDENTIFIER);
   p.sym = HostMT5_SymIndex(PositionGetString(POSITION_SYMBOL));
   p.magic = PositionGetInteger(POSITION_MAGIC);
   p.isBuy = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
   p.volume = PositionGetDouble(POSITION_VOLUME);
   p.priceOpen = PositionGetDouble(POSITION_PRICE_OPEN);
   p.sl = PositionGetDouble(POSITION_SL);
   p.tp = PositionGetDouble(POSITION_TP);
   p.timeOpen = (i64)PositionGetInteger(POSITION_TIME);
   return true;
}

bool HostMT5_IsPendingType(long type)
{
   return (type == ORDER_TYPE_BUY_LIMIT || type == ORDER_TYPE_SELL_LIMIT || type == ORDER_TYPE_BUY_STOP ||
           type == ORDER_TYPE_SELL_STOP || type == ORDER_TYPE_BUY_STOP_LIMIT || type == ORDER_TYPE_SELL_STOP_LIMIT);
}

int Host_ForeignPendingCount()
{
   int c = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong t = OrderGetTicket(i);
      if(t == 0) continue;
      if(HostMT5_IsPendingType(OrderGetInteger(ORDER_TYPE)) && OrderGetInteger(ORDER_MAGIC) != g_hostMagic) c++;
   }
   return c;
}

// The bot only uses market orders. This removes any pending order carrying its own magic.
void Host_CancelOwnPending()
{
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong t = OrderGetTicket(i);
      if(t == 0 || OrderGetInteger(ORDER_MAGIC) != g_hostMagic) continue;
      if(!HostMT5_IsPendingType(OrderGetInteger(ORDER_TYPE))) continue;
      MqlTradeRequest req;
      MqlTradeResult res;
      ZeroMemory(req);
      ZeroMemory(res);
      req.action = TRADE_ACTION_REMOVE;
      req.order = t;
      if(!OrderSend(req, res)) Print("Pending cancel failed: ", res.retcode);
   }
}

int Host_DealCount(i64 fromServer)
{
   if(!HistorySelect((datetime)fromServer, TimeTradeServer() + 86400)) return 0;
   return HistoryDealsTotal();
}

bool Host_DealGet(int i, TP_Deal &d)
{
   ulong t = HistoryDealGetTicket(i);
   if(t == 0) return false;
   long type = HistoryDealGetInteger(t, DEAL_TYPE);
   long entry = HistoryDealGetInteger(t, DEAL_ENTRY);
   long reason = HistoryDealGetInteger(t, DEAL_REASON);
   d.ticket = t;
   d.positionId = (ulong)HistoryDealGetInteger(t, DEAL_POSITION_ID);
   d.sym = HostMT5_SymIndex(HistoryDealGetString(t, DEAL_SYMBOL));
   d.magic = HistoryDealGetInteger(t, DEAL_MAGIC);
   d.isBuy = (type == DEAL_TYPE_BUY);
   d.volume = HistoryDealGetDouble(t, DEAL_VOLUME);
   d.price = HistoryDealGetDouble(t, DEAL_PRICE);
   d.amount = HistoryDealGetDouble(t, DEAL_PROFIT) + HistoryDealGetDouble(t, DEAL_COMMISSION)
              + HistoryDealGetDouble(t, DEAL_SWAP) + HistoryDealGetDouble(t, DEAL_FEE);
   d.time = (i64)HistoryDealGetInteger(t, DEAL_TIME);
   d.byClient = (reason == DEAL_REASON_CLIENT || reason == DEAL_REASON_MOBILE || reason == DEAL_REASON_WEB);
   if(type == DEAL_TYPE_BUY || type == DEAL_TYPE_SELL)
      d.kind = (entry == DEAL_ENTRY_IN) ? TP_DEAL_TRADE_IN : TP_DEAL_TRADE_OUT;
   else if(type == DEAL_TYPE_BALANCE)
      d.kind = TP_DEAL_BALANCE;
   else
      d.kind = TP_DEAL_OTHER;  // credit, bonus, correction, charge: blocks entries until reviewed
   return true;
}

// ---------- trading ----------
ENUM_ORDER_TYPE_FILLING HostMT5_Filling(string sym)
{
   long modes = SymbolInfoInteger(sym, SYMBOL_FILLING_MODE);
   if((modes & SYMBOL_FILLING_IOC) != 0) return ORDER_FILLING_IOC;
   if((modes & SYMBOL_FILLING_FOK) != 0) return ORDER_FILLING_FOK;
   return ORDER_FILLING_RETURN;
}

void HostMT5_Classify(bool sent, const MqlTradeResult &res, TP_SendResult &out)
{
   out.retcode = (int)res.retcode;
   out.order = res.order;
   uint rc = res.retcode;
   if(rc == TRADE_RETCODE_DONE || rc == TRADE_RETCODE_DONE_PARTIAL || rc == TRADE_RETCODE_PLACED) { out.cls = TP_SEND_OK; return; }
   if(rc == TRADE_RETCODE_MARKET_CLOSED) { out.cls = TP_SEND_MARKET_CLOSED; return; }
   if(rc == TRADE_RETCODE_INVALID_STOPS) { out.cls = TP_SEND_ILLEGAL_STOP; return; }
   if(rc == TRADE_RETCODE_TIMEOUT || rc == TRADE_RETCODE_CONNECTION || rc == 0 || !sent)
   {
      // No definite broker answer: unknown outcome, reconcile before anything else.
      if(rc == TRADE_RETCODE_TIMEOUT || rc == TRADE_RETCODE_CONNECTION || rc == 0) { out.cls = TP_SEND_UNKNOWN; return; }
   }
   out.cls = TP_SEND_REJECT;
}

void HostMT5_FillEntry(const TP_EntryRequest &r, MqlTradeRequest &req)
{
   string n = g_hostSym[r.sym];
   ZeroMemory(req);
   req.action = TRADE_ACTION_DEAL;
   req.symbol = n;
   req.volume = r.volume;
   req.type = r.isBuy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   req.price = r.price;
   req.sl = r.sl;
   req.tp = r.tp;
   double pt = SymbolInfoDouble(n, SYMBOL_POINT);
   req.deviation = (pt > 0) ? (ulong)MathCeil(r.deviationPrice / pt) : 0;
   req.magic = (ulong)g_hostMagic;
   req.comment = r.comment;
   req.type_filling = HostMT5_Filling(n);
   req.type_time = ORDER_TIME_GTC;
}

bool Host_OrderCheck(const TP_EntryRequest &r)
{
   MqlTradeRequest req;
   MqlTradeCheckResult chk;
   ZeroMemory(chk);
   HostMT5_FillEntry(r, req);
   bool ok = OrderCheck(req, chk);
   if(!ok || (chk.retcode != 0 && chk.retcode != TRADE_RETCODE_DONE))
   {
      Print("OrderCheck rejected: ", chk.retcode, " ", chk.comment);
      return false;
   }
   return true;
}

void Host_SendEntry(const TP_EntryRequest &r, TP_SendResult &out)
{
   MqlTradeRequest req;
   MqlTradeResult res;
   ZeroMemory(res);
   HostMT5_FillEntry(r, req);
   bool sent = OrderSend(req, res);
   HostMT5_Classify(sent, res, out);
}

void Host_Close(ulong ticket, int sym, bool isBuy, double vol, TP_SendResult &out)
{
   string n = g_hostSym[sym];
   MqlTick t;
   out.cls = TP_SEND_UNKNOWN;
   out.retcode = 0;
   if(!SymbolInfoTick(n, t)) return;
   MqlTradeRequest req;
   MqlTradeResult res;
   ZeroMemory(req);
   ZeroMemory(res);
   req.action = TRADE_ACTION_DEAL;
   req.symbol = n;
   req.position = ticket;
   req.volume = vol;
   req.type = isBuy ? ORDER_TYPE_SELL : ORDER_TYPE_BUY;
   req.price = isBuy ? t.bid : t.ask;
   req.deviation = 50;
   req.magic = (ulong)g_hostMagic;
   req.type_filling = HostMT5_Filling(n);
   req.type_time = ORDER_TIME_GTC;
   bool sent = OrderSend(req, res);
   HostMT5_Classify(sent, res, out);
}

void Host_Modify(ulong ticket, int sym, double sl, double tp, TP_SendResult &out)
{
   MqlTradeRequest req;
   MqlTradeResult res;
   ZeroMemory(req);
   ZeroMemory(res);
   req.action = TRADE_ACTION_SLTP;
   req.symbol = g_hostSym[sym];
   req.position = ticket;
   req.sl = sl;
   req.tp = tp;
   req.magic = (ulong)g_hostMagic;
   bool sent = OrderSend(req, res);
   HostMT5_Classify(sent, res, out);
}

// ---------- files ----------
int HostMT5_CommonFlag() { return FILE_COMMON; }

string HostMT5_StatePath(string suffix)
{
   string mode = MQLInfoInteger(MQL_TESTER) ? "_tester" : "";
   return g_hostFolder + "\\state_" + HostMT5_SafeFileName(HostMT5_AccountKey()) + "_" + IntegerToString(g_hostMagic) + mode + suffix;
}

bool HostMT5_WriteAll(string path, string text)
{
   uchar bytes[];
   int len = StringToCharArray(text, bytes, 0, WHOLE_ARRAY, CP_UTF8) - 1;
   if(len < 0) return false;
   int h = FileOpen(path, FILE_WRITE | FILE_BIN | HostMT5_CommonFlag());
   if(h == INVALID_HANDLE) return false;
   uint written = FileWriteArray(h, bytes, 0, len);
   FileFlush(h);
   FileClose(h);
   return ((int)written == len);
}

bool HostMT5_ReadAll(string path, string &text)
{
   text = "";
   int h = FileOpen(path, FILE_READ | FILE_BIN | HostMT5_CommonFlag());
   if(h == INVALID_HANDLE) return false;
   uchar bytes[];
   int size = (int)FileSize(h);
   int got = (size > 0) ? (int)FileReadArray(h, bytes, 0, size) : 0;
   FileClose(h);
   if(got != size) return false;
   text = CharArrayToString(bytes, 0, got, CP_UTF8);
   return true;
}

// Atomic snapshot plus recovery copy: write tmp, keep the old file as bak, move tmp over the file.
bool Host_SaveState(string blob)
{
   if(MQLInfoInteger(MQL_TESTER)) return true;   // no restarts inside a test run
   string file = HostMT5_StatePath(".txt");
   string tmp = HostMT5_StatePath(".tmp");
   string bak = HostMT5_StatePath(".bak");
   if(!HostMT5_WriteAll(tmp, blob)) return false;
   if(FileIsExist(file, HostMT5_CommonFlag()))
      FileCopy(file, HostMT5_CommonFlag(), bak, FILE_REWRITE | HostMT5_CommonFlag());
   return FileMove(tmp, HostMT5_CommonFlag(), file, FILE_REWRITE | HostMT5_CommonFlag());
}

int Host_LoadState(string &blob)
{
   if(MQLInfoInteger(MQL_TESTER)) return 0;      // every test run starts fresh
   string file = HostMT5_StatePath(".txt");
   string bak = HostMT5_StatePath(".bak");
   bool hasFile = FileIsExist(file, HostMT5_CommonFlag());
   bool hasBak = FileIsExist(bak, HostMT5_CommonFlag());
   if(!hasFile && !hasBak) return 0;
   if(hasFile && HostMT5_ReadAll(file, blob) && TP_StateDeserialize(blob, g_hostProbe)) return 1;
   if(hasBak && HostMT5_ReadAll(bak, blob) && TP_StateDeserialize(blob, g_hostProbe))
   {
      Print("Primary state unreadable, using recovery copy");
      return 1;
   }
   return -1;
}

// One owner per broker and account. The handle stays open, so a second instance cannot acquire it
// and the operating system releases it even after a crash.
bool Host_AcquireOwnerLock()
{
   if(MQLInfoInteger(MQL_TESTER)) return true;
   if(g_ownerHandle != INVALID_HANDLE) return true;
   string path = g_hostFolder + "\\owner_" + HostMT5_SafeFileName(HostMT5_AccountKey()) + ".lock";
   g_ownerHandle = FileOpen(path, FILE_WRITE | FILE_BIN | HostMT5_CommonFlag());
   return g_ownerHandle != INVALID_HANDLE;
}

void HostMT5_ReleaseOwnerLock()
{
   if(g_ownerHandle != INVALID_HANDLE) FileClose(g_ownerHandle);
   g_ownerHandle = INVALID_HANDLE;
}

// ---------- audit ----------
void Host_Audit(int channel, string line)
{
   string name = (channel == TP_AUDIT_DECISION) ? "decisions" : ((channel == TP_AUDIT_TRADE) ? "trades" : "events");
   string path = g_hostFolder + "\\" + g_hostTag + "_" + name + ".csv";
   int h = FileOpen(path, FILE_READ | FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_SHARE_READ | HostMT5_CommonFlag());
   if(h == INVALID_HANDLE) return;
   bool empty = (FileSize(h) == 0);
   FileSeek(h, 0, SEEK_END);
   if(empty && channel == TP_AUDIT_DECISION) FileWriteString(h, TP_AuditDecisionHeader() + "\r\n");
   if(empty && channel == TP_AUDIT_TRADE) FileWriteString(h, TP_AuditTradeHeader() + "\r\n");
   if(empty && channel == TP_AUDIT_EVENT) FileWriteString(h, "server_time,event\r\n");
   FileWriteString(h, line + "\r\n");
   FileClose(h);
}

void Host_Alert(string msg)
{
   Print("[TradePilot] ", msg);
   if(!MQLInfoInteger(MQL_TESTER)) Alert("TradePilot: ", msg);
}

// ---------- clock schedule and news sources ----------
// clock_offsets.csv: "valid_until,<server epoch>" then "<from server epoch>,<offset seconds>" rows.
bool HostMT5_LoadClock(TP_Clock &c)
{
   c.n = 0;
   c.validUntil = 0;
   string path = g_hostFolder + "\\clock_offsets.csv";
   int h = FileOpen(path, FILE_READ | FILE_TXT | FILE_ANSI | FILE_SHARE_READ | HostMT5_CommonFlag());
   if(h == INVALID_HANDLE) return false;
   while(!FileIsEnding(h))
   {
      string line = FileReadString(h);
      string parts[];
      if(StringSplit(line, ',', parts) < 2) continue;
      if(parts[0] == "valid_until") c.validUntil = (i64)StringToInteger(parts[1]);
      else if(StringToInteger(parts[0]) > 0) TP_ClockAdd(c, (i64)StringToInteger(parts[0]), (int)StringToInteger(parts[1]));
   }
   FileClose(h);
   return (c.n > 0 && c.validUntil > 0);
}

// In live trading the broker's actual offset must agree with the schedule, or entries block.
void HostMT5_CheckLiveClock(TP_Clock &c)
{
   if(MQLInfoInteger(MQL_TESTER)) { c.liveMismatch = false; return; }
   i64 server = (i64)TimeTradeServer();
   i64 gmt = (i64)TimeGMT();
   i64 actual = server - gmt;
   i64 mapped = server - TP_ToUtcBestEffort(c, server);
   i64 diff = actual - mapped;
   if(diff < 0) diff = -diff;
   c.liveMismatch = (diff > 120);
}

// news_fixture.csv: "coverage,<from utc>,<to utc>" then "<utc epoch>,<CCY>,HIGH" rows.
bool HostMT5_LoadNewsFixture(TP_News &t)
{
   TP_NewsClear(t);
   t.maxAgeSec = 0;
   string path = g_hostFolder + "\\news_fixture.csv";
   int h = FileOpen(path, FILE_READ | FILE_TXT | FILE_ANSI | FILE_SHARE_READ | HostMT5_CommonFlag());
   if(h == INVALID_HANDLE) return false;
   while(!FileIsEnding(h))
   {
      string line = FileReadString(h);
      string parts[];
      int k = StringSplit(line, ',', parts);
      if(k < 3) continue;
      if(parts[0] == "coverage") { t.coverFromUtc = (i64)StringToInteger(parts[1]); t.coverToUtc = (i64)StringToInteger(parts[2]); }
      else if(parts[2] == "HIGH") TP_NewsAdd(t, (i64)StringToInteger(parts[0]), parts[1]);
   }
   FileClose(h);
   return t.coverToUtc > t.coverFromUtc;
}

// Live calendar. MT5 calendar value times are trade-server times; they are mapped to UTC here.
bool HostMT5_RefreshLiveNews(TP_News &t, const TP_Clock &clk, const TP_Config &cfg)
{
   datetime now = TimeTradeServer();
   datetime from = now - 86400;
   datetime to = now + 7 * 86400;
   string seen[8];
   int nSeen = 0;
   TP_NewsClear(t);
   for(int s = 0; s < cfg.nSymbols; s++)
   {
      string pair[2];
      pair[0] = StringSubstr(cfg.canon[s], 0, 3);
      pair[1] = StringSubstr(cfg.canon[s], 3, 3);
      for(int c = 0; c < 2; c++)
      {
         if(TP_CcyCode(pair[c]) < 0) continue;
         bool dup = false;
         for(int k = 0; k < nSeen; k++) if(seen[k] == pair[c]) dup = true;
         if(dup) continue;
         seen[nSeen] = pair[c];
         nSeen++;
         MqlCalendarValue vals[];
         ResetLastError();
         if(CalendarValueHistory(vals, from, to, NULL, pair[c]) < 0 || GetLastError() != 0)
         {
            TP_NewsClear(t);
            return false;
         }
         for(int i = 0; i < ArraySize(vals); i++)
         {
            MqlCalendarEvent ev;
            if(!CalendarEventById(vals[i].event_id, ev)) { TP_NewsClear(t); return false; }
            if(ev.importance != CALENDAR_IMPORTANCE_HIGH) continue;
            TP_NewsAdd(t, TP_ToUtcBestEffort(clk, (i64)vals[i].time), pair[c]);
         }
      }
   }
   t.coverFromUtc = TP_ToUtcBestEffort(clk, (i64)from);
   t.coverToUtc = TP_ToUtcBestEffort(clk, (i64)to);
   t.loadedAtUtc = TP_ToUtcBestEffort(clk, (i64)now);
   t.maxAgeSec = 2 * 3600;
   return true;
}

#endif
