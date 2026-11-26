// Simulated broker implementing the Host_* contract, with scriptable failures. Fixtures only.
#ifndef TP_FAKEHOST_MQH
#define TP_FAKEHOST_MQH
#include "../Core/Types.mqh"
#include "../Core/MarketDataClock.mqh"

#ifndef TP_NATIVE
void TP_Print(string s) { Print(s); }
#endif

#define FH_MAX_POS 16
#define FH_MAX_DEALS 40000
#define FH_MAX_BARS 26000

// Send behaviours
#define FH_SEND_NORMAL 0
#define FH_SEND_TIMEOUT_FILLED 1
#define FH_SEND_TIMEOUT_NOFILL 2
#define FH_SEND_REJECT 3
#define FH_SEND_PARTIAL_THEN_DELAYED 4
#define FH_SEND_NO_PROTECTION 5

struct FH_Series
{
   TP_Bar b[FH_MAX_BARS];
   int n;
   FH_Series() { n = 0; }
};

struct FH_Pos
{
   bool   active;
   ulong  ticket;
   int    sym;
   long   magic;
   bool   isBuy;
   double volume, priceOpen, sl, tp;
   i64    timeOpen;
   FH_Pos() { active = false; ticket = 0; sym = -1; magic = 0; isBuy = false; volume = 0; priceOpen = 0; sl = 0; tp = 0; timeOpen = 0; }
};

i64           FH_now = 0;
bool          FH_connected = true;
TP_Quote      FH_q[TP_MAX_SYMBOLS];
TP_SymbolSpec FH_spec[TP_MAX_SYMBOLS];
double        FH_contract[TP_MAX_SYMBOLS];
bool          FH_quoteJpy[TP_MAX_SYMBOLS];
FH_Series     FH_m15[TP_MAX_SYMBOLS];
FH_Series     FH_h1[TP_MAX_SYMBOLS];
FH_Series     FH_d1[TP_MAX_SYMBOLS];
double        FH_balance = 0;
double        FH_acctRate = 1.0;      // account currency per USD, to exercise non-USD accounts
double        FH_commPerLot = 0;      // actual round-trip commission charged
FH_Pos        FH_pos[FH_MAX_POS];
TP_Deal       FH_deals[FH_MAX_DEALS];
int           FH_nDeals = 0;
ulong         FH_nextTicket = 1000;
long          FH_magic = 32026110;
int           FH_sendMode = FH_SEND_NORMAL;
int           FH_closeMode = 0;       // 0 ok, 1 market closed, 2 timeout but executed
int           FH_modifyMode = 0;      // 0 ok, 1 illegal stop, 2 generic reject
bool          FH_orderCheckOk = true;
double        FH_fillSlip = 0;        // adverse fill distance
double        FH_delayedVol = 0;
int           FH_delayedSym = -1;
ulong         FH_delayedTicket = 0;
double        FH_delayedPrice = 0;
int           FH_sendCount = 0, FH_closeCount = 0, FH_modifyCount = 0;
bool          FH_saveFail = false;
string        FH_blob = "";
int           FH_loadCode = 0;
bool          FH_ownerFree = true;
string        FH_events = "";
int           FH_alerts = 0;
int           FH_tradeRows = 0, FH_decisionRows = 0;
string        FH_lastTradeRow = "";
int           FH_foreignPending = 0;
bool          FH_keepEvents = true;
int           FH_reasonHits[64];

void FH_Reset()
{
   FH_now = 0; FH_connected = true; FH_balance = 10000; FH_acctRate = 1.0; FH_commPerLot = 5;
   for(int i = 0; i < FH_MAX_POS; i++) FH_pos[i].active = false;
   FH_nDeals = 0; FH_nextTicket = 1000; FH_magic = 32026110;
   FH_sendMode = FH_SEND_NORMAL; FH_closeMode = 0; FH_modifyMode = 0; FH_orderCheckOk = true; FH_fillSlip = 0;
   FH_delayedVol = 0; FH_delayedSym = -1; FH_delayedTicket = 0; FH_delayedPrice = 0;
   FH_sendCount = 0; FH_closeCount = 0; FH_modifyCount = 0; FH_saveFail = false; FH_blob = ""; FH_loadCode = 0; FH_ownerFree = true;
   for(int r = 0; r < 64; r++) FH_reasonHits[r] = 0;
   FH_events = ""; FH_alerts = 0; FH_tradeRows = 0; FH_decisionRows = 0; FH_lastTradeRow = ""; FH_foreignPending = 0; FH_keepEvents = true;
   for(int s = 0; s < TP_MAX_SYMBOLS; s++)
   {
      FH_m15[s].n = 0; FH_h1[s].n = 0; FH_d1[s].n = 0;
      TP_Quote blank;
      FH_q[s] = blank;
      FH_spec[s].ok = true; FH_spec[s].tick = 0.00001; FH_spec[s].point = 0.00001; FH_spec[s].volMin = 0.01; FH_spec[s].volMax = 100; FH_spec[s].volStep = 0.01;
      FH_spec[s].stopsLevelPts = 0; FH_spec[s].freezeLevelPts = 0; FH_spec[s].slTpWithEntry = true;
      FH_contract[s] = 100000; FH_quoteJpy[s] = false;
   }
}

