// GenusLab Trade Pilot - shared types (plan v3.2).
// Everything under Core/ is written in a dialect valid as both MQL5 and C++,
// so the same source runs in MT5 and in the native fixture build.
// Dialect rules: no pointers, no dynamic arrays or array parameters, all times
// are i64 epoch seconds, numbers are converted to text explicitly.
#ifndef TP_TYPES_MQH
#define TP_TYPES_MQH

#ifndef TP_NATIVE
#define i64 long
#endif

#define TP_SOURCE_REVISION "3.2.0"
#define TP_EPS 0.000000001
#define TP_MAX_SYMBOLS 8
#define TP_MAX_POS 8
#define TP_MAX_INTENTS 8
#define TP_MAX_KEYS 32
#define TP_MAX_SEEN_DEALS 128
#define TP_SERIES_MAX 2400
#define TP_H1_REQUIRED 600
#define TP_M15_REQUIRED 200
#define TP_M15_WINDOW 400
#define TP_M15_SEC 900
#define TP_H1_SEC 3600
#define TP_DAY_SEC 86400
#define TP_MAX_CLOCK 128
#define TP_MAX_NEWS 8192

enum TP_Strategy { TP_PULLBACK_V1 = 0, TP_TREND_STRENGTH_V1 = 1, TP_LONDON_BREAK_V1 = 2,
                   TP_TREND_D1_V1 = 3, TP_TREND_D1_SLOW = 4 };   // 3 and 4: research version 4.0
enum TP_ExitMode { TP_FIXED_V1 = 0, TP_ADAPTIVE_V2 = 1, TP_PARTIAL_TRAIL_V1 = 2, TP_CHANDELIER_V1 = 3 };
enum TP_EngineState { TP_ST_BOOTSTRAP, TP_ST_READY, TP_ST_ENTRY_PENDING, TP_ST_OPEN, TP_ST_DAILY_LOCK,
                      TP_ST_OVERALL_LOCK, TP_ST_FAULT_LOCK, TP_ST_FLATTEN_PENDING };
enum TP_SendClass { TP_SEND_OK, TP_SEND_UNKNOWN, TP_SEND_REJECT, TP_SEND_MARKET_CLOSED, TP_SEND_ILLEGAL_STOP };
enum TP_DealKind { TP_DEAL_TRADE_IN, TP_DEAL_TRADE_OUT, TP_DEAL_BALANCE, TP_DEAL_OTHER };
enum TP_AuditChannel { TP_AUDIT_DECISION = 0, TP_AUDIT_TRADE = 1, TP_AUDIT_EVENT = 2 };
enum TP_ExitReason { TP_X_NONE, TP_X_BROKER, TP_X_STRUCTURAL, TP_X_CROSSED_STOP, TP_X_PARTIAL_UNAVAILABLE,
                     TP_X_FLATTEN, TP_X_UNSAFE };

// Reasons a decision did not (or did) become an entry. Logged for every signal.
enum TP_Reason {
   TP_R_OK = 0, TP_R_NO_SIGNAL, TP_R_DATA_MISSING, TP_R_DATA_STALE, TP_R_BAD_INDICATOR, TP_R_CLOCK_UNCERTAIN,
   TP_R_WEEKEND, TP_R_OUTSIDE_WINDOW, TP_R_LATE_FOR_BAR, TP_R_QUOTE_STALE, TP_R_QUOTE_MISSING, TP_R_SPREAD,
   TP_R_COST_UNKNOWN, TP_R_COST_CAP, TP_R_ATR_SPIKE, TP_R_NEWS_UNKNOWN, TP_R_NEWS_BLOCK, TP_R_DRIFT, TP_R_COOLDOWN,
   TP_R_CONF_RANGE, TP_R_VOL_LOW, TP_R_VOL_DATA, TP_R_D_BOUNDS, TP_R_STOP_ILLEGAL, TP_R_MAX_ENTRIES,
   TP_R_MAX_POSITIONS, TP_R_MAX_OPEN_RISK, TP_R_USD_EXPOSURE, TP_R_BUDGET, TP_R_MIN_VOLUME, TP_R_ORDER_CHECK,
   TP_R_LOCKED, TP_R_PAUSED, TP_R_EXPOSURE, TP_R_DUPLICATE, TP_R_DAY_UNVERIFIED, TP_R_DISCONNECTED, TP_R_SEND_REJECT
};

