// SignalEngine: PULLBACK_V1, TREND_STRENGTH_V1, LONDON_BREAK_V1, VOLCONF_V1, entry filters, stop geometry.
// Deterministic and free of any order connection.
#ifndef TP_SIGNALENGINE_MQH
#define TP_SIGNALENGINE_MQH
#include "Types.mqh"
#include "MarketDataClock.mqh"

struct TP_Market
{
   TP_BarSeries h1, m15;
   TP_Line ema20, atr14, ema50h, ema200h, atr14h;
   TP_BarSeries d1;
   TP_Line atrD1, ema200d1;
};

struct TP_Signal
{
   bool   valid;
   bool   isBuy;
   int    strat, reason, bar1Index;
   i64    decisionBar;
   double atr, close1, open1, high1, low1, ema20, h1Close, ema50, ema200, h1Atr;
   TP_Signal()
   {
      valid = false; isBuy = false; strat = 0; reason = TP_R_NO_SIGNAL; bar1Index = -1; decisionBar = 0;
      atr = 0; close1 = 0; open1 = 0; high1 = 0; low1 = 0; ema20 = 0; h1Close = 0; ema50 = 0; ema200 = 0; h1Atr = 0;
   }
};

// Drops anything not closed at the decision bar and computes indicators on a fixed window.
void TP_BuildMarket(TP_Market &m, i64 decisionBar)
{
   TP_KeepClosed(m.h1, TP_H1_SEC, decisionBar);
   TP_KeepClosed(m.m15, TP_M15_SEC, decisionBar);
   int startH = (m.h1.n > TP_H1_REQUIRED) ? m.h1.n - TP_H1_REQUIRED : 0;
   int startM = (m.m15.n > TP_M15_WINDOW) ? m.m15.n - TP_M15_WINDOW : 0;
   TP_CalcEMA(m.h1, 50, startH, m.ema50h);
   TP_CalcEMA(m.h1, 200, startH, m.ema200h);
   TP_CalcATR(m.h1, 14, startH, m.atr14h);
   TP_CalcEMA(m.m15, 20, startM, m.ema20);
   TP_CalcATR(m.m15, 14, startM, m.atr14);
}

int TP_CheckMarketData(const TP_Market &m, i64 decisionBar)
{
   if(m.h1.n < TP_H1_REQUIRED || m.m15.n < TP_M15_REQUIRED) return TP_R_DATA_MISSING;
   if(m.m15.b[m.m15.n - 1].t != decisionBar - TP_M15_SEC) return TP_R_DATA_STALE;
   if(m.h1.b[m.h1.n - 1].t != TP_FloorBar(decisionBar, TP_H1_SEC) - TP_H1_SEC) return TP_R_DATA_STALE;
   return TP_R_OK;
}

// H1 direction and slope. +1 buy, -1 sell, 0 neither, -2 missing values.
int TP_H1Bias(const TP_Market &m)
{
   int n = m.h1.n;
   double c1 = m.h1.b[TP_Ix(n, 1)].c;
   double e200 = m.ema200h.v[TP_Ix(n, 1)];
   double e50 = m.ema50h.v[TP_Ix(n, 1)];
   double e50p = m.ema50h.v[TP_Ix(n, 4)];
   if(e200 <= 0 || e50 <= 0 || e50p <= 0) return -2;
   if(c1 > e200 && e50 > e200 && e50 > e50p) return 1;
   if(c1 < e200 && e50 < e200 && e50 < e50p) return -1;
   return 0;
}

void TP_FillSignalContext(const TP_Market &m, TP_Signal &s)
{
   int nm = m.m15.n, nh = m.h1.n;
   s.bar1Index = TP_Ix(nm, 1);
   s.atr = m.atr14.v[TP_Ix(nm, 1)];
   s.close1 = m.m15.b[TP_Ix(nm, 1)].c;
   s.open1 = m.m15.b[TP_Ix(nm, 1)].o;
   s.high1 = m.m15.b[TP_Ix(nm, 1)].h;
   s.low1 = m.m15.b[TP_Ix(nm, 1)].l;
   s.ema20 = m.ema20.v[TP_Ix(nm, 1)];
   s.h1Close = m.h1.b[TP_Ix(nh, 1)].c;
   s.ema50 = m.ema50h.v[TP_Ix(nh, 1)];
   s.ema200 = m.ema200h.v[TP_Ix(nh, 1)];
   s.h1Atr = m.atr14h.v[TP_Ix(nh, 1)];
}

