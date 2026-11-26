//+------------------------------------------------------------------+
//| GenusLab Trade Pilot - demo-first Expert Advisor (plan v3.2)     |
//| Attach to one chart only. One instance owns the whole account.   |
//| No win rate, return or profitability has been demonstrated.      |
//+------------------------------------------------------------------+
#property copyright "GenusLab Technologies"
#property version   "3.20"
#property description "Trend pullback framework: demo first, 0.25% risk, broker-side protection, account shutdowns."
#property strict

#include "Core/Types.mqh"
#include "Host/HostMT5.mqh"
#include "Core/ExecutionEngine.mqh"

enum TP_InpStrategySet
{
   TP_SET_PULLBACK = 0,        // PULLBACK_V1 (baseline)
   TP_SET_TREND = 1,           // TREND_STRENGTH_V1
   TP_SET_LONDON = 2,          // LONDON_BREAK_V1
   TP_SET_PULL_LONDON = 3,     // Phase 2 only: PULLBACK_V1 then LONDON_BREAK_V1, after admission
   TP_SET_TREND_D1 = 4,        // v4.0 TREND_D1_V1: daily breakout, 3 ATR chandelier, 7 majors
   TP_SET_TREND_D1_SLOW = 5    // v4.0 TREND_D1_SLOW challenger: 100-day breakout, 4 ATR
};

input group "Scope"
input int               InpPhase = 1;                       // Phase (1 = EURUSD only, 2 = four instruments)
input string            InpSymbolMap = "EURUSD=EURUSD";     // canonical=broker symbol, comma separated (explicit suffix mapping)
input string            InpOnlySymbol = "";                 // Phase 2 research only: subset of the fixed list, e.g. "EURUSD,GBPUSD" (blank = all four)
input TP_InpStrategySet InpStrategy = TP_SET_PULLBACK;      // Entry strategy
input TP_ExitMode       InpExitMode = TP_ADAPTIVE_V2;       // Exit mode (frozen per position)
input bool              InpVolConf = false;                 // VOLCONF_V1 tick-volume confirmation
input group "Broker costs (unknown costs block entries)"
input string            InpCommission = "";                 // Round-trip commission+fees per lot, account currency: EURUSD=7.0,...
input string            InpSlippage = "";                   // Adverse-slippage allowance, price units: EURUSD=0.00002,...
input group "Timing"
input int               InpEntryCutoffHour = 13;            // ENTRY_CUTOFF hour UTC (15 is a research control only)
input group "Shutdowns"
input bool              InpProfitShutdown = false;          // Optional +5% net daily profit shutdown
input group "Operator"
input bool              InpPauseOnStart = false;            // Start with new entries paused
input string            InpManualReviewNote = "";           // Reviewer and reason: a new text clears overall/fault/emergency locks
input long              InpMagic = 32026110;                // Magic number
input string            InpRunTag = "demo";                 // File prefix for audit and ledger CSVs

TP_Engine g_engine;
string    g_btnPause = "TP_BtnPause";
string    g_btnFlatten = "TP_BtnFlatten";
datetime  g_lastNewsTry = 0;
bool      g_liveCalendar = false;

bool ParseKeyValue(string src, string key, string &value)
{
   string items[];
   int n = StringSplit(src, ',', items);
   for(int i = 0; i < n; i++)
   {
      string kv[];
      if(StringSplit(items[i], '=', kv) == 2)
      {
         string k = kv[0];
         string v = kv[1];
         StringTrimLeft(k); StringTrimRight(k);
         StringTrimLeft(v); StringTrimRight(v);
         if(k == key) { value = v; return true; }
      }
   }
   return false;
}