bool FH_EventHas(string needle) { return StringFind(FH_events, needle) >= 0; }

double FH_Profit(int sym, bool isBuy, double vol, double open, double close)
{
   double diff = isBuy ? (close - open) : (open - close);
   double v = diff * vol * FH_contract[sym];
   if(FH_quoteJpy[sym]) v /= close;
   return v * FH_acctRate;
}

double FH_Floating()
{
   double f = 0;
   for(int i = 0; i < FH_MAX_POS; i++)
      if(FH_pos[i].active)
      {
         double px = FH_pos[i].isBuy ? FH_q[FH_pos[i].sym].bid : FH_q[FH_pos[i].sym].ask;
         f += FH_Profit(FH_pos[i].sym, FH_pos[i].isBuy, FH_pos[i].volume, FH_pos[i].priceOpen, px);
      }
   return f;
}

void FH_AddDeal(ulong posId, int sym, long magic, int kind, bool byClient, bool isBuy, double vol, double price, double amount)
{
   if(FH_nDeals >= FH_MAX_DEALS) return;
   FH_deals[FH_nDeals].ticket = FH_nextTicket; FH_nextTicket++;
   FH_deals[FH_nDeals].positionId = posId;
   FH_deals[FH_nDeals].sym = sym;
   FH_deals[FH_nDeals].magic = magic;
   FH_deals[FH_nDeals].kind = kind;
   FH_deals[FH_nDeals].byClient = byClient;
   FH_deals[FH_nDeals].isBuy = isBuy;
   FH_deals[FH_nDeals].volume = vol;
   FH_deals[FH_nDeals].price = price;
   FH_deals[FH_nDeals].amount = amount;
   FH_deals[FH_nDeals].time = FH_now;
   FH_balance += amount;
   FH_nDeals++;
}

void FH_CashFlow(double amount) { FH_AddDeal(0, -1, 0, TP_DEAL_BALANCE, false, false, 0, 0, amount); }

// Closes volume from a position at a price, booking the realised result and half the commission.
void FH_CloseVolume(int i, double vol, double price, bool byClient)
{
   double pnl = FH_Profit(FH_pos[i].sym, FH_pos[i].isBuy, vol, FH_pos[i].priceOpen, price);
   FH_AddDeal(FH_pos[i].ticket, FH_pos[i].sym, byClient ? 0 : FH_pos[i].magic, TP_DEAL_TRADE_OUT, byClient, !FH_pos[i].isBuy, vol, price,
              pnl - 0.5 * FH_commPerLot * vol);
   FH_pos[i].volume = NormalizeDouble(FH_pos[i].volume - vol, 8);
   if(FH_pos[i].volume <= 0.0000001) FH_pos[i].active = false;
}

// Broker-side execution of stops and targets on the current quote.
void FH_ApplyProtection()
{
   for(int i = 0; i < FH_MAX_POS; i++)
   {
      if(!FH_pos[i].active) continue;
      int s = FH_pos[i].sym;
      double px = FH_pos[i].isBuy ? FH_q[s].bid : FH_q[s].ask;
      bool slHit = FH_pos[i].sl > 0 && (FH_pos[i].isBuy ? px <= FH_pos[i].sl : px >= FH_pos[i].sl);
      bool tpHit = FH_pos[i].tp > 0 && (FH_pos[i].isBuy ? px >= FH_pos[i].tp : px <= FH_pos[i].tp);
      if(slHit) FH_CloseVolume(i, FH_pos[i].volume, px, false);
      else if(tpHit) FH_CloseVolume(i, FH_pos[i].volume, FH_pos[i].tp, false);
   }
}