// PULLBACK_V1. A bias of +1/-1 is required and supplied by the caller.
void TP_EvalPullback(const TP_Market &m, int bias, TP_Signal &s)
{
   int n = m.m15.n;
   bool touched = false;
   for(int j = 2; j <= 4; j++)
   {
      double e = m.ema20.v[TP_Ix(n, j)];
      if(e <= 0) { s.reason = TP_R_BAD_INDICATOR; return; }
      if(m.m15.b[TP_Ix(n, j)].l <= e && e <= m.m15.b[TP_Ix(n, j)].h) touched = true;
   }
   if(!touched) { s.reason = TP_R_NO_SIGNAL; return; }
   if(s.ema20 <= 0) { s.reason = TP_R_BAD_INDICATOR; return; }
   double hi2 = m.m15.b[TP_Ix(n, 2)].h;
   double lo2 = m.m15.b[TP_Ix(n, 2)].l;
   bool confirmed = false;
   if(bias > 0) confirmed = (s.close1 > s.ema20 && s.close1 > hi2 && s.close1 > s.open1);
   else confirmed = (s.close1 < s.ema20 && s.close1 < lo2 && s.close1 < s.open1);
   if(!confirmed) { s.reason = TP_R_NO_SIGNAL; return; }
   if(s.high1 - s.low1 > 2.0 * s.atr) { s.reason = TP_R_CONF_RANGE; return; }
   s.isBuy = (bias > 0);
   s.valid = true;
   s.reason = TP_R_OK;
}

// LONDON_BREAK_V1. Decision and range use UTC candle opens; only the first breakout counts.
void TP_EvalLondonBreak(const TP_Config &cfg, const TP_Market &m, const TP_Clock &clk, int bias, TP_Signal &s)
{
   int n = m.m15.n;
   i64 u1;
   if(!TP_ToUtc(clk, m.m15.b[TP_Ix(n, 1)].t, u1)) { s.reason = TP_R_CLOCK_UNCERTAIN; return; }
   int sec1 = TP_SecOfDay(u1);
   if(sec1 < 7 * 3600 || sec1 >= 10 * 3600) { s.reason = TP_R_NO_SIGNAL; return; }
   i64 day = TP_UtcDay(u1);
   double rangeHi = -1, rangeLo = -1;
   int asian = 0;
   bool priorUp = false, priorDown = false;
   int firstBreak = -1;
   // Walk back over today's candles, then scan the post-07:00 ones forward.
   for(int i = TP_Ix(n, 1); i >= 0; i--)
   {
      i64 u;
      if(!TP_ToUtc(clk, m.m15.b[i].t, u)) { s.reason = TP_R_CLOCK_UNCERTAIN; return; }
      if(TP_UtcDay(u) != day) break;
      if(TP_SecOfDay(u) < 7 * 3600)
      {
         if(asian == 0 || m.m15.b[i].h > rangeHi) rangeHi = m.m15.b[i].h;
         if(asian == 0 || m.m15.b[i].l < rangeLo) rangeLo = m.m15.b[i].l;
         asian++;
      }
      else if(i != TP_Ix(n, 1)) firstBreak = i;
   }
   if(asian < cfg.londonMinAsianBars) { s.reason = TP_R_DATA_MISSING; return; }
   if(firstBreak >= 0)
      for(int i = firstBreak; i < TP_Ix(n, 1); i++)
      {
         if(m.m15.b[i].c > rangeHi) priorUp = true;
         if(m.m15.b[i].c < rangeLo) priorDown = true;
      }
   double w = rangeHi - rangeLo;
   if(w < 1.5 * s.atr || w > 6.0 * s.atr) { s.reason = TP_R_NO_SIGNAL; return; }
   if(bias > 0 && s.close1 > rangeHi && !priorUp) { s.isBuy = true; s.valid = true; s.reason = TP_R_OK; return; }
   if(bias < 0 && s.close1 < rangeLo && !priorDown) { s.isBuy = false; s.valid = true; s.reason = TP_R_OK; return; }
   s.reason = TP_R_NO_SIGNAL;
}