string TP_ReasonName(int r)
{
   switch(r)
   {
      case TP_R_OK: return "OK";
      case TP_R_NO_SIGNAL: return "NO_SIGNAL";
      case TP_R_DATA_MISSING: return "DATA_MISSING";
      case TP_R_DATA_STALE: return "DATA_STALE";
      case TP_R_BAD_INDICATOR: return "BAD_INDICATOR";
      case TP_R_CLOCK_UNCERTAIN: return "CLOCK_UNCERTAIN";
      case TP_R_WEEKEND: return "WEEKEND";
      case TP_R_OUTSIDE_WINDOW: return "OUTSIDE_WINDOW";
      case TP_R_LATE_FOR_BAR: return "LATE_FOR_BAR";
      case TP_R_QUOTE_STALE: return "QUOTE_STALE";
      case TP_R_QUOTE_MISSING: return "QUOTE_MISSING";
      case TP_R_SPREAD: return "SPREAD";
      case TP_R_COST_UNKNOWN: return "COST_UNKNOWN";
      case TP_R_COST_CAP: return "COST_CAP";
      case TP_R_ATR_SPIKE: return "ATR_SPIKE";
      case TP_R_NEWS_UNKNOWN: return "NEWS_UNKNOWN";
      case TP_R_NEWS_BLOCK: return "NEWS_BLOCK";
      case TP_R_DRIFT: return "DRIFT";
      case TP_R_COOLDOWN: return "COOLDOWN";
      case TP_R_CONF_RANGE: return "CONF_RANGE";
      case TP_R_VOL_LOW: return "VOL_LOW";
      case TP_R_VOL_DATA: return "VOL_DATA";
      case TP_R_D_BOUNDS: return "D_BOUNDS";
      case TP_R_STOP_ILLEGAL: return "STOP_ILLEGAL";
      case TP_R_MAX_ENTRIES: return "MAX_ENTRIES";
      case TP_R_MAX_POSITIONS: return "MAX_POSITIONS";
      case TP_R_MAX_OPEN_RISK: return "MAX_OPEN_RISK";
      case TP_R_USD_EXPOSURE: return "USD_EXPOSURE";
      case TP_R_BUDGET: return "BUDGET";
      case TP_R_MIN_VOLUME: return "MIN_VOLUME";
      case TP_R_ORDER_CHECK: return "ORDER_CHECK";
      case TP_R_LOCKED: return "LOCKED";
      case TP_R_PAUSED: return "PAUSED";
      case TP_R_EXPOSURE: return "EXPOSURE";
      case TP_R_DUPLICATE: return "DUPLICATE";
      case TP_R_DAY_UNVERIFIED: return "DAY_UNVERIFIED";
      case TP_R_DISCONNECTED: return "DISCONNECTED";
      case TP_R_SEND_REJECT: return "SEND_REJECT";
   }
   return "UNKNOWN";
}

string TP_StrategyName(int s)
{
   if(s == TP_PULLBACK_V1) return "PULLBACK_V1";
   if(s == TP_TREND_STRENGTH_V1) return "TREND_STRENGTH_V1";
   if(s == TP_LONDON_BREAK_V1) return "LONDON_BREAK_V1";
   if(s == TP_TREND_D1_V1) return "TREND_D1_V1";
   if(s == TP_TREND_D1_SLOW) return "TREND_D1_SLOW";
   return "UNKNOWN";
}

string TP_ExitModeName(int m)
{
   if(m == TP_FIXED_V1) return "FIXED_V1";
   if(m == TP_ADAPTIVE_V2) return "ADAPTIVE_V2";
   if(m == TP_PARTIAL_TRAIL_V1) return "PARTIAL_TRAIL_V1";
   if(m == TP_CHANDELIER_V1) return "CHANDELIER_V1";
   return "UNKNOWN";
}

string TP_I(i64 v) { return IntegerToString(v); }
string TP_D(double v, int digits) { return DoubleToString(v, digits); }
string TP_B(bool v) { return v ? "1" : "0"; }
bool   TP_LE(double a, double b) { return a <= b + TP_EPS; }
bool   TP_GE(double a, double b) { return a >= b - TP_EPS; }