void FH_DeliverDelayedFill()
{
   if(FH_delayedVol <= 0) return;
   for(int i = 0; i < FH_MAX_POS; i++)
      if(FH_pos[i].active && FH_pos[i].ticket == FH_delayedTicket)
      {
         double total = FH_pos[i].volume + FH_delayedVol;
         FH_pos[i].priceOpen = (FH_pos[i].priceOpen * FH_pos[i].volume + FH_delayedPrice * FH_delayedVol) / total;
         FH_pos[i].volume = total;
         FH_AddDeal(FH_pos[i].ticket, FH_pos[i].sym, FH_pos[i].magic, TP_DEAL_TRADE_IN, false, FH_pos[i].isBuy, FH_delayedVol, FH_delayedPrice,
                    -0.5 * FH_commPerLot * FH_delayedVol);
      }
   FH_delayedVol = 0;
}

// ---------- Host_* contract ----------
i64    Host_ServerNow() { return FH_now; }
bool   Host_Connected() { return FH_connected; }
string Host_AccountId() { return "FAKE_1"; }
double Host_Equity() { return FH_balance + FH_Floating(); }
double Host_Balance() { return FH_balance; }
bool   Host_GetSpec(int sym, TP_SymbolSpec &s) { s = FH_spec[sym]; return s.ok; }
bool   Host_GetQuote(int sym, TP_Quote &q) { q = FH_q[sym]; return q.ok; }

bool Host_CopyBars(int sym, int tfSec, int count, TP_BarSeries &out)
{
   int want = (count > TP_SERIES_MAX) ? TP_SERIES_MAX : count;
   out.n = 0;
   if(tfSec == TP_DAY_SEC)
   {
      int first = (FH_d1[sym].n > want) ? FH_d1[sym].n - want : 0;
      for(int i = first; i < FH_d1[sym].n; i++) { out.b[out.n] = FH_d1[sym].b[i]; out.n++; }
   }
   else if(tfSec == TP_H1_SEC)
   {
      int first = (FH_h1[sym].n > want) ? FH_h1[sym].n - want : 0;
      for(int i = first; i < FH_h1[sym].n; i++) { out.b[out.n] = FH_h1[sym].b[i]; out.n++; }
   }
   else
   {
      int first = (FH_m15[sym].n > want) ? FH_m15[sym].n - want : 0;
      for(int i = first; i < FH_m15[sym].n; i++) { out.b[out.n] = FH_m15[sym].b[i]; out.n++; }
   }
   return out.n > 0;
}

bool Host_CalcProfit(int sym, bool isBuy, double vol, double open, double close, double &profit)
{
   profit = FH_Profit(sym, isBuy, vol, open, close);
   return true;
}

int Host_PosCount()
{
   int c = 0;
   for(int i = 0; i < FH_MAX_POS; i++) if(FH_pos[i].active) c++;
   return c;
}

bool Host_PosGet(int i, TP_BrokerPos &p)
{
   int c = 0;
   for(int k = 0; k < FH_MAX_POS; k++)
   {
      if(!FH_pos[k].active) continue;
      if(c == i)
      {
         p.ticket = FH_pos[k].ticket; p.sym = FH_pos[k].sym; p.magic = FH_pos[k].magic; p.isBuy = FH_pos[k].isBuy;
         p.volume = FH_pos[k].volume; p.priceOpen = FH_pos[k].priceOpen; p.sl = FH_pos[k].sl; p.tp = FH_pos[k].tp; p.timeOpen = FH_pos[k].timeOpen;
         return true;
      }
      c++;
   }
   return false;
}

int  Host_ForeignPendingCount() { return FH_foreignPending; }
void Host_CancelOwnPending() {}

int FH_dealFirst = 0;
int Host_DealCount(i64 fromServer)
{
   int first = FH_nDeals;
   for(int i = FH_nDeals - 1; i >= 0; i--)
   {
      if(FH_deals[i].time < fromServer) break;
      first = i;
   }
   FH_dealFirst = first;
   return FH_nDeals - first;
}
bool Host_DealGet(int i, TP_Deal &d) { d = FH_deals[FH_dealFirst + i]; return true; }

bool Host_OrderCheck(const TP_EntryRequest &r) { return FH_orderCheckOk; }

int FH_OpenPosition(int sym, long magic, bool isBuy, double vol, double price, double sl, double tp)
{
   for(int i = 0; i < FH_MAX_POS; i++)
   {
      if(FH_pos[i].active) continue;
      FH_pos[i].active = true;
      FH_pos[i].ticket = FH_nextTicket; FH_nextTicket++;
      FH_pos[i].sym = sym; FH_pos[i].magic = magic; FH_pos[i].isBuy = isBuy; FH_pos[i].volume = vol;
      FH_pos[i].priceOpen = price; FH_pos[i].sl = sl; FH_pos[i].tp = tp; FH_pos[i].timeOpen = FH_now;
      FH_AddDeal(FH_pos[i].ticket, sym, magic, TP_DEAL_TRADE_IN, false, isBuy, vol, price, -0.5 * FH_commPerLot * vol);
      return i;
   }
   return -1;
}