bool ConfigureEngine()
{
   TP_Config cfg;
   string canon1[1] = { "EURUSD" };
   string canon4[4] = { "EURUSD", "GBPUSD", "USDJPY", "XAUUSD" };   // fixed in advance by the plan
   // Research version 4.0 universe, fixed in research/TREND_D1_V1_preregistration.md.
   string canon7[7] = { "EURUSD", "GBPUSD", "USDJPY", "USDCHF", "AUDUSD", "USDCAD", "NZDUSD" };
   bool v4 = (InpStrategy == TP_SET_TREND_D1 || InpStrategy == TP_SET_TREND_D1_SLOW);
   cfg.phase = v4 ? 2 : InpPhase;
   // Instruments are fixed in advance. InpOnlySymbol selects a subset for per-instrument research runs.
   string chosen[8];
   int nChosen = 0;
   if(v4)
   {
      for(int k = 0; k < 7; k++)
         if(InpOnlySymbol == "" || StringFind("," + InpOnlySymbol + ",", "," + canon7[k] + ",") >= 0) { chosen[nChosen] = canon7[k]; nChosen++; }
      if(nChosen == 0) { Print("InpOnlySymbol must list symbols from the version 4.0 universe."); return false; }
   }
   else if(InpPhase >= 2)
   {
      for(int k = 0; k < 4; k++)
         if(InpOnlySymbol == "" || StringFind("," + InpOnlySymbol + ",", "," + canon4[k] + ",") >= 0) { chosen[nChosen] = canon4[k]; nChosen++; }
      if(nChosen == 0) { Print("InpOnlySymbol must list symbols from EURUSD, GBPUSD, USDJPY, XAUUSD."); return false; }
   }
   else
   {
      chosen[0] = canon1[0];
      nChosen = 1;
   }
   cfg.nSymbols = nChosen;
   g_hostSymCount = cfg.nSymbols;
   for(int i = 0; i < cfg.nSymbols; i++)
   {
      cfg.canon[i] = chosen[i];
      string brokerName;
      if(!ParseKeyValue(InpSymbolMap, cfg.canon[i], brokerName))
      {
         Print("Missing symbol mapping for ", cfg.canon[i], ". Set InpSymbolMap explicitly.");
         return false;
      }
      g_hostSym[i] = brokerName;
      string v;
      if(ParseKeyValue(InpCommission, cfg.canon[i], v)) { cfg.commPerLot[i] = StringToDouble(v); cfg.commKnown[i] = true; }
      if(ParseKeyValue(InpSlippage, cfg.canon[i], v)) { cfg.slipPrice[i] = StringToDouble(v); cfg.slipKnown[i] = true; }
      if(!cfg.commKnown[i] || !cfg.slipKnown[i])
         Print("Costs not configured for ", cfg.canon[i], ": entries on it stay blocked (COST_UNKNOWN).");
   }
   switch(InpStrategy)
   {
      case TP_SET_TREND: cfg.strategies[0] = TP_TREND_STRENGTH_V1; cfg.nStrategies = 1; break;
      case TP_SET_LONDON: cfg.strategies[0] = TP_LONDON_BREAK_V1; cfg.nStrategies = 1; break;
      case TP_SET_PULL_LONDON:
         if(InpPhase < 2) { Print("Phase 1 runs one strategy at a time."); return false; }
         cfg.strategies[0] = TP_PULLBACK_V1; cfg.strategies[1] = TP_LONDON_BREAK_V1; cfg.nStrategies = 2;
         break;
      default: cfg.strategies[0] = TP_PULLBACK_V1; cfg.nStrategies = 1; break;
   }
   cfg.exitMode = InpExitMode;
   cfg.volConf = InpVolConf;
   if(v4)
   {
      // Frozen version 4.0 rules, including owner decisions D1, D2 and D5.
      cfg.strategies[0] = (InpStrategy == TP_SET_TREND_D1_SLOW) ? TP_TREND_D1_SLOW : TP_TREND_D1_V1;
      cfg.nStrategies = 1;
      if(InpExitMode != TP_CHANDELIER_V1) Print("Version 4.0 always uses CHANDELIER_V1; InpExitMode is ignored.");
      cfg.exitMode = TP_CHANDELIER_V1;
      cfg.volConf = false;
      cfg.holdOvernight = true;
      cfg.dailyLockFlatten = false;
      cfg.minLotOverallLock = true;
      cfg.overrunTol = 0.05;
   }
   else if(InpExitMode == TP_CHANDELIER_V1)
   {
      Print("CHANDELIER_V1 belongs to version 4.0 strategies only.");
      return false;
   }
   cfg.entryCutoffSec = InpEntryCutoffHour * 3600;
   cfg.profitEnabled = InpProfitShutdown;
   cfg.magic = InpMagic;
   g_engine.cfg = cfg;
   return true;
}

void RefreshNewsIfNeeded()
{
   if(!g_liveCalendar) return;
   datetime now = TimeCurrent();
   if(now - g_lastNewsTry < 900) return;
   g_lastNewsTry = now;
   if(!HostMT5_RefreshLiveNews(g_engine.news, g_engine.clk, g_engine.cfg))
      Print("Calendar refresh failed. Entries block until calendar status is known.");
}