// All numeric thresholds are the plan's initial design choices, not optimised values.
struct TP_Config
{
   int    phase;
   int    nSymbols;
   string canon[TP_MAX_SYMBOLS];       // canonical name, e.g. EURUSD (broker suffix handled by the host)
   double commPerLot[TP_MAX_SYMBOLS];  // round-trip commission+fees per lot, account currency
   bool   commKnown[TP_MAX_SYMBOLS];
   double slipPrice[TP_MAX_SYMBOLS];   // adverse-slippage allowance, price units
   bool   slipKnown[TP_MAX_SYMBOLS];
   int    nStrategies;
   int    strategies[3];               // registration order is the priority order
   int    exitMode;
   bool   volConf;
   double riskFraction;
   double maxCostFraction;
   double spreadPipsMax;               // Phase 1 fixed limit (pip = 0.0001)
   double spreadMedianMult;            // Phase 2 per-symbol limit
   int    entryStartSec;
   int    entryCutoffSec;
   int    flattenSec;
   double dailyLossFrac;
   double overallLossFrac;
   bool   profitEnabled;
   double profitFrac;
   int    maxConsecLosses;
   int    maxEntriesDay;
   int    maxOpenPositions;
   double maxOpenRiskFrac;
   int    maxSameUsd;
   int    quoteMaxAgeSec;
   int    newsWindowSec;
   int    entryWindowSec;
   double driftAtr;
   double volMult;
   int    volDays;
   int    volMinSamples;
   int    londonMinAsianBars;
   // Research version 4.0 (TREND_D1_V1). Defaults keep version 3.2 behaviour unchanged.
   bool   holdOvernight;       // no 16:00 session flatten
   bool   dailyLockFlatten;    // decision D1: false = daily locks block entries only
   bool   minLotOverallLock;   // decision D2: allowance below the minimum lot latches OVERALL_LOCK
   double overrunTol;          // decision D5: tolerated overrun of the planned budget (0.05 = 5%)
   int    d1Lookback;
   double d1AtrMult;
   int    d1EntryStartHour;    // server hours, start inclusive, end exclusive
   int    d1EntryEndHour;
   int    d1MinBars;
   long   magic;

   TP_Config()
   {
      phase = 1; nSymbols = 1;
      for(int i = 0; i < TP_MAX_SYMBOLS; i++)
      { canon[i] = ""; commPerLot[i] = 0; commKnown[i] = false; slipPrice[i] = 0; slipKnown[i] = false; }
      canon[0] = "EURUSD";
      nStrategies = 1; strategies[0] = TP_PULLBACK_V1; strategies[1] = -1; strategies[2] = -1;
      exitMode = TP_ADAPTIVE_V2; volConf = false;
      riskFraction = 0.0025; maxCostFraction = 0.10; spreadPipsMax = 1.5; spreadMedianMult = 1.5;
      entryStartSec = 7 * 3600; entryCutoffSec = 13 * 3600; flattenSec = 16 * 3600;
      dailyLossFrac = 0.01; overallLossFrac = 0.05; profitEnabled = false; profitFrac = 0.05;
      maxConsecLosses = 3; maxEntriesDay = 10; maxOpenPositions = 3; maxOpenRiskFrac = 0.0075; maxSameUsd = 2;
      quoteMaxAgeSec = 5; newsWindowSec = 1800; entryWindowSec = 30; driftAtr = 0.1;
      volMult = 1.2; volDays = 20; volMinSamples = 15; londonMinAsianBars = 24;
      holdOvernight = false; dailyLockFlatten = true; minLotOverallLock = false; overrunTol = 0;
      d1Lookback = 50; d1AtrMult = 3.0; d1EntryStartHour = 2; d1EntryEndHour = 6; d1MinBars = 260;
      magic = 32026110;
   }
};

struct TP_Bar
{
   i64    t;           // open time, broker server clock
   double o, h, l, c;  // Bid OHLC
   double tv;          // tick volume
   double spreadPts;
};

struct TP_BarSeries
{
   TP_Bar b[TP_SERIES_MAX];
   int    n;
   TP_BarSeries() { n = 0; }
};

struct TP_Line
{
   double v[TP_SERIES_MAX];
   int    n;
   TP_Line() { n = 0; }
};

struct TP_Quote
{
   double bid, ask;
   i64    time;
   bool   ok;
   TP_Quote() { bid = 0; ask = 0; time = 0; ok = false; }
};

struct TP_SymbolSpec
{
   bool   ok;
   double tick, point, volMin, volMax, volStep;
   int    stopsLevelPts, freezeLevelPts;
   bool   slTpWithEntry;
   TP_SymbolSpec()
   { ok = false; tick = 0; point = 0; volMin = 0; volMax = 0; volStep = 0; stopsLevelPts = 0; freezeLevelPts = 0; slTpWithEntry = false; }
};