// Evaluates one registered strategy on already built market data.
void TP_EvalSignal(const TP_Config &cfg, const TP_Market &m, const TP_Clock &clk, int strat, i64 decisionBar, TP_Signal &s)
{
   s.valid = false;
   s.strat = strat;
   s.decisionBar = decisionBar;
   s.reason = TP_CheckMarketData(m, decisionBar);
   if(s.reason != TP_R_OK) return;
   TP_FillSignalContext(m, s);
   s.reason = TP_R_NO_SIGNAL;
   if(s.atr <= 0) { s.reason = TP_R_BAD_INDICATOR; return; }
   int bias = TP_H1Bias(m);
   if(bias == -2) { s.reason = TP_R_BAD_INDICATOR; return; }
   if(bias == 0) return;
   if(strat == TP_LONDON_BREAK_V1) { TP_EvalLondonBreak(cfg, m, clk, bias, s); return; }
   if(strat == TP_TREND_STRENGTH_V1)
   {
      if(s.h1Atr <= 0) { s.reason = TP_R_BAD_INDICATOR; return; }
      double sep = (bias > 0) ? (s.ema50 - s.ema200) : (s.ema200 - s.ema50);
      if(sep < s.h1Atr) return;
   }
   TP_EvalPullback(m, bias, s);
}

// ---------- entry filters ----------
int TP_CheckWindow(const TP_Config &cfg, i64 decisionUtc)
{
   if(!TP_IsWeekday(decisionUtc)) return TP_R_WEEKEND;
   int sec = TP_SecOfDay(decisionUtc);
   if(sec < cfg.entryStartSec || sec >= cfg.entryCutoffSec) return TP_R_OUTSIDE_WINDOW;
   return TP_R_OK;
}

int TP_CheckAtrSpike(const TP_Line &atr, double atr1)
{
   double med;
   if(!TP_AtrBaseline(atr, med)) return TP_R_BAD_INDICATOR;
   if(atr1 > 2.0 * med) return TP_R_ATR_SPIKE;
   return TP_R_OK;
}

// One complete M15 candle that opens after the exit must finish before another entry.
bool TP_CooldownClear(i64 lastExit, i64 decisionBar)
{
   if(lastExit <= 0) return true;
   i64 firstOpenAfter = TP_FloorBar(lastExit, TP_M15_SEC) + TP_M15_SEC;
   return decisionBar >= firstOpenAfter + TP_M15_SEC;
}

bool TP_DriftOk(bool isBuy, double ask, double bid, double close1, double atr, double driftAtr)
{
   double adverse = isBuy ? (ask - close1) : (close1 - bid);
   return TP_LE(adverse, driftAtr * atr);
}

// All-in round trip: spread + commission in price units + slippage allowance, at most maxFrac of D.
bool TP_CostOk(double spread, double commPrice, double slip, double D, double maxFrac)
{
   return TP_LE(spread + commPrice + slip, maxFrac * D);
}

// ---------- stop geometry ----------
struct TP_Geometry
{
   double levelLH, S0, D, target;
   int    reason;
   TP_Geometry() { levelLH = 0; S0 = 0; D = 0; target = 0; reason = TP_R_OK; }
};

// Target multiple: 2R for FIXED and ADAPTIVE; 4R catastrophe cap for PARTIAL_TRAIL.
double TP_TargetR(int exitMode)
{
   if(exitMode == TP_CHANDELIER_V1) return 20.0;   // catastrophe cap only; the trailing stop does the exiting
   return (exitMode == TP_PARTIAL_TRAIL_V1) ? 4.0 : 2.0;
}

double TP_TargetPrice(bool isBuy, double entry, double D, double r, double tick)
{
   return isBuy ? TP_RoundUp(entry + r * D, tick) : TP_RoundDown(entry - r * D, tick);
}

void TP_CalcGeometry(const TP_BarSeries &m15, bool isBuy, double atr, double entry, const TP_SymbolSpec &sp, int exitMode, TP_Geometry &g)
{
   int n = m15.n;
   if(isBuy)
   {
      double lo = m15.b[TP_Ix(n, 1)].l;
      for(int j = 2; j <= 4; j++) lo = MathMin(lo, m15.b[TP_Ix(n, j)].l);
      g.levelLH = lo;
      g.S0 = TP_RoundDown(lo - 0.2 * atr, sp.tick);
   }
   else
   {
      double hi = m15.b[TP_Ix(n, 1)].h;
      for(int j = 2; j <= 4; j++) hi = MathMax(hi, m15.b[TP_Ix(n, j)].h);
      g.levelLH = hi;
      g.S0 = TP_RoundUp(hi + 0.2 * atr, sp.tick);
   }
   g.D = MathAbs(entry - g.S0);
   g.reason = TP_R_OK;
   bool wrongSide = isBuy ? (g.S0 >= entry) : (g.S0 <= entry);
   if(wrongSide || !TP_GE(g.D, atr) || !TP_LE(g.D, 2.5 * atr)) { g.reason = TP_R_D_BOUNDS; return; }
   // Broker-prohibited stops are rejected, never silently widened.
   if(g.D < sp.stopsLevelPts * sp.point) { g.reason = TP_R_STOP_ILLEGAL; return; }
   g.target = TP_TargetPrice(isBuy, entry, g.D, TP_TargetR(exitMode), sp.tick);
}