void MakeButton(string name, string text, int x, int y)
{
   if(ObjectFind(0, name) < 0) ObjectCreate(0, name, OBJ_BUTTON, 0, 0, 0);
   ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_RIGHT_UPPER);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, name, OBJPROP_XSIZE, 170);
   ObjectSetInteger(0, name, OBJPROP_YSIZE, 26);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
   ObjectSetInteger(0, name, OBJPROP_STATE, false);
}

void RefreshDashboard()
{
   if(MQLInfoInteger(MQL_TESTER)) return;
   Comment(g_engine.StatusText());
   ObjectSetString(0, g_btnPause, OBJPROP_TEXT, g_engine.st.led.pauseEntries ? "Resume New Entries" : "Pause New Entries");
}

int OnInit()
{
   if(InpPhase != 1 && InpPhase != 2) { Print("Phase must be 1 or 2."); return INIT_PARAMETERS_INCORRECT; }
   if(InpEntryCutoffHour != 13 && InpEntryCutoffHour != 15) { Print("Cutoff must be 13 or 15 UTC."); return INIT_PARAMETERS_INCORRECT; }
   HostMT5_Init(InpMagic, InpRunTag);
   if(!ConfigureEngine()) return INIT_PARAMETERS_INCORRECT;

   if(!HostMT5_LoadClock(g_engine.clk))
      Print("clock_offsets.csv not found or invalid in Common\\Files\\TradePilot. Clock is uncertain: entries block.");
   if(HostMT5_LoadNewsFixture(g_engine.news))
      Print("Using archived news fixture.");
   else if(MQLInfoInteger(MQL_TESTER))
      Print("No news fixture for this test: unknown calendar status blocks every entry.");
   else
   {
      g_liveCalendar = true;
      RefreshNewsIfNeeded();
   }

   bool isOwner = g_engine.Boot();
   if(!isOwner) Print("Another instance owns this account. This one stays read-only.");
   g_engine.ManualReview(InpManualReviewNote);
   if(InpPauseOnStart) g_engine.SetPause(true);

   if(!MQLInfoInteger(MQL_TESTER))
   {
      MakeButton(g_btnPause, "Pause New Entries", 180, 30);
      MakeButton(g_btnFlatten, "Emergency Flatten", 180, 62);
   }
   if(!MQLInfoInteger(MQL_TESTER)) EventSetTimer(1);
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   if(!MQLInfoInteger(MQL_TESTER)) EventKillTimer();
   if(g_engine.owner) g_engine.Persist();
   HostMT5_ReleaseOwnerLock();
   ObjectDelete(0, g_btnPause);
   ObjectDelete(0, g_btnFlatten);
   Comment("");
}

void RunCycle()
{
   // Tester only: several ticks can share one second. Evaluate once per second, or at once after a trade event.
   if(MQLInfoInteger(MQL_TESTER))
   {
      static datetime lastSecond = 0;
      datetime nowSec = TimeCurrent();
      if(nowSec == lastSecond && g_engine.txnQueued == 0) return;
      lastSecond = nowSec;
   }
   HostMT5_CheckLiveClock(g_engine.clk);
   RefreshNewsIfNeeded();
   g_engine.Cycle();
}

void OnTick() { RunCycle(); }

// Protective actions keep running on the one-second timer when no ticks arrive.
void OnTimer()
{
   RunCycle();
   RefreshDashboard();
}

// Only queues. Broker state is reconciled on the next cycle, so callback order does not matter.
void OnTradeTransaction(const MqlTradeTransaction &trans, const MqlTradeRequest &request, const MqlTradeResult &result)
{
   g_engine.NoteTransaction();
}

void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
{
   if(id != CHARTEVENT_OBJECT_CLICK) return;
   if(sparam == g_btnPause)
   {
      g_engine.SetPause(!g_engine.st.led.pauseEntries);
      ObjectSetInteger(0, g_btnPause, OBJPROP_STATE, false);
   }
   else if(sparam == g_btnFlatten)
   {
      g_engine.EmergencyFlatten("OPERATOR_BUTTON");
      ObjectSetInteger(0, g_btnFlatten, OBJPROP_STATE, false);
   }
   RefreshDashboard();
}

// Custom optimisation criterion is deliberately neutral. Selection uses the logged research stages.
double OnTester() { return TesterStatistics(STAT_PROFIT); }