struct TP_BrokerPos
{
   ulong  ticket;       // also the position id
   int    sym;          // index in cfg, -1 when not one of ours
   long   magic;
   bool   isBuy;
   double volume, priceOpen, sl, tp;
   i64    timeOpen;
};

struct TP_Deal
{
   ulong  ticket;
   ulong  positionId;
   int    sym;
   long   magic;
   int    kind;
   bool   byClient;   // manual close from a terminal
   bool   isBuy;
   double volume, price, amount;  // amount = profit+commission+swap+fee (or the balance amount)
   i64    time;
};

struct TP_EntryRequest
{
   int    sym;
   bool   isBuy;
   double volume, price, sl, tp, deviationPrice;
   string comment;
};

struct TP_SendResult
{
   int    cls;
   int    retcode;
   ulong  order;
   TP_SendResult() { cls = TP_SEND_REJECT; retcode = 0; order = 0; }
};

// Durable record of an open position. P0, S0, D0 and L0/H0 freeze at the fill.
struct TP_ManagedPos
{
   bool   active;
   ulong  ticket;
   int    sym, strat, exitMode;
   bool   isBuy;
   double volume, maxVolume, plannedVolume;
   double P0, S0, D0, levelLH;       // levelLH = stored L0 (buy) or H0 (sell), never moves
   double target, curSL, curTP;
   bool   protLatch;                 // +1.5R reached; survives restart
   int    partialState;              // 0 none, 1 requested, 2 confirmed
   double partialVol;
   double stopIntent;                // tightest stop the rules want, 0 when none
   bool   modPending;
   double modSL;
   i64    modTime;
   int    modFails;
   bool   closeReq;
   i64    closeTime;
   int    exitReason;
   double estRisk, plannedBudget;
   double netPnl, dealIn, dealOut;
   i64    openTime, lastExitTime, lastBar, missingSince, lastDayBar;
   bool   verified;
   string key;

   TP_ManagedPos() { Clear(); }
   void Clear()
   {
      active = false; ticket = 0; sym = -1; strat = 0; exitMode = 0; isBuy = false;
      volume = 0; maxVolume = 0; plannedVolume = 0; P0 = 0; S0 = 0; D0 = 0; levelLH = 0; target = 0; curSL = 0; curTP = 0;
      protLatch = false; partialState = 0; partialVol = 0; stopIntent = 0; modPending = false; modSL = 0; modTime = 0;
      modFails = 0; closeReq = false; closeTime = 0; exitReason = TP_X_NONE; estRisk = 0; plannedBudget = 0;
      netPnl = 0; dealIn = 0; dealOut = 0; openTime = 0; lastExitTime = 0; lastBar = 0; missingSince = 0; lastDayBar = 0; verified = false; key = "";
   }
};

// Persisted before submission. A timeout means "unknown", not "rejected".
struct TP_Intent
{
   bool   active;
   bool   unknownOutcome;
   string key;
   int    sym, strat;
   bool   isBuy;
   double levelLH, S0, volume, budget;
   i64    sentTime;
   TP_Intent() { Clear(); }
   void Clear()
   {
      active = false; unknownOutcome = false; key = ""; sym = -1; strat = 0; isBuy = false;
      levelLH = 0; S0 = 0; volume = 0; budget = 0; sentTime = 0;
   }
};

struct TP_Ledger
{
   bool   activated;
   i64    activationTime;
   double startEquity;
   i64    dayKey;       // server midnight of the current trading day
   bool   dayValid;     // false: baseline cannot be proven, entries blocked until verified midnight
   double E0, Fday;     // daily baseline and signed net deposits since midnight
   double F, H;         // cumulative net deposits, high-water mark of adjusted equity
   int    consecLosses, entriesToday;
   bool   lockDaily, lockOverall, lockFault, lockEmergency, lockFaultFlatten;
   string reasonDaily, reasonOverall, reasonFault, reasonEmergency;
   i64    sessionLockUtcDay;
   bool   flattenPending;
   bool   pauseEntries;
   string lastReviewNote;
   TP_Ledger()
   {
      activated = false; activationTime = 0; startEquity = 0; dayKey = 0; dayValid = false; E0 = 0; Fday = 0; F = 0; H = 0;
      consecLosses = 0; entriesToday = 0; lockDaily = false; lockOverall = false; lockFault = false; lockEmergency = false;
      lockFaultFlatten = false; reasonDaily = ""; reasonOverall = ""; reasonFault = ""; reasonEmergency = "";
      sessionLockUtcDay = -1; flattenPending = false; pauseEntries = false; lastReviewNote = "";
   }
};

#endif