// ================= Research version 4.0: TREND_D1_V1 and TREND_D1_SLOW =================
bool   TP_IsD1Strategy(int s) { return (s == TP_TREND_D1_V1 || s == TP_TREND_D1_SLOW); }
int    TP_D1Lookback(const TP_Config &c, int s) { return (s == TP_TREND_D1_SLOW) ? 100 : c.d1Lookback; }
double TP_D1AtrMult(const TP_Config &c, int s) { return (s == TP_TREND_D1_SLOW) ? 4.0 : c.d1AtrMult; }

// Keeps only D1 bars closed at 'now' and computes ATR20 (Wilder) and EMA200 on a fixed 400-bar window.
void TP_BuildMarketD1(TP_Market &m, i64 now)
{
   TP_KeepClosed(m.d1, TP_DAY_SEC, now);
   int start = (m.d1.n > 400) ? m.d1.n - 400 : 0;
   TP_CalcATR(m.d1, 20, start, m.atrD1);
   TP_CalcEMA(m.d1, 200, start, m.ema200d1);
}

// Long: Close[1] > highest High of bars 2..L+1 and Close[1] > EMA200[1]. Short mirrors. Strict inequalities.
void TP_EvalTrendD1(const TP_Config &cfg, const TP_Market &m, int strat, i64 now, TP_Signal &s)
{
   s.valid = false;
   s.strat = strat;
   s.reason = TP_R_NO_SIGNAL;
   int L = TP_D1Lookback(cfg, strat);
   int n = m.d1.n;
   if(n < cfg.d1MinBars || n < L + 2) { s.reason = TP_R_DATA_MISSING; return; }
   // A weekend leaves at most three calendar days between the last close and now.
   if(now - (m.d1.b[n - 1].t + TP_DAY_SEC) > 4 * TP_DAY_SEC) { s.reason = TP_R_DATA_STALE; return; }
   s.close1 = m.d1.b[n - 1].c;
   s.open1 = m.d1.b[n - 1].o;
   s.atr = m.atrD1.v[n - 1];
   s.ema200 = m.ema200d1.v[n - 1];
   if(s.atr <= 0 || s.ema200 <= 0) { s.reason = TP_R_BAD_INDICATOR; return; }
   double hh = m.d1.b[n - 2].h, ll = m.d1.b[n - 2].l;
   for(int j = 2; j <= L + 1; j++)
   {
      hh = MathMax(hh, m.d1.b[n - j].h);
      ll = MathMin(ll, m.d1.b[n - j].l);
   }
   s.high1 = hh;   // logged in the decision audit as the breakout levels
   s.low1 = ll;
   if(s.close1 > hh && s.close1 > s.ema200) { s.isBuy = true; s.valid = true; s.reason = TP_R_OK; return; }
   if(s.close1 < ll && s.close1 < s.ema200) { s.isBuy = false; s.valid = true; s.reason = TP_R_OK; return; }
}

// Initial stop at mult x ATR20, rounded so risk is never understated. 20R catastrophe cap as the broker TP.
void TP_CalcGeometryTrend(bool isBuy, double atr, double mult, double entry, const TP_SymbolSpec &sp, TP_Geometry &g)
{
   g.S0 = isBuy ? TP_RoundDown(entry - mult * atr, sp.tick) : TP_RoundUp(entry + mult * atr, sp.tick);
   g.levelLH = g.S0;
   g.D = MathAbs(entry - g.S0);
   g.reason = TP_R_OK;
   if(atr <= 0 || g.D <= 0) { g.reason = TP_R_BAD_INDICATOR; return; }
   if(g.D < sp.stopsLevelPts * sp.point) { g.reason = TP_R_STOP_ILLEGAL; return; }
   g.target = TP_TargetPrice(isBuy, entry, g.D, TP_TargetR(TP_CHANDELIER_V1), sp.tick);
}

#endif