void Host_SendEntry(const TP_EntryRequest &r, TP_SendResult &out)
{
   FH_sendCount++;
   double slip = r.isBuy ? FH_fillSlip : -FH_fillSlip;
   double px = r.price + slip;
   out.cls = TP_SEND_OK;
   out.retcode = 10009;
   if(FH_sendMode == FH_SEND_REJECT) { out.cls = TP_SEND_REJECT; out.retcode = 10006; return; }
   if(FH_sendMode == FH_SEND_TIMEOUT_NOFILL) { out.cls = TP_SEND_UNKNOWN; out.retcode = 10012; return; }
   if(FH_sendMode == FH_SEND_TIMEOUT_FILLED) { out.cls = TP_SEND_UNKNOWN; out.retcode = 10012; FH_OpenPosition(r.sym, FH_magic, r.isBuy, r.volume, px, r.sl, r.tp); return; }
   if(FH_sendMode == FH_SEND_NO_PROTECTION) { FH_OpenPosition(r.sym, FH_magic, r.isBuy, r.volume, px, 0, 0); return; }
   if(FH_sendMode == FH_SEND_PARTIAL_THEN_DELAYED)
   {
      double first = NormalizeDouble(MathFloor(r.volume / 2.0 / 0.01) * 0.01, 2);
      int k = FH_OpenPosition(r.sym, FH_magic, r.isBuy, first, px, r.sl, r.tp);
      FH_delayedVol = NormalizeDouble(r.volume - first, 2);
      FH_delayedSym = r.sym;
      FH_delayedTicket = FH_pos[k].ticket;
      FH_delayedPrice = px;
      return;
   }
   FH_OpenPosition(r.sym, FH_magic, r.isBuy, r.volume, px, r.sl, r.tp);
}

void Host_Close(ulong ticket, int sym, bool isBuy, double vol, TP_SendResult &out)
{
   FH_closeCount++;
   out.cls = TP_SEND_OK;
   out.retcode = 10009;
   if(FH_closeMode == 1 || !FH_connected) { out.cls = TP_SEND_MARKET_CLOSED; out.retcode = 10018; return; }
   for(int i = 0; i < FH_MAX_POS; i++)
      if(FH_pos[i].active && FH_pos[i].ticket == ticket)
      {
         double px = isBuy ? FH_q[sym].bid : FH_q[sym].ask;
         double v = (vol > FH_pos[i].volume) ? FH_pos[i].volume : vol;
         FH_CloseVolume(i, v, px, false);
         if(FH_closeMode == 2) { out.cls = TP_SEND_UNKNOWN; out.retcode = 10012; }
         return;
      }
   out.cls = TP_SEND_REJECT;
}

void Host_Modify(ulong ticket, int sym, double sl, double tp, TP_SendResult &out)
{
   FH_modifyCount++;
   out.cls = TP_SEND_OK;
   out.retcode = 10009;
   if(FH_modifyMode == 1) { out.cls = TP_SEND_ILLEGAL_STOP; out.retcode = 10016; return; }
   if(FH_modifyMode == 2) { out.cls = TP_SEND_REJECT; out.retcode = 10006; return; }
   if(FH_modifyMode == 3) return;   // acknowledged, not applied yet
   for(int i = 0; i < FH_MAX_POS; i++)
      if(FH_pos[i].active && FH_pos[i].ticket == ticket) { FH_pos[i].sl = sl; FH_pos[i].tp = tp; return; }
   out.cls = TP_SEND_REJECT;
}

bool Host_SaveState(string blob)
{
   if(FH_saveFail) return false;
   FH_blob = blob;
   FH_loadCode = 1;
   return true;
}
int  Host_LoadState(string &blob) { blob = FH_blob; return FH_loadCode; }
bool Host_AcquireOwnerLock() { return FH_ownerFree; }

void Host_Audit(int channel, string line)
{
   if(channel == TP_AUDIT_TRADE) { FH_tradeRows++; FH_lastTradeRow = line; }
   if(channel == TP_AUDIT_DECISION)
   {
      FH_decisionRows++;
      for(int r = 0; r < 64; r++)
         if(StringFind(line, "," + TP_ReasonName(r) + ",") >= 0) { FH_reasonHits[r]++; break; }
   }
   if(channel == TP_AUDIT_EVENT && FH_keepEvents) FH_events += line + "\n";
}
void Host_Alert(string msg) { FH_alerts++; }

#endif
