// Critical acceptance fixtures from section 7 of the plan, plus a synthetic-market soak of the engine.
// Synthetic results test software behaviour only. They say nothing about profitability.
#ifndef TP_FIXTURES_MQH
#define TP_FIXTURES_MQH
#include "FakeHost.mqh"
#include "../Core/ExecutionEngine.mqh"

int    FX_pass = 0, FX_fail = 0;
TP_Engine g_eng;
TP_Market g_m;
TP_BarSeries g_tmp;

void FX_Check(bool ok, string name)
{
   if(ok) FX_pass++;
   else { FX_fail++; TP_Print("  FAIL: " + name); }
}
void FX_Near(double a, double b, double tol, string name)
{
   FX_Check(MathAbs(a - b) <= tol, name + " (got " + TP_D(a, 8) + ", want " + TP_D(b, 8) + ")");
}
void FX_Section(string s) { TP_Print("[" + s + "]"); }

// Wed 4 Mar 2026, 08:00 UTC, broker at UTC+2.
int  FX_OFFSET = 7200;
i64  FX_Utc(int hh, int mm) { return TP_Epoch(2026, 3, 4, hh, mm, 0); }
i64  FX_Server(int hh, int mm) { return FX_Utc(hh, mm) + FX_OFFSET; }
double FX_Unit(int s)
{
   if(g_eng.cfg.canon[s] == "USDJPY") return 0.01;
   if(g_eng.cfg.canon[s] == "XAUUSD") return 0.1;
   return 0.0001;
}
double FX_Pivot(int s)
{
   if(g_eng.cfg.canon[s] == "USDJPY") return 150.0;
   if(g_eng.cfg.canon[s] == "XAUUSD") return 2000.0;
   if(g_eng.cfg.canon[s] == "GBPUSD") return 1.25;
   if(g_eng.cfg.canon[s] == "USDCHF") return 0.9;
   if(g_eng.cfg.canon[s] == "AUDUSD") return 0.65;
   if(g_eng.cfg.canon[s] == "USDCAD") return 1.35;
   if(g_eng.cfg.canon[s] == "NZDUSD") return 0.6;
   return 1.1;
}

void FX_ConfigSymbol(int s, string canon, double comm, double slip)
{
   g_eng.cfg.canon[s] = canon;
   g_eng.cfg.commPerLot[s] = comm; g_eng.cfg.commKnown[s] = true;
   g_eng.cfg.slipPrice[s] = slip; g_eng.cfg.slipKnown[s] = true;
   if(canon == "USDJPY") { FH_spec[s].tick = 0.001; FH_spec[s].point = 0.001; FH_contract[s] = 100000; FH_quoteJpy[s] = true; }
   if(canon == "XAUUSD") { FH_spec[s].tick = 0.01; FH_spec[s].point = 0.01; FH_contract[s] = 100; }
}

void FX_StandardClockAndNews()
{
   TP_Clock blank;
   g_eng.clk = blank;
   TP_ClockAdd(g_eng.clk, TP_Epoch(2020, 1, 1, 0, 0, 0), FX_OFFSET);
   g_eng.clk.validUntil = TP_Epoch(2030, 1, 1, 0, 0, 0);
   TP_NewsClear(g_eng.news);
   g_eng.news.coverFromUtc = TP_Epoch(2020, 1, 1, 0, 0, 0);
   g_eng.news.coverToUtc = TP_Epoch(2030, 1, 1, 0, 0, 0);
   g_eng.news.maxAgeSec = 0;
}

void FX_Reset(int phase, int exitMode)
{
   FH_Reset();
   TP_Config fresh;
   g_eng.cfg = fresh;
   g_eng.ResetMemory();
   g_eng.cfg.phase = phase;
   g_eng.cfg.exitMode = exitMode;
   if(phase >= 2)
   {
      g_eng.cfg.nSymbols = 4;
      FX_ConfigSymbol(0, "EURUSD", 5, 0.00001);
      FX_ConfigSymbol(1, "GBPUSD", 5, 0.00001);
      FX_ConfigSymbol(2, "USDJPY", 5, 0.001);
      FX_ConfigSymbol(3, "XAUUSD", 5, 0.01);
   }
   else
   {
      g_eng.cfg.nSymbols = 1;
      FX_ConfigSymbol(0, "EURUSD", 5, 0.00001);
   }
   FX_StandardClockAndNews();
}

// Builds a clean setup that yields PULLBACK_V1 at decisionBar. isBuy=false mirrors every price.
// Flat bars have range 10 units, so ATR14 = 10 units and EMA20 sits on the pivot.
double FX_Mirror(double v, double pivot, bool isBuy) { return isBuy ? v : 2.0 * pivot - v; }

void FX_SetBar(TP_Bar &b, i64 t, double o, double h, double l, double c, double pivot, bool isBuy, double tv, double spreadPts)
{
   b.t = t;
   b.o = FX_Mirror(o, pivot, isBuy);
   b.c = FX_Mirror(c, pivot, isBuy);
   b.h = isBuy ? h : FX_Mirror(l, pivot, isBuy);
   b.l = isBuy ? l : FX_Mirror(h, pivot, isBuy);
   b.tv = tv;
   b.spreadPts = spreadPts;
}

void FX_BuildSetup(int s, bool isBuy, i64 decisionBar)
{
   double u = FX_Unit(s);
   double p = FX_Pivot(s);
   double spreadPts = 0.5 * u / FH_spec[s].point;
   // M15, newest last, skipping UTC weekends so 2380 bars span 24+ weekdays.
   int want = 2380;
   FH_m15[s].n = 0;
   i64 t = decisionBar - TP_M15_SEC;
   int count = 0;
   i64 tb[2400];
   while(count < want)
   {
      if(TP_IsWeekday(t - FX_OFFSET)) { tb[count] = t; count++; }
      t -= TP_M15_SEC;
   }
   for(int i = want - 1; i >= 1; i--)
   {
      FX_SetBar(FH_m15[s].b[FH_m15[s].n], tb[i], p, p + 5 * u, p - 5 * u, p, p, isBuy, 100, spreadPts);
      FH_m15[s].n++;
   }
   // Signal candle (bar 1): closes above High[2] and above its open.
   FX_SetBar(FH_m15[s].b[FH_m15[s].n], tb[0], p, p + 8 * u, p - 2 * u, p + 7 * u, p, isBuy, 130, spreadPts);
   FH_m15[s].n++;
   // H1 trend: steady rise into the decision, mirrored for sells.
   FH_h1[s].n = 0;
   int nh = 650;
   i64 h1Last = TP_FloorBar(decisionBar, TP_H1_SEC) - TP_H1_SEC;
   i64 hb[650];
   int hc = 0;
   i64 ht = h1Last;
   while(hc < nh)
   {
      if(TP_IsWeekday(ht - FX_OFFSET)) { hb[hc] = ht; hc++; }
      ht -= TP_H1_SEC;
   }
   for(int i = nh - 1; i >= 0; i--)
   {
      double c = p - i * u;
      FX_SetBar(FH_h1[s].b[FH_h1[s].n], hb[i], c, c + 3 * u, c - 3 * u, c, p, isBuy, 400, spreadPts);
      FH_h1[s].n++;
   }
}

// Quote just after the signal: within 0.1 ATR of the confirmation close.
void FX_SetEntryQuote(int s, bool isBuy)
{
   double u = FX_Unit(s);
   double p = FX_Pivot(s);
   FH_q[s].ok = true;
   FH_q[s].time = FH_now;
   if(isBuy) { FH_q[s].bid = p + 7.0 * u; FH_q[s].ask = p + 7.5 * u; }
   else { FH_q[s].ask = p - 7.0 * u; FH_q[s].bid = p - 7.5 * u; }
}

void FX_Quote(int s, double bid, double ask)
{
   FH_q[s].ok = true; FH_q[s].bid = bid; FH_q[s].ask = ask; FH_q[s].time = FH_now;
}

void FX_Cycle(int dt)
{
   FH_now += dt;
   for(int s = 0; s < TP_MAX_SYMBOLS; s++) FH_q[s].time = FH_now;
   FH_ApplyProtection();
   g_eng.Cycle();
}

// Boots before the decision bar so the day baseline is established, then runs the entry.
void FX_BootAt(i64 t)
{
   FH_now = t;
   for(int s = 0; s < g_eng.cfg.nSymbols; s++) { FH_q[s].ok = true; FH_q[s].time = t; }
   g_eng.Boot();
}

void FX_OpenSingle(int phase, int exitMode, bool isBuy, i64 decision)
{
   FX_Reset(phase, exitMode);
   FX_BuildSetup(0, isBuy, decision);
   FX_SetEntryQuote(0, isBuy);
   FX_BootAt(decision - 120);
   FX_SetEntryQuote(0, isBuy);
   FX_Cycle(0);              // prior bar: flat data, no signal
   FH_now = decision + 5;
   FX_SetEntryQuote(0, isBuy);
   FX_Cycle(0);              // sends
   FX_Cycle(1);              // reconciles the fill
}

void FX_Restart()
{
   g_eng.ResetMemory();
   g_eng.Boot();
}

// Appends a completed M15 bar with explicit values (decision bars in engine tests).
void FX_AddM15(int s, i64 t, double o, double h, double l, double c)
{
   TP_Bar b;
   b.t = t; b.o = o; b.h = h; b.l = l; b.c = c; b.tv = 100; b.spreadPts = 5;
   FH_m15[s].b[FH_m15[s].n] = b;
   FH_m15[s].n++;
}

int FX_BrokerCount() { return Host_PosCount(); }

// ---------- Signals ----------
void FX_PrepareMarket(int s, i64 decision)
{
   Host_CopyBars(s, TP_H1_SEC, TP_H1_REQUIRED + 2, g_m.h1);
   Host_CopyBars(s, TP_M15_SEC, TP_SERIES_MAX, g_m.m15);
   TP_BuildMarket(g_m, decision);
}

void FX_TestSignals()
{
   FX_Section("Signals");
   i64 dec = FX_Server(8, 0);
   TP_Signal sb, ss;
   FX_Reset(1, TP_FIXED_V1);
   FX_BuildSetup(0, true, dec);
   FX_PrepareMarket(0, dec);
   TP_EvalSignal(g_eng.cfg, g_m, g_eng.clk, TP_PULLBACK_V1, dec, sb);
   FX_Check(sb.valid && sb.isBuy, "buy setup signals");
   FX_Near(sb.atr, 10 * 0.0001, 0.000000001, "ATR14 Wilder on flat bars");
   TP_Geometry gb;
   TP_CalcGeometry(g_m.m15, true, sb.atr, 1.1 + 7.5 * 0.0001, FH_spec[0], TP_FIXED_V1, gb);
   FX_Reset(1, TP_FIXED_V1);
   FX_BuildSetup(0, false, dec);
   FX_PrepareMarket(0, dec);
   TP_EvalSignal(g_eng.cfg, g_m, g_eng.clk, TP_PULLBACK_V1, dec, ss);
   FX_Check(ss.valid && !ss.isBuy, "sell mirror signals");
   TP_Geometry gs;
   TP_CalcGeometry(g_m.m15, false, ss.atr, 1.1 - 7.5 * 0.0001, FH_spec[0], TP_FIXED_V1, gs);
   FX_Near(gb.D, gs.D, 0.00000002, "buy and sell D symmetric");
   FX_Near(gb.levelLH, 1.1 - 5 * 0.0001, 0.0000001, "buy L0 = lowest low of bars 1..4");
   FX_Near(gs.levelLH, 1.1 + 5 * 0.0001, 0.0000001, "sell H0 = highest high of bars 1..4");
   FX_Near(gb.S0, 1.1 - 7 * 0.0001, 0.0000001, "buy S0 = L0 - 0.2 ATR");
   FX_Near(gs.S0, 1.1 + 7 * 0.0001, 0.0000001, "sell S0 = H0 + 0.2 ATR");
   FX_Near(gb.target - (1.1 + 7.5 * 0.0001), 2.0 * gb.D, 0.00001, "2R target");

   // Strict equality: Close[1] == High[2] is not a confirmation.
   FX_Reset(1, TP_FIXED_V1);
   FX_BuildSetup(0, true, dec);
   FH_m15[0].b[FH_m15[0].n - 1].c = FH_m15[0].b[FH_m15[0].n - 2].h;
   FX_PrepareMarket(0, dec);
   TP_Signal se;
   TP_EvalSignal(g_eng.cfg, g_m, g_eng.clk, TP_PULLBACK_V1, dec, se);
   FX_Check(!se.valid, "Close[1] == High[2] does not confirm");

   // Confirmation range exactly 2 ATR passes; above it rejects.
   FX_Reset(1, TP_FIXED_V1);
   FX_BuildSetup(0, true, dec);
   FX_PrepareMarket(0, dec);
   FH_m15[0].b[FH_m15[0].n - 1].h = FH_m15[0].b[FH_m15[0].n - 1].l + 3.0 * g_m.atr14.v[g_m.m15.n - 1];
   FX_PrepareMarket(0, dec);
   TP_Signal sr;
   TP_EvalSignal(g_eng.cfg, g_m, g_eng.clk, TP_PULLBACK_V1, dec, sr);
   FX_Check(!sr.valid && sr.reason == TP_R_CONF_RANGE, "oversized confirmation candle rejected");

   // Forming-bar changes produce no entry: wild data in bar 0 changes nothing.
   FX_Reset(1, TP_FIXED_V1);
   FX_BuildSetup(0, true, dec);
   FX_PrepareMarket(0, dec);
   TP_Signal before;
   TP_EvalSignal(g_eng.cfg, g_m, g_eng.clk, TP_PULLBACK_V1, dec, before);
   FX_AddM15(0, dec, 1.0, 2.0, 0.5, 0.6);
   FH_m15[0].b[FH_m15[0].n - 1].tv = 999999;
   FX_PrepareMarket(0, dec);
   TP_Signal after;
   TP_EvalSignal(g_eng.cfg, g_m, g_eng.clk, TP_PULLBACK_V1, dec, after);
   FX_Check(after.valid == before.valid && after.close1 == before.close1 && after.atr == before.atr, "forming M15 bar ignored");

   // H1 alignment: a candle still open at the decision time must not be visible.
   FX_Reset(1, TP_FIXED_V1);
   i64 dec945 = FX_Server(7, 45);
   FX_BuildSetup(0, true, dec945);
   TP_Bar leak;
   leak.t = TP_FloorBar(dec945, TP_H1_SEC); leak.o = 5; leak.h = 5; leak.l = 5; leak.c = 5; leak.tv = 1; leak.spreadPts = 1;
   FH_h1[0].b[FH_h1[0].n] = leak; FH_h1[0].n++;
   FX_PrepareMarket(0, dec945);
   FX_Check(g_m.h1.b[g_m.h1.n - 1].t + TP_H1_SEC <= dec945 && g_m.h1.b[g_m.h1.n - 1].c < 2.0, "unfinished H1 candle excluded");

   // Missing and stale history.
   FX_Reset(1, TP_FIXED_V1);
   FX_BuildSetup(0, true, dec);
   FH_h1[0].n = 500;
   FX_PrepareMarket(0, dec);
   TP_Signal sm;
   TP_EvalSignal(g_eng.cfg, g_m, g_eng.clk, TP_PULLBACK_V1, dec, sm);
   FX_Check(!sm.valid && sm.reason == TP_R_DATA_MISSING, "under 600 H1 candles blocks");
   FX_Reset(1, TP_FIXED_V1);
   FX_BuildSetup(0, true, dec);
   FX_PrepareMarket(0, dec + TP_M15_SEC);
   TP_Signal sst;
   TP_EvalSignal(g_eng.cfg, g_m, g_eng.clk, TP_PULLBACK_V1, dec + TP_M15_SEC, sst);
   FX_Check(!sst.valid && sst.reason == TP_R_DATA_STALE, "missing latest M15 candle blocks");

   // Window: 12:45 may enter, 13:00 may not, 07:00 inclusive, 06:45 not, weekend not.
   FX_Check(TP_CheckWindow(g_eng.cfg, FX_Utc(12, 45)) == TP_R_OK, "12:45 UTC allowed");
   FX_Check(TP_CheckWindow(g_eng.cfg, FX_Utc(13, 0)) == TP_R_OUTSIDE_WINDOW, "13:00 UTC rejected");
   FX_Check(TP_CheckWindow(g_eng.cfg, FX_Utc(7, 0)) == TP_R_OK, "07:00 UTC allowed");
   FX_Check(TP_CheckWindow(g_eng.cfg, FX_Utc(6, 45)) == TP_R_OUTSIDE_WINDOW, "06:45 UTC rejected");
   FX_Check(TP_CheckWindow(g_eng.cfg, TP_Epoch(2026, 3, 7, 8, 0, 0)) == TP_R_WEEKEND, "Saturday rejected");

   // Clock: uncertain mapping blocks; a dated DST change moves the mapping.
   TP_Clock c;
   TP_ClockAdd(c, TP_Epoch(2026, 1, 1, 0, 0, 0), 7200);
   TP_ClockAdd(c, TP_Epoch(2026, 3, 8, 9, 0, 0), 10800);
   c.validUntil = TP_Epoch(2026, 12, 1, 0, 0, 0);
   i64 u;
   FX_Check(TP_ToUtc(c, TP_Epoch(2026, 3, 2, 10, 0, 0), u) && u == TP_Epoch(2026, 3, 2, 8, 0, 0), "winter offset");
   FX_Check(TP_ToUtc(c, TP_Epoch(2026, 3, 9, 11, 0, 0), u) && u == TP_Epoch(2026, 3, 9, 8, 0, 0), "summer offset");
   FX_Check(!TP_ToUtc(c, TP_Epoch(2025, 12, 1, 0, 0, 0), u), "before schedule is uncertain");
   FX_Check(!TP_ToUtc(c, TP_Epoch(2027, 1, 1, 0, 0, 0), u), "after schedule is uncertain");

   // News: boundaries block, unknown status blocks, right currencies only.
   TP_News n;
   n.coverFromUtc = FX_Utc(0, 0); n.coverToUtc = FX_Utc(23, 0);
   TP_NewsAdd(n, FX_Utc(10, 0), "USD");
   FX_Check(TP_NewsCheck(n, "EURUSD", FX_Utc(9, 30), 1800) == TP_R_NEWS_BLOCK, "30 min before, inclusive");
   FX_Check(TP_NewsCheck(n, "EURUSD", FX_Utc(10, 30), 1800) == TP_R_NEWS_BLOCK, "30 min after, inclusive");
   FX_Check(TP_NewsCheck(n, "EURUSD", FX_Utc(9, 29), 1800) == TP_R_OK, "31 min before is clear");
   FX_Check(TP_NewsCheck(n, "XAUUSD", FX_Utc(10, 0), 1800) == TP_R_NEWS_BLOCK, "XAUUSD follows USD");
   TP_News n2;
   n2.coverFromUtc = FX_Utc(0, 0); n2.coverToUtc = FX_Utc(23, 0);
   TP_NewsAdd(n2, FX_Utc(10, 0), "JPY");
   FX_Check(TP_NewsCheck(n2, "EURUSD", FX_Utc(10, 0), 1800) == TP_R_OK, "JPY event does not block EURUSD");
   FX_Check(TP_NewsCheck(n2, "USDJPY", FX_Utc(10, 0), 1800) == TP_R_NEWS_BLOCK, "JPY event blocks USDJPY");
   TP_News n3;
   FX_Check(TP_NewsCheck(n3, "EURUSD", FX_Utc(10, 0), 1800) == TP_R_NEWS_UNKNOWN, "no calendar means unknown");

   // Cooldown: one complete candle that opens after the exit.
   FX_Check(!TP_CooldownClear(FX_Server(8, 3), FX_Server(8, 15)), "next open is not yet complete");
   FX_Check(TP_CooldownClear(FX_Server(8, 3), FX_Server(8, 30)), "one full candle has completed");
   FX_Check(!TP_CooldownClear(FX_Server(8, 0), FX_Server(8, 15)), "exit on the open: that candle does not count");
   FX_Check(TP_CooldownClear(FX_Server(8, 0), FX_Server(8, 30)), "exit on the open: cleared after next candle");

   // Drift: exactly 0.1 ATR passes.
   FX_Check(TP_DriftOk(true, 1.10010, 1.10005, 1.10000, 0.0010, 0.1), "buy drift at limit passes");
   FX_Check(!TP_DriftOk(true, 1.10011, 1.10005, 1.10000, 0.0010, 0.1), "buy drift beyond limit rejects");
   FX_Check(TP_DriftOk(false, 1.10000, 1.09990, 1.10000, 0.0010, 0.1), "sell drift at limit passes");
   FX_Check(!TP_DriftOk(false, 1.10000, 1.09989, 1.10000, 0.0010, 0.1), "sell drift beyond limit rejects");

   // Spike filter.
   FX_Reset(1, TP_FIXED_V1);
   FX_BuildSetup(0, true, dec);
   FX_PrepareMarket(0, dec);
   FX_Check(TP_CheckAtrSpike(g_m.atr14, g_m.atr14.v[g_m.atr14.n - 1]) == TP_R_OK, "normal ATR passes");
   FX_Check(TP_CheckAtrSpike(g_m.atr14, g_m.atr14.v[g_m.atr14.n - 1] * 2.5) == TP_R_ATR_SPIKE, "ATR over twice the median rejects");

   // TREND_STRENGTH_V1: same setup, separation requirement mirrors.
   for(int dir = 0; dir < 2; dir++)
   {
      bool buy = (dir == 0);
      FX_Reset(1, TP_FIXED_V1);
      FX_BuildSetup(0, buy, dec);
      FX_PrepareMarket(0, dec);
      TP_Signal st;
      TP_EvalSignal(g_eng.cfg, g_m, g_eng.clk, TP_TREND_STRENGTH_V1, dec, st);
      FX_Check(st.valid && st.isBuy == buy, "TREND_STRENGTH strong trend signals");
      // Flatten H1 near the end of the series so separation falls under one H1 ATR.
      for(int i = 0; i < FH_h1[0].n; i++)
      {
         double c = FX_Mirror(1.1 - (FH_h1[0].n - 1 - i) * 0.00001, 1.1, buy);
         FH_h1[0].b[i].c = c; FH_h1[0].b[i].o = c; FH_h1[0].b[i].h = c + 0.0030; FH_h1[0].b[i].l = c - 0.0030;
      }
      FX_PrepareMarket(0, dec);
      TP_Signal st2, pb2;
      TP_EvalSignal(g_eng.cfg, g_m, g_eng.clk, TP_TREND_STRENGTH_V1, dec, st2);
      TP_EvalSignal(g_eng.cfg, g_m, g_eng.clk, TP_PULLBACK_V1, dec, pb2);
      FX_Check(!st2.valid, "TREND_STRENGTH weak separation rejected");
      FX_Check(pb2.valid, "PULLBACK still valid on the same weak-separation data");
   }

   // LONDON_BREAK_V1: range, first breakout only, width bounds, mirrored.
   for(int dir = 0; dir < 2; dir++)
   {
      bool buy = (dir == 0);
      i64 d = FX_Server(8, 0);
      FX_Reset(1, TP_FIXED_V1);
      FX_BuildSetup(0, buy, d);
      // Signal candle at 07:45 UTC closes beyond today's Asian extreme (default bars: +/-5 units; width 10 = 1 ATR).
      // Widen the Asian range to 30 units so it meets the 1.5..6 ATR bound.
      int nn = FH_m15[0].n;
      for(int i = nn - 1; i >= 0; i--)
      {
         i64 uu = FH_m15[0].b[i].t - FX_OFFSET;
         if(TP_UtcDay(uu) != TP_UtcDay(FX_Utc(0, 0))) break;
         if(TP_SecOfDay(uu) == 3 * 3600)
         {
            if(buy) { FH_m15[0].b[i].h = 1.1 + 6.0 * 0.0001; FH_m15[0].b[i].l = 1.1 - 24.0 * 0.0001; }
            else { FH_m15[0].b[i].l = 1.1 - 6.0 * 0.0001; FH_m15[0].b[i].h = 1.1 + 24.0 * 0.0001; }
         }
      }
      FX_PrepareMarket(0, d);
      TP_Signal lb;
      TP_EvalSignal(g_eng.cfg, g_m, g_eng.clk, TP_LONDON_BREAK_V1, d, lb);
      FX_Check(lb.valid && lb.isBuy == buy, "LONDON_BREAK first close beyond range signals");
      // An earlier breakout today disqualifies this one.
      FH_m15[0].b[nn - 2].c = buy ? 1.1 + 6.5 * 0.0001 : 1.1 - 6.5 * 0.0001;
      FX_PrepareMarket(0, d);
      TP_Signal lb2;
      TP_EvalSignal(g_eng.cfg, g_m, g_eng.clk, TP_LONDON_BREAK_V1, d, lb2);
      FX_Check(!lb2.valid, "LONDON_BREAK second breakout not eligible");
      // Too narrow.
      FX_Reset(1, TP_FIXED_V1);
      FX_BuildSetup(0, buy, d);
      FX_PrepareMarket(0, d);
      TP_Signal lb3;
      TP_EvalSignal(g_eng.cfg, g_m, g_eng.clk, TP_LONDON_BREAK_V1, d, lb3);
      FX_Check(!lb3.valid, "LONDON_BREAK narrow range rejected");
      // Outside 07:00-10:00 UTC.
      i64 d2 = FX_Server(10, 15);
      FX_Reset(1, TP_FIXED_V1);
      FX_BuildSetup(0, buy, d2);
      FX_PrepareMarket(0, d2);
      TP_Signal lb4;
      TP_EvalSignal(g_eng.cfg, g_m, g_eng.clk, TP_LONDON_BREAK_V1, d2, lb4);
      FX_Check(!lb4.valid, "LONDON_BREAK candle opening at 10:00 UTC rejected");
   }

   // Indicators against hand-computed values (period 3).
   g_tmp.n = 6;
   double ih[6], il[6], ic[6];
   ih[0] = 10; il[0] = 10; ic[0] = 10;
   ih[1] = 12; il[1] = 9;  ic[1] = 11;   // TR 3
   ih[2] = 13; il[2] = 11; ic[2] = 12;   // TR 2
   ih[3] = 14; il[3] = 10; ic[3] = 10;   // TR 4, first ATR = 3
   ih[4] = 11; il[4] = 10; ic[4] = 10.5; // TR 1, ATR = (3*2+1)/3
   ih[5] = 15; il[5] = 14; ic[5] = 14.5; // TR 4.5 from the gap, ATR = (7/3*2+4.5)/3
   for(int i = 0; i < 6; i++) { g_tmp.b[i].t = i; g_tmp.b[i].o = ic[i]; g_tmp.b[i].h = ih[i]; g_tmp.b[i].l = il[i]; g_tmp.b[i].c = ic[i]; g_tmp.b[i].tv = 1; g_tmp.b[i].spreadPts = 1; }
   TP_CalcATR(g_tmp, 3, 0, g_m.atr14);
   FX_Check(g_m.atr14.v[2] == 0, "ATR missing before the seed");
   FX_Near(g_m.atr14.v[3], 3.0, 0.0000001, "ATR seed is the mean of the first true ranges");
   FX_Near(g_m.atr14.v[4], 7.0 / 3.0, 0.0000001, "ATR uses Wilder smoothing");
   FX_Near(g_m.atr14.v[5], (7.0 / 3.0 * 2.0 + 4.5) / 3.0, 0.0000001, "true range includes the gap from the prior close");
   g_tmp.n = 4;
   g_tmp.b[0].c = 2; g_tmp.b[1].c = 4; g_tmp.b[2].c = 6; g_tmp.b[3].c = 8;
   TP_CalcEMA(g_tmp, 3, 0, g_m.ema20);
   FX_Check(g_m.ema20.v[1] == 0, "EMA missing before the seed");
   FX_Near(g_m.ema20.v[2], 4.0, 0.0000001, "EMA seeded with the SMA");
   FX_Near(g_m.ema20.v[3], 6.0, 0.0000001, "EMA smoothing factor 2/(n+1)");

   // Median, odd and even.
   TP_Buf mb;
   TP_BufAdd(mb, 5); TP_BufAdd(mb, 1); TP_BufAdd(mb, 3);
   FX_Near(TP_Median(mb), 3, 0.0000001, "median of an odd count");
   TP_BufAdd(mb, 9);
   FX_Near(TP_Median(mb), 4, 0.0000001, "median of an even count");

   // Touch boundary: Low[j] exactly on EMA20[j] counts, one tick away does not.
   FX_Reset(1, TP_FIXED_V1);
   FX_BuildSetup(0, true, dec);
   FX_PrepareMarket(0, dec);
   for(int j = 2; j <= 4; j++)
   {
      int ix = TP_Ix(g_m.m15.n, j);
      g_m.m15.b[ix].l = g_m.ema20.v[ix] + 0.00001;
   }
   TP_Signal tn;
   TP_FillSignalContext(g_m, tn);
   TP_EvalPullback(g_m, 1, tn);
   FX_Check(!tn.valid, "no touch of EMA20 means no pullback");
   g_m.m15.b[TP_Ix(g_m.m15.n, 3)].l = g_m.ema20.v[TP_Ix(g_m.m15.n, 3)];
   TP_Signal tb;
   TP_FillSignalContext(g_m, tb);
   TP_EvalPullback(g_m, 1, tb);
   FX_Check(tb.valid, "Low exactly on EMA20 counts as a touch");

   // LONDON_BREAK_V1 end to end through the engine, both directions, using the shared stop geometry.
   for(int dir = 0; dir < 2; dir++)
   {
      bool buy = (dir == 0);
      FX_Reset(1, TP_FIXED_V1);
      g_eng.cfg.strategies[0] = TP_LONDON_BREAK_V1;
      FX_BuildSetup(0, buy, dec);
      for(int i = FH_m15[0].n - 1; i >= 0; i--)
      {
         i64 uu = FH_m15[0].b[i].t - FX_OFFSET;
         if(TP_UtcDay(uu) != TP_UtcDay(FX_Utc(0, 0))) break;
         if(TP_SecOfDay(uu) == 3 * 3600)
         {
            if(buy) { FH_m15[0].b[i].h = 1.1 + 6.0 * 0.0001; FH_m15[0].b[i].l = 1.1 - 24.0 * 0.0001; }
            else { FH_m15[0].b[i].l = 1.1 - 6.0 * 0.0001; FH_m15[0].b[i].h = 1.1 + 24.0 * 0.0001; }
         }
      }
      FX_BootAt(dec - 120);
      FX_Cycle(0);
      FH_now = dec + 5;
      FX_SetEntryQuote(0, buy);
      FX_Cycle(0);
      FX_Cycle(1);
      FX_Check(FX_BrokerCount() == 1 && g_eng.st.pos[0].strat == TP_LONDON_BREAK_V1, "LONDON_BREAK enters through the engine");
      FX_Check(FH_pos[0].isBuy == buy, "LONDON_BREAK direction mirrors");
      double lbAtr = g_eng.mkt.atr14.v[g_eng.mkt.atr14.n - 1];
      double lbStop = buy ? TP_RoundDown(1.1 - 5 * 0.0001 - 0.2 * lbAtr, 0.00001) : TP_RoundUp(1.1 + 5 * 0.0001 + 0.2 * lbAtr, 0.00001);
      FX_Near(g_eng.st.pos[0].S0, lbStop, 0.0000001, "LONDON_BREAK uses the shared stop geometry");
      FX_Near(g_eng.st.pos[0].levelLH, buy ? 1.1 - 5 * 0.0001 : 1.1 + 5 * 0.0001, 0.0000001, "LONDON_BREAK stores the structural level");
   }

   // Strategy identity is part of the signal key.
   FX_Check(StringFind(g_eng.st.pos[0].key, "LONDON_BREAK_V1") >= 0, "signal key carries the strategy");

   // Priority: the earlier-registered setup takes the bar.
   FX_Reset(1, TP_FIXED_V1);
   g_eng.cfg.nStrategies = 2;
   g_eng.cfg.strategies[0] = TP_PULLBACK_V1;
   g_eng.cfg.strategies[1] = TP_TREND_STRENGTH_V1;
   FX_BuildSetup(0, true, dec);
   FX_BootAt(dec - 120);
   FX_Cycle(0);
   FH_now = dec + 5;
   FX_SetEntryQuote(0, true);
   FX_Cycle(0);
   FX_Cycle(1);
   FX_Check(FX_BrokerCount() == 1 && FH_sendCount == 1 && g_eng.st.pos[0].strat == TP_PULLBACK_V1, "earlier-registered setup has priority, one position only");

   // End to end through the engine at the cutoff boundary.
   FX_OpenSingle(1, TP_FIXED_V1, true, FX_Server(12, 45));
   FX_Check(FX_BrokerCount() == 1, "engine enters at 12:45 UTC");
   FX_OpenSingle(1, TP_FIXED_V1, true, FX_Server(13, 0));
   FX_Check(FX_BrokerCount() == 0 && g_eng.lastReason[0] == TP_R_OUTSIDE_WINDOW, "engine refuses at 13:00 UTC");
   // Late for the bar: the bar is consumed, and there is no chase.
   FX_Reset(1, TP_FIXED_V1);
   FX_BuildSetup(0, true, dec);
   FX_BootAt(dec - 120);
   FX_Cycle(0);
   FH_now = dec + 45;
   FX_SetEntryQuote(0, true);
   FX_Cycle(0);
   FX_Check(FX_BrokerCount() == 0 && g_eng.lastReason[0] == TP_R_LATE_FOR_BAR, "45s after the bar is too late");
   FX_Cycle(1);
   FX_Check(FX_BrokerCount() == 0 && FH_sendCount == 0, "consumed bar is never chased");
   // Calendar unknown and stale quote at the engine.
   FX_Reset(1, TP_FIXED_V1);
   FX_BuildSetup(0, true, dec);
   FX_BootAt(dec - 120);
   TP_NewsClear(g_eng.news);
   FX_Cycle(0);
   FH_now = dec + 5;
   FX_SetEntryQuote(0, true);
   FX_Cycle(0);
   FX_Check(FH_sendCount == 0 && g_eng.lastReason[0] == TP_R_NEWS_UNKNOWN, "unknown calendar blocks entry");
   FX_Reset(1, TP_FIXED_V1);
   FX_BuildSetup(0, true, dec);
   FX_BootAt(dec - 120);
   FX_Cycle(0);
   FH_now = dec + 5;
   FX_SetEntryQuote(0, true);
   FH_q[0].time = dec - 3;
   g_eng.Cycle();
   FX_Check(FH_sendCount == 0 && g_eng.lastReason[0] == TP_R_QUOTE_STALE, "quote older than 5s blocks entry");
}

// ---------- Volume ----------
void FX_TestVolume()
{
   FX_Section("Volume");
   i64 dec = FX_Server(8, 0);
   FX_Reset(1, TP_FIXED_V1);
   FX_BuildSetup(0, true, dec);
   FX_PrepareMarket(0, dec);
   int bar1 = g_m.m15.n - 1;
   TP_RelVol rv;
   g_m.m15.b[bar1].tv = 120;
   TP_CalcRelVol(g_m.m15, bar1, g_eng.clk, 20, 15, rv);
   FX_Check(rv.ok && rv.samples == 20, "20 same-slot samples from the previous 20 trading days");
   FX_Near(rv.median, 100, 0.0001, "same-slot median");
   FX_Check(TP_GE(rv.tickVol, 1.2 * rv.median), "RelVol exactly 1.2 passes");
   g_m.m15.b[bar1].tv = 119;
   TP_CalcRelVol(g_m.m15, bar1, g_eng.clk, 20, 15, rv);
   FX_Check(rv.ok && !TP_GE(rv.tickVol, 1.2 * rv.median), "RelVol below 1.2 rejects");
   g_m.m15.b[bar1].tv = 0;
   TP_CalcRelVol(g_m.m15, bar1, g_eng.clk, 20, 15, rv);
   FX_Check(!rv.ok, "missing tick volume blocks");
   g_m.m15.b[bar1].tv = 130;

   // Only the same UTC slot counts: other slots with huge volume change nothing.
   i64 slot = TP_SecOfDay(g_m.m15.b[bar1].t - FX_OFFSET);
   for(int i = 0; i < bar1; i++)
      if(TP_SecOfDay(g_m.m15.b[i].t - FX_OFFSET) != slot) g_m.m15.b[i].tv = 5000;
   TP_CalcRelVol(g_m.m15, bar1, g_eng.clk, 20, 15, rv);
   FX_Near(rv.median, 100, 0.0001, "other slots do not affect the median");
   // Older than 20 trading days is excluded: make the oldest same-slot samples huge.
   int seen = 0;
   for(int i = bar1 - 1; i >= 0; i--)
      if(TP_SecOfDay(g_m.m15.b[i].t - FX_OFFSET) == slot)
      {
         seen++;
         if(seen > 20) g_m.m15.b[i].tv = 9000;
      }
   TP_CalcRelVol(g_m.m15, bar1, g_eng.clk, 20, 15, rv);
   FX_Near(rv.median, 100, 0.0001, "samples beyond 20 trading days excluded");
   // Fewer than 15 valid samples block.
   seen = 0;
   for(int i = bar1 - 1; i >= 0; i--)
      if(TP_SecOfDay(g_m.m15.b[i].t - FX_OFFSET) == slot)
      {
         seen++;
         if(seen <= 6) g_m.m15.b[i].tv = 0;
      }
   TP_CalcRelVol(g_m.m15, bar1, g_eng.clk, 20, 15, rv);
   FX_Check(!rv.ok && rv.samples == 14, "14 valid samples block");
   for(int i = bar1 - 1; i >= 0; i--)
      if(g_m.m15.b[i].tv == 0) g_m.m15.b[i].tv = 100;
   TP_CalcRelVol(g_m.m15, bar1, g_eng.clk, 20, 15, rv);
   FX_Check(rv.ok, "restored samples pass");

   // DST: server clock shifts by an hour mid-history, the UTC slot does not.
   FX_Reset(1, TP_FIXED_V1);
   FX_BuildSetup(0, true, dec);
   FX_PrepareMarket(0, dec);
   TP_Clock dst;
   i64 change = TP_Epoch(2026, 2, 20, 0, 0, 0);
   TP_ClockAdd(dst, TP_Epoch(2020, 1, 1, 0, 0, 0), 3600);
   TP_ClockAdd(dst, change, FX_OFFSET);
   dst.validUntil = TP_Epoch(2030, 1, 1, 0, 0, 0);
   // Before the change the same UTC slot appears one hour earlier on the server clock.
   int nb = g_m.m15.n;
   int barSig = nb - 1;
   i64 sigUtc;
   TP_ToUtc(dst, g_m.m15.b[barSig].t, sigUtc);
   int slotSec = TP_SecOfDay(sigUtc);
   for(int i = 0; i < barSig; i++)
   {
      i64 uu;
      TP_ToUtc(dst, g_m.m15.b[i].t, uu);
      g_m.m15.b[i].tv = (TP_SecOfDay(uu) == slotSec) ? 100 : 7000;
   }
   TP_RelVol rd;
   TP_CalcRelVol(g_m.m15, barSig, dst, 20, 15, rd);
   FX_Check(rd.ok && MathAbs(rd.median - 100) < 0.001, "DST change does not move the UTC slot");

   // Forming bar: truncation guarantees bar 1 is the last completed candle.
   FX_Reset(1, TP_FIXED_V1);
   FX_BuildSetup(0, true, dec);
   FX_AddM15(0, dec, 1.1, 1.1, 1.1, 1.1);
   FH_m15[0].b[FH_m15[0].n - 1].tv = 888888;
   FX_PrepareMarket(0, dec);
   TP_RelVol rf;
   TP_CalcRelVol(g_m.m15, g_m.m15.n - 1, g_eng.clk, 20, 15, rf);
   FX_Near(rf.tickVol, 130, 0.001, "forming bar's volume is never read");

   // Engine: enabled filter blocks low RelVol; disabled gives the identical v3.1 outcome.
   FX_Reset(1, TP_FIXED_V1);
   g_eng.cfg.volConf = true;
   FX_BuildSetup(0, true, dec);
   FH_m15[0].b[FH_m15[0].n - 1].tv = 110;
   FX_BootAt(dec - 120);
   FX_Cycle(0);
   FH_now = dec + 5;
   FX_SetEntryQuote(0, true);
   FX_Cycle(0);
   FX_Check(FH_sendCount == 0 && g_eng.lastReason[0] == TP_R_VOL_LOW, "VOLCONF enabled blocks RelVol 1.1");
   FX_Check(FH_decisionRows > 0, "skipped signal still logged with RelVol");
   FX_Reset(1, TP_FIXED_V1);
   g_eng.cfg.volConf = false;
   FX_BuildSetup(0, true, dec);
   FH_m15[0].b[FH_m15[0].n - 1].tv = 110;
   FX_BootAt(dec - 120);
   FX_Cycle(0);
   FH_now = dec + 5;
   FX_SetEntryQuote(0, true);
   FX_Cycle(0);
   FX_Check(FH_sendCount == 1, "VOLCONF disabled ignores tick volume");
}

// ---------- Sizing ----------
void FX_SizingBase(TP_SizingInput &in, double equity)
{
   in.equity = equity; in.riskFraction = 0.0025; in.dailyFloor = equity * 0.99; in.overallFloor = equity * 0.95;
   in.otherOpenRisk = 0; in.reservedCharges = 0; in.maxOpenRiskFrac = 0.0075;
   in.lossPerLot = 200; in.commPerLot = 7; in.slipPerLot = 3; in.volMin = 0.01; in.volMax = 100; in.volStep = 0.01;
}

void FX_TestSizing()
{
   FX_Section("Sizing");
   TP_SizingInput in;
   TP_SizingResult r;
   FX_SizingBase(in, 1000);
   TP_CalcSize(in, r);
   FX_Check(r.reason == TP_R_OK && r.totalRisk <= 2.5 + 0.0000001, "USD 1,000 permits no more than USD 2.50 including estimates");
   FX_Near(r.volume, 0.01, 0.0000001, "largest volume that fits is 0.01 lot");
   FX_SizingBase(in, 1000);
   in.lossPerLot = 500;
   TP_CalcSize(in, r);
   FX_Check(r.reason == TP_R_MIN_VOLUME && r.volume == 0, "minimum-lot overflow skips");
   FX_SizingBase(in, 100000);
   in.volStep = 0.1; in.volMin = 0.1;
   TP_CalcSize(in, r);
   FX_Check(r.totalRisk <= in.equity * in.riskFraction + 0.0000001, "volume rounding never exceeds budget");
   FX_Near(r.volume, 1.1, 0.0000001, "volume rounds down to the step");
   FX_SizingBase(in, 100000);
   in.volMax = 0.5;
   TP_CalcSize(in, r);
   FX_Near(r.volume, 0.5, 0.0000001, "capped at maximum volume");
   // Remaining allowance above floors.
   FX_SizingBase(in, 1000);
   in.dailyFloor = 999;
   in.lossPerLot = 40;
   TP_CalcSize(in, r);
   FX_Near(r.budget, 1.0, 0.0000001, "budget shrinks to the daily-floor allowance");
   FX_SizingBase(in, 1000);
   in.dailyFloor = 1000;
   TP_CalcSize(in, r);
   FX_Check(r.reason == TP_R_BUDGET && r.volume == 0, "no allowance means no entry");
   FX_SizingBase(in, 1000);
   in.overallFloor = 999.5;
   in.lossPerLot = 20; in.commPerLot = 0; in.slipPerLot = 0;
   TP_CalcSize(in, r);
   FX_Near(r.budget, 0.5, 0.0000001, "budget shrinks to the overall-floor allowance");
   FX_SizingBase(in, 10000);
   in.otherOpenRisk = 60;
   TP_CalcSize(in, r);
   FX_Near(r.budget, 15, 0.0000001, "portfolio allowance limits the budget");
   FX_SizingBase(in, 10000);
   in.otherOpenRisk = 80;
   TP_CalcSize(in, r);
   FX_Check(r.reason == TP_R_MAX_OPEN_RISK, "0.75% open-risk overflow rejected");

   // Tick and conversion: value comes from the host, in account currency.
   FX_Reset(1, TP_FIXED_V1);
   double usd, eur;
   Host_CalcProfit(0, true, 1.0, 1.1000, 1.0980, usd);
   FX_Near(usd, -200, 0.0001, "USD account: 20 pips on one lot");
   FH_acctRate = 0.9;
   Host_CalcProfit(0, true, 1.0, 1.1000, 1.0980, eur);
   FX_Near(eur, -180, 0.0001, "non-USD account converts");
   FX_SizingBase(in, 1000);
   in.lossPerLot = 180; in.commPerLot = 6.3; in.slipPerLot = 2.7;
   TP_CalcSize(in, r);
   FX_Check(r.totalRisk <= 2.5 + 0.0000001 && r.volume > 0, "non-USD sizing stays inside the budget");

   // Stop rounding never reduces risk distance: buy down, sell up, valid ticks stay put.
   FX_Near(TP_RoundDown(1.100005, 0.00001), 1.10000, 0.0000000001, "buy stop rounds down");
   FX_Near(TP_RoundUp(1.100005, 0.00001), 1.10001, 0.0000000001, "sell stop rounds up");
   FX_Near(TP_RoundDown(1.10001, 0.00001), 1.10001, 0.0000000001, "valid tick unchanged (down)");
   FX_Near(TP_RoundUp(1.10001, 0.00001), 1.10001, 0.0000000001, "valid tick unchanged (up)");
   FX_Near(TP_RoundDown(2000.127, 0.01), 2000.12, 0.0000001, "XAU tick rounding");
   FX_Near(TP_RoundUp(150.1231, 0.001), 150.124, 0.0000001, "JPY tick rounding");

   // Cost cap: exactly 10% of D passes; above rejects.
   FX_Check(TP_CostOk(0.00010, 0.00007, 0.00003, 0.0020, 0.10), "all-in cost exactly 10% of D passes");
   FX_Check(!TP_CostOk(0.00011, 0.00007, 0.00003, 0.0020, 0.10), "all-in cost above 10% of D rejects");

   // Unknown costs block at the engine.
   i64 dec = FX_Server(8, 0);
   FX_Reset(1, TP_FIXED_V1);
   g_eng.cfg.commKnown[0] = false;
   FX_BuildSetup(0, true, dec);
   FX_BootAt(dec - 120);
   FX_Cycle(0);
   FH_now = dec + 5;
   FX_SetEntryQuote(0, true);
   FX_Cycle(0);
   FX_Check(FH_sendCount == 0 && g_eng.lastReason[0] == TP_R_COST_UNKNOWN, "unknown commission blocks entry");
   // Commission above the cap blocks through the engine.
   FX_Reset(1, TP_FIXED_V1);
   g_eng.cfg.commPerLot[0] = 50;
   FX_BuildSetup(0, true, dec);
   FX_BootAt(dec - 120);
   FX_Cycle(0);
   FH_now = dec + 5;
   FX_SetEntryQuote(0, true);
   FX_Cycle(0);
   FX_Check(FH_sendCount == 0 && g_eng.lastReason[0] == TP_R_COST_CAP, "cost cap blocks at the engine");
   // D bounds: stop-level prohibits, never silently widens.
   TP_Geometry g;
   TP_SymbolSpec sp;
   sp.tick = 0.00001; sp.point = 0.00001; sp.stopsLevelPts = 1000;
   FX_Reset(1, TP_FIXED_V1);
   FX_BuildSetup(0, true, dec);
   FX_PrepareMarket(0, dec);
   TP_CalcGeometry(g_m.m15, true, 0.0010, 1.1 + 7.5 * 0.0001, sp, TP_FIXED_V1, g);
   FX_Check(g.reason == TP_R_STOP_ILLEGAL, "broker-prohibited stop rejected");
   sp.stopsLevelPts = 0;
   TP_CalcGeometry(g_m.m15, true, 0.0010, 1.1 + 40.0 * 0.0001, sp, TP_FIXED_V1, g);
   FX_Check(g.reason == TP_R_D_BOUNDS, "D above 2.5 ATR rejected");
   TP_CalcGeometry(g_m.m15, true, 0.0010, 1.1 - 2.0 * 0.0001, sp, TP_FIXED_V1, g);
   FX_Check(g.reason == TP_R_D_BOUNDS, "D below 1 ATR rejected");
   // Worst-case USD 2.50 at the engine on USD 1,000.
   FX_Reset(1, TP_FIXED_V1);
   FH_balance = 1000;
   FH_commPerLot = 5;
   FX_BuildSetup(0, true, dec);
   FX_BootAt(dec - 120);
   FX_Cycle(0);
   FH_now = dec + 5;
   FX_SetEntryQuote(0, true);
   FX_Cycle(0);
   FX_Cycle(1);
   FX_Check(FX_BrokerCount() == 1 && g_eng.st.pos[0].estRisk <= 2.5 + 0.0000001, "engine entry on USD 1,000 inside USD 2.50");
}

// ---------- Adaptive exits ----------
void FX_ExitInput(TP_ExitInput &in, double bid, double ask)
{
   in.bid = bid; in.ask = ask; in.newBar = false; in.barsOk = false; in.close1 = 0; in.atr1 = 0; in.low14 = 0; in.high14 = 0;
   in.tick = 0.00001; in.stopDist = 0; in.freezeDist = 0; in.volMin = 0.01; in.volStep = 0.01;
}

void FX_Pos(TP_ManagedPos &m, bool isBuy, int mode)
{
   m.Clear();
   m.active = true; m.isBuy = isBuy; m.exitMode = mode; m.volume = 1.0; m.maxVolume = 1.0; m.plannedVolume = 1.0;
   m.D0 = 0.0020; m.verified = true;
   if(isBuy) { m.P0 = 1.1000; m.S0 = 1.0980; m.levelLH = 1.0984; m.target = 1.1040; }
   else { m.P0 = 1.1000; m.S0 = 1.1020; m.levelLH = 1.1016; m.target = 1.0960; }
   m.curSL = m.S0; m.curTP = m.target;
}

void FX_TestAdaptive()
{
   FX_Section("Adaptive exits");
   TP_ManagedPos m;
   TP_ExitInput in;
   TP_ExitAction a;

   // Plan's worked buy example.
   FX_Pos(m, true, TP_ADAPTIVE_V2);
   FX_ExitInput(in, 1.1020, 1.1021);
   TP_EvalExit(m, in, a);
   FX_Check(!m.protLatch && !a.modify && a.closeReason == TP_X_NONE, "+1R does not modify");
   FX_ExitInput(in, 1.1030, 1.1031);
   TP_EvalExit(m, in, a);
   FX_Check(m.protLatch && a.modify, "+1.5R latches and asks to tighten");
   FX_Near(a.newSL, 1.1005, 0.0000001, "stop candidate is +0.25R = 1.1005");
   m.curSL = 1.1005;
   TP_EvalExit(m, in, a);
   FX_Check(!a.modify, "latches once: no repeat when already installed");
   FX_ExitInput(in, 1.1012, 1.1013);
   TP_EvalExit(m, in, a);
   FX_Check(m.protLatch, "latch survives a pullback below +1.5R");

   // Mirror for sells, using Ask as the executable quote.
   FX_Pos(m, false, TP_ADAPTIVE_V2);
   FX_ExitInput(in, 1.0979, 1.0980);
   TP_EvalExit(m, in, a);
   FX_Check(!m.protLatch && !a.modify, "sell +1R on Ask does not modify");
   FX_ExitInput(in, 1.0969, 1.0971);
   TP_EvalExit(m, in, a);
   FX_Check(!m.protLatch, "sell uses Ask: Bid at +1.55R with Ask at +1.45R does not latch");
   FX_ExitInput(in, 1.0969, 1.0970);
   TP_EvalExit(m, in, a);
   FX_Check(m.protLatch && a.modify, "sell +1.5R on Ask latches");
   FX_Near(a.newSL, 1.0995, 0.0000001, "sell candidate is P0 - 0.25 D0");

   // Buy uses Bid.
   FX_Pos(m, true, TP_ADAPTIVE_V2);
   FX_ExitInput(in, 1.1029, 1.1031);
   TP_EvalExit(m, in, a);
   FX_Check(!m.protLatch, "buy uses Bid: Ask at +1.55R with Bid at +1.45R does not latch");

   // Structural exit: strict inequality, completed bar only.
   FX_Pos(m, true, TP_ADAPTIVE_V2);
   FX_ExitInput(in, 1.0990, 1.0991);
   in.newBar = true; in.barsOk = true; in.close1 = 1.0984;
   TP_EvalExit(m, in, a);
   FX_Check(a.closeReason == TP_X_NONE, "buy close equal to L0 does not invalidate");
   in.close1 = 1.09839;
   TP_EvalExit(m, in, a);
   FX_Check(a.closeReason == TP_X_STRUCTURAL, "buy close below L0 exits");
   in.newBar = false;
   a.closeReason = TP_X_NONE;
   TP_EvalExit(m, in, a);
   FX_Check(a.closeReason == TP_X_NONE, "no structural exit without a completed bar");
   FX_Pos(m, false, TP_ADAPTIVE_V2);
   FX_ExitInput(in, 1.1010, 1.1011);
   in.newBar = true; in.barsOk = true; in.close1 = 1.1016;
   TP_EvalExit(m, in, a);
   FX_Check(a.closeReason == TP_X_NONE, "sell close equal to H0 does not invalidate");
   in.close1 = 1.10161;
   TP_EvalExit(m, in, a);
   FX_Check(a.closeReason == TP_X_STRUCTURAL, "sell close above H0 exits");
   FX_Near(m.levelLH, 1.1016, 0.0000001, "structural level stays frozen");

   // Broker constraints and crossing.
   FX_Pos(m, true, TP_ADAPTIVE_V2);
   FX_ExitInput(in, 1.1030, 1.1031);
   in.stopDist = 0.0030;
   TP_EvalExit(m, in, a);
   FX_Check(m.protLatch && !a.modify && a.waitingOnBroker && m.curSL == 1.0980, "illegal modification keeps the old stop");
   FX_ExitInput(in, 1.1004, 1.1005);
   TP_EvalExit(m, in, a);
   FX_Check(a.closeReason == TP_X_CROSSED_STOP, "crossing the intended stop closes at market");
   FX_Pos(m, false, TP_ADAPTIVE_V2);
   FX_ExitInput(in, 1.0969, 1.0970);
   in.stopDist = 0.0030;
   TP_EvalExit(m, in, a);
   FX_ExitInput(in, 1.0994, 1.0995);
   TP_EvalExit(m, in, a);
   FX_Check(a.closeReason == TP_X_CROSSED_STOP, "sell crossing closes at market");
   // Freeze level.
   FX_Pos(m, true, TP_ADAPTIVE_V2);
   m.curSL = 1.1029;
   FX_ExitInput(in, 1.1030, 1.1031);
   in.freezeDist = 0.0005;
   TP_EvalExit(m, in, a);
   FX_Check(!a.modify, "tighten-only: a better existing stop is left alone");

   // FIXED_V1 never adapts.
   FX_Pos(m, true, TP_FIXED_V1);
   FX_ExitInput(in, 1.1035, 1.1036);
   in.newBar = true; in.barsOk = true; in.close1 = 1.09;
   TP_EvalExit(m, in, a);
   FX_Check(!a.modify && a.closeReason == TP_X_NONE && !m.protLatch, "FIXED_V1 has no adaptive behaviour");

   // Through the engine: latch, restart retains it, rejected mod keeps stop.
   i64 dec = FX_Server(8, 0);
   FX_OpenSingle(1, TP_ADAPTIVE_V2, true, dec);
   FX_Check(FX_BrokerCount() == 1 && g_eng.st.pos[0].verified, "engine: position opened and verified");
   double p0 = g_eng.st.pos[0].P0, d0 = g_eng.st.pos[0].D0, s0 = g_eng.st.pos[0].S0;
   FX_Near(FH_pos[0].sl, s0, 0.0000001, "broker stop equals S0");
   FX_Near(FH_pos[0].tp, p0 + 2 * d0, 0.00002, "broker target equals 2R");
   FX_Quote(0, p0 + 1.0 * d0, p0 + 1.0 * d0 + 0.00005);
   int mods = FH_modifyCount;
   FX_Cycle(5);
   FX_Check(FH_modifyCount == mods, "engine: +1R sends nothing");
   FH_modifyMode = 1;
   FX_Quote(0, p0 + 1.6 * d0, p0 + 1.6 * d0 + 0.00005);
   FX_Cycle(5);
   FX_Check(g_eng.st.pos[0].protLatch && FH_pos[0].sl == s0, "engine: rejected modification keeps the old stop");
   FX_Check(g_eng.st.pos[0].stopIntent > 0, "engine: rejected modification keeps the protection intent");
   FX_Restart();
   FX_Check(g_eng.st.pos[0].active && g_eng.st.pos[0].protLatch, "restart retains the latch");
   FX_Near(g_eng.st.pos[0].P0, p0, 0.0000001, "restart retains P0");
   FX_Near(g_eng.st.pos[0].levelLH, 1.1 - 5 * 0.0001, 0.0000001, "restart retains L0");
   FH_modifyMode = 0;
   FX_Cycle(5);
   FX_Check(FH_pos[0].sl > s0, "after restart the stop is retried and installed");
   FX_Near(FH_pos[0].sl, TP_RoundDown(p0 + 0.25 * d0, 0.00001), 0.0000001, "installed stop = +0.25R");
   int mods2 = FH_modifyCount;
   FX_Cycle(5);
   FX_Cycle(5);
   FX_Check(FH_modifyCount == mods2, "no duplicate modifications");
   FX_Check(!g_eng.st.led.lockFault, "own modification is not treated as interference");

   // Through the engine: structural exit on a completed bar, then cooldown.
   FX_OpenSingle(1, TP_ADAPTIVE_V2, true, dec);
   p0 = g_eng.st.pos[0].P0;
   double lh = g_eng.st.pos[0].levelLH;
   FH_now = dec + 900 + 2;
   FX_Quote(0, lh + 0.00002, lh + 0.00007);
   // The forming bar and a completed bar closing below L0.
   FX_AddM15(0, dec, 1.1, 1.1007, lh - 0.0002, lh - 0.0001);
   FX_Cycle(0);
   FX_Check(FH_closeCount >= 1, "engine: structural close requested");
   FX_Cycle(1);
   FX_Check(FX_BrokerCount() == 0 && g_eng.ActivePositions() == 0, "engine: broker-confirmed closure");
   FX_Check(FH_tradeRows == 1 && StringFind(FH_lastTradeRow, "STRUCTURAL") >= 0, "ledger records the structural exit");
   FX_Check(g_eng.st.lastExit[0] > 0, "exit time persisted for cooldown");
}

// ---------- Partial and trail ----------
void FX_TestPartial()
{
   FX_Section("Partial and trail");
   TP_ManagedPos m;
   TP_ExitInput in;
   TP_ExitAction a;
   FX_Pos(m, true, TP_PARTIAL_TRAIL_V1);
   m.target = 1.1080; m.curTP = 1.1080;
   FX_ExitInput(in, 1.1040, 1.1041);
   TP_EvalExit(m, in, a);
   FX_Check(a.partial && m.partialState == 1, "+2R requests the partial");
   FX_Near(a.partialVol, 0.5, 0.0000001, "half the volume");
   TP_EvalExit(m, in, a);
   FX_Check(!a.partial, "partial not requested twice");
   // Plan's worked example.
   m.partialState = 2; m.volume = 0.5;
   TP_EvalExit(m, in, a);
   FX_Check(a.modify, "remainder stop moves after the partial");
   FX_Near(a.newSL, 1.1020, 0.0000001, "remainder stop = +1R = 1.1020");
   m.curSL = 1.1020;
   FX_ExitInput(in, 1.1060, 1.1061);
   in.newBar = true; in.barsOk = true; in.close1 = 1.1060; in.atr1 = 0.0010; in.low14 = 1.1047; in.high14 = 1.1062;
   TP_EvalExit(m, in, a);
   FX_Near(a.newSL, 1.1045, 0.0000001, "trail candidate reaches 1.1045");
   m.curSL = 1.1045;
   in.low14 = 1.1030;
   TP_EvalExit(m, in, a);
   FX_Check(!a.modify && m.stopIntent == 1.1045, "trail only tightens");
   // Sell mirror.
   FX_Pos(m, false, TP_PARTIAL_TRAIL_V1);
   m.target = 1.0920; m.curTP = 1.0920;
   FX_ExitInput(in, 1.0958, 1.0960);
   TP_EvalExit(m, in, a);
   FX_Check(a.partial, "sell +2R on Ask requests the partial");
   m.partialState = 2; m.volume = 0.5;
   TP_EvalExit(m, in, a);
   FX_Near(a.newSL, 1.0980, 0.0000001, "sell remainder stop = -1R");
   m.curSL = 1.0980;
   FX_ExitInput(in, 1.0940, 1.0941);
   in.newBar = true; in.barsOk = true; in.atr1 = 0.0010; in.high14 = 1.0953; in.low14 = 1.0938;
   TP_EvalExit(m, in, a);
   FX_Near(a.newSL, 1.0955, 0.0000001, "sell trail candidate");
   // Volume below minimum.
   FX_Pos(m, true, TP_PARTIAL_TRAIL_V1);
   m.volume = 0.01;
   FX_ExitInput(in, 1.1040, 1.1041);
   TP_EvalExit(m, in, a);
   FX_Check(a.closeReason == TP_X_PARTIAL_UNAVAILABLE && !a.partial, "below minimum closes the whole with PARTIAL_UNAVAILABLE");
   // Odd volume keeps both parts valid.
   FX_Pos(m, true, TP_PARTIAL_TRAIL_V1);
   m.volume = 0.03;
   FX_ExitInput(in, 1.1040, 1.1041);
   TP_EvalExit(m, in, a);
   FX_Near(a.partialVol, 0.01, 0.0000001, "half rounds down to the step");

   // Engine: 4R TP from entry, exactly once across restart, timeout-but-executed.
   i64 dec = FX_Server(8, 0);
   FX_OpenSingle(1, TP_PARTIAL_TRAIL_V1, true, dec);
   double p0 = g_eng.st.pos[0].P0, d0 = g_eng.st.pos[0].D0;
   FX_Near(FH_pos[0].tp, p0 + 4 * d0, 0.00002, "4R broker TP present from entry");
   double startVol = FH_pos[0].volume;
   FX_Quote(0, p0 + 2.0 * d0, p0 + 2.0 * d0 + 0.00005);
   FH_closeMode = 2;
   FX_Cycle(5);
   FX_Near(FH_pos[0].volume, startVol - MathFloor(startVol / 2.0 / 0.01) * 0.01, 0.0000001, "half closed");
   double afterVol = FH_pos[0].volume;
   FH_closeMode = 0;
   FX_Restart();
   FX_Check(g_eng.st.pos[0].partialState >= 1, "restart keeps the partial record");
   FX_Cycle(30);
   FX_Cycle(30);
   FX_Near(FH_pos[0].volume, afterVol, 0.0000001, "partial not repeated across restart and timeout");
   FX_Check(g_eng.st.pos[0].partialState == 2, "partial confirmed from broker volume");
   FX_Near(FH_pos[0].sl, TP_RoundDown(p0 + d0, 0.00001), 0.0000001, "remainder stop installed at +1R");
   FX_Check(!g_eng.st.led.lockFault, "partial and stop move raise no fault");
   // Remainder closes at 16:00 flatten.
   FH_now = FX_Server(16, 0);
   FX_Quote(0, p0 + 1.5 * d0, p0 + 1.5 * d0 + 0.00005);
   FX_Cycle(0);
   FX_Cycle(1);
   FX_Check(FX_BrokerCount() == 0 && g_eng.ActivePositions() == 0, "16:00 flatten closes the remainder");
}

// ---------- Portfolio ----------
// Opens setups on the given symbols in one decision bar. dir: +1 buy, -1 sell, 0 no setup.
void FX_PortfolioOpen(int d0, int d1, int d2, int d3)
{
   i64 dec = FX_Server(8, 0);
   FX_Reset(2, TP_FIXED_V1);
   int dirs[4];
   dirs[0] = d0; dirs[1] = d1; dirs[2] = d2; dirs[3] = d3;
   for(int s = 0; s < 4; s++)
      FX_BuildSetup(s, dirs[s] >= 0, dec);
   for(int s = 0; s < 4; s++)
   {
      FH_now = dec - 120;
      FX_SetEntryQuote(s, dirs[s] >= 0);
   }
   FX_BootAt(dec - 120);
   FX_Cycle(0);
   FH_now = dec + 5;
   for(int s = 0; s < 4; s++)
   {
      if(dirs[s] != 0) FX_SetEntryQuote(s, dirs[s] > 0);
      else
      {
         // No signal for this symbol: far from the setup, so drift rejects it.
         FX_Quote(s, FX_Pivot(s), FX_Pivot(s) + 0.5 * FX_Unit(s));
      }
   }
   FX_Cycle(0);
   FX_Cycle(1);
}

void FX_TestPortfolio()
{
   FX_Section("Portfolio");
   FX_Check(TP_UsdDirection("USDJPY", true) == 1, "USDJPY long is long USD");
   FX_Check(TP_UsdDirection("USDJPY", false) == -1, "USDJPY short is short USD");
   FX_Check(TP_UsdDirection("XAUUSD", true) == -1, "XAUUSD long is short USD");
   FX_Check(TP_UsdDirection("EURUSD", true) == -1, "EURUSD long is short USD");
   FX_Check(TP_UsdDirection("GBPUSD", false) == 1, "GBPUSD short is long USD");

   // Fourth position: EUR long(-), GBP short(+), JPY short(-), XAU short(+). Dir caps allow all, the count cap stops the fourth.
   FX_PortfolioOpen(1, -1, -1, -1);
   FX_Check(FX_BrokerCount() == 3, "three positions open");
   FX_Check(g_eng.lastReason[3] == TP_R_MAX_POSITIONS, "fourth position rejected");
   FX_Check(g_eng.st.led.entriesToday == 3, "entries count across instruments");

   // Third same-USD-direction: EUR long, GBP long, XAU long all short USD.
   FX_PortfolioOpen(1, 1, 0, 1);
   FX_Check(FX_BrokerCount() == 2, "two same-direction positions open");
   FX_Check(g_eng.lastReason[3] == TP_R_USD_EXPOSURE, "third same-USD-direction position rejected");

   // USDJPY long (long USD) mixes with EUR short and GBP short: third long-USD rejected.
   FX_PortfolioOpen(-1, -1, 1, 0);
   FX_Check(FX_BrokerCount() == 2 && g_eng.lastReason[2] == TP_R_USD_EXPOSURE, "USDJPY long counts as long USD");

   // Open-risk overflow at the engine: other positions' risk leaves too little.
   FX_PortfolioOpen(1, 0, 0, 0);
   FX_Check(FX_BrokerCount() == 1, "one position open");
   double risk = g_eng.OpenRisk();
   FX_Check(risk <= 10000 * 0.0025 + 0.0000001, "open risk inside the per-entry budget");
   g_eng.st.pos[0].estRisk = 76;
   TP_SizingInput in;
   TP_SizingResult r;
   FX_SizingBase(in, 10000);
   in.otherOpenRisk = g_eng.OpenRisk();
   TP_CalcSize(in, r);
   FX_Check(r.reason == TP_R_MAX_OPEN_RISK, "0.75% portfolio overflow rejected");

   // Per-instrument spread limit uses that symbol's own history.
   i64 dec = FX_Server(8, 0);
   FX_Reset(2, TP_FIXED_V1);
   FX_BuildSetup(0, true, dec);
   FX_BuildSetup(3, true, dec);
   double medEur = 0, medXau = 0;
   Host_CopyBars(0, TP_M15_SEC, TP_SERIES_MAX, g_tmp);
   TP_KeepClosed(g_tmp, TP_M15_SEC, dec);
   TP_MedianWindowSpread(g_tmp, g_eng.clk, FX_Utc(8, 0), 20, 7 * 3600, 13 * 3600, FH_spec[0].point, medEur);
   Host_CopyBars(3, TP_M15_SEC, TP_SERIES_MAX, g_tmp);
   TP_KeepClosed(g_tmp, TP_M15_SEC, dec);
   TP_MedianWindowSpread(g_tmp, g_eng.clk, FX_Utc(8, 0), 20, 7 * 3600, 13 * 3600, FH_spec[3].point, medXau);
   FX_Near(medEur, 0.00005, 0.00000001, "EURUSD median spread");
   FX_Near(medXau, 0.05, 0.000001, "XAUUSD median spread is its own");

   // Daily limits combine instruments.
   FX_PortfolioOpen(1, 1, 0, 0);
   FX_Check(FX_BrokerCount() == 2, "two positions for combined-limit test");
   // 3 lots each, 2 pips against: about -60 per position. Neither alone reaches the -100 floor; together they do.
   for(int s = 0; s < 2; s++)
   {
      FH_pos[s].sl = 0.5; FH_pos[s].volume = 3.0;   // keep broker stops out of the way for this ledger check
      g_eng.st.pos[s].curSL = 0.5; g_eng.st.pos[s].volume = 3.0; g_eng.st.pos[s].maxVolume = 3.0; g_eng.st.pos[s].plannedVolume = 3.0;
      FX_Quote(s, FH_pos[s].priceOpen - 0.0002, FH_pos[s].priceOpen - 0.00015);
   }
   double oneLoss = MathAbs(FH_Profit(0, true, 3.0, FH_pos[0].priceOpen, FH_q[0].bid));
   FX_Check(oneLoss < 100, "one position alone stays above the daily floor");
   FX_Cycle(1);
   FX_Check(g_eng.st.led.lockDaily && g_eng.st.led.reasonDaily == "DAILY_LOSS", "daily floor combines all instruments");
   FX_Check(FX_BrokerCount() == 0, "daily lock flattens every instrument");
}

// ---------- Execution ----------
void FX_TestExecution()
{
   FX_Section("Execution");
   i64 dec = FX_Server(8, 0);

   // Repeated and reordered callbacks do not change the result.
   FX_OpenSingle(1, TP_FIXED_V1, true, dec);
   for(int i = 0; i < 5; i++) g_eng.NoteTransaction();
   FX_Cycle(1);
   FX_Cycle(1);
   FX_Check(FX_BrokerCount() == 1 && FH_sendCount == 1 && g_eng.st.led.entriesToday == 1, "repeated callbacks create no duplicate exposure");
   // The same deals replayed (rescanned history) are deduplicated.
   double net = g_eng.st.pos[0].netPnl;
   double dealIn = g_eng.st.pos[0].dealIn;
   g_eng.st.lastDealScan = dec - 600;
   FX_Cycle(1);
   FX_Check(g_eng.st.pos[0].netPnl == net && g_eng.st.pos[0].dealIn == dealIn, "history rescans do not double count");

   // Timeout with a fill: unknown outcome resolves to one position.
   FX_Reset(1, TP_FIXED_V1);
   FX_BuildSetup(0, true, dec);
   FX_BootAt(dec - 120);
   FX_Cycle(0);
   FH_sendMode = FH_SEND_TIMEOUT_FILLED;
   FH_now = dec + 5;
   FX_SetEntryQuote(0, true);
   FX_Cycle(0);
   FX_Check(FH_sendCount == 1, "one request sent");
   FX_Cycle(1);
   FX_Cycle(1);
   FX_Check(FX_BrokerCount() == 1 && FH_sendCount == 1 && g_eng.st.led.entriesToday == 1, "timeout with a fill reconciles to one position");

   // Timeout without a fill: no retry, no chase, the intent expires.
   FX_Reset(1, TP_FIXED_V1);
   FX_BuildSetup(0, true, dec);
   FX_BootAt(dec - 120);
   FX_Cycle(0);
   FH_sendMode = FH_SEND_TIMEOUT_NOFILL;
   FH_now = dec + 5;
   FX_SetEntryQuote(0, true);
   FX_Cycle(0);
   FX_Check(g_eng.st.intents[0].active && g_eng.st.intents[0].unknownOutcome, "unknown outcome keeps the intent");
   FX_Check(g_eng.CurrentState() == TP_ST_ENTRY_PENDING, "state is ENTRY_PENDING");
   FX_Restart();
   FX_Check(g_eng.st.intents[0].active, "intent survives restart");
   FX_Cycle(10);
   FX_Check(FH_sendCount == 1, "no retry while outcome is unknown");
   FX_Cycle(61);
   FX_Check(!g_eng.st.intents[0].active && FX_BrokerCount() == 0 && FH_sendCount == 1, "intent expires without a retry");

   // Rejection clears the intent, and the bar stays consumed.
   FX_Reset(1, TP_FIXED_V1);
   FX_BuildSetup(0, true, dec);
   FX_BootAt(dec - 120);
   FX_Cycle(0);
   FH_sendMode = FH_SEND_REJECT;
   FH_now = dec + 5;
   FX_SetEntryQuote(0, true);
   FX_Cycle(0);
   FX_Check(!g_eng.st.intents[0].active && g_eng.lastReason[0] == TP_R_SEND_REJECT, "rejection clears the intent");
   FX_Cycle(2);
   FX_Check(FH_sendCount == 1, "rejected entry is not retried on the same bar");

   // Partial then delayed fill: one logical entry, risk re-verified.
   FX_Reset(1, TP_FIXED_V1);
   FX_BuildSetup(0, true, dec);
   FX_BootAt(dec - 120);
   FX_Cycle(0);
   FH_sendMode = FH_SEND_PARTIAL_THEN_DELAYED;
   FH_now = dec + 5;
   FX_SetEntryQuote(0, true);
   FX_Cycle(0);
   FX_Cycle(1);
   double planned = g_eng.st.pos[0].plannedVolume;
   FX_Check(g_eng.st.pos[0].volume < planned && g_eng.st.led.entriesToday == 1, "first partial fill counted once");
   FH_DeliverDelayedFill();
   FX_Cycle(1);
   FX_Cycle(1);
   FX_Near(g_eng.st.pos[0].volume, planned, 0.0000001, "delayed fill reconciled to the planned volume");
   FX_Check(g_eng.st.led.entriesToday == 1 && FX_BrokerCount() == 1 && !g_eng.st.led.lockFault, "delayed fill: still one entry, no fault");

   // Two instances: the second never trades.
   FX_Reset(1, TP_FIXED_V1);
   FX_BuildSetup(0, true, dec);
   FH_ownerFree = false;
   FX_BootAt(dec - 120);
   FX_Check(!g_eng.owner, "second instance does not get the owner lock");
   FH_now = dec + 5;
   FX_SetEntryQuote(0, true);
   FX_Cycle(0);
   FX_Cycle(1);
   FX_Check(FH_sendCount == 0, "non-owner instance stays read-only");

   // Same bar after restart: the persisted consumed bar and signal key stop a duplicate.
   FX_OpenSingle(1, TP_FIXED_V1, true, dec);
   FX_Check(FH_sendCount == 1, "entry sent");
   int closes = FH_closeCount;
   FH_pos[0].active = true;
   FX_Restart();
   FX_Cycle(1);
   FX_Check(FH_sendCount == 1 && FX_BrokerCount() == 1, "restart inside the bar creates no duplicate");
   FX_Check(FH_closeCount == closes, "restart closes nothing");

   // Missing stop: immediate close and FAULT_LOCK.
   FX_Reset(1, TP_FIXED_V1);
   FX_BuildSetup(0, true, dec);
   FX_BootAt(dec - 120);
   FX_Cycle(0);
   FH_sendMode = FH_SEND_NO_PROTECTION;
   FH_now = dec + 5;
   FX_SetEntryQuote(0, true);
   FX_Cycle(0);
   FX_Cycle(1);
   FX_Check(g_eng.st.led.lockFault && FH_EventHas("MISSING_PROTECTION"), "missing stop raises FAULT_LOCK");
   FX_Cycle(1);
   FX_Check(FX_BrokerCount() == 0, "missing stop: position closed");
   FX_Check(g_eng.CurrentState() == TP_ST_FAULT_LOCK, "state is FAULT_LOCK");
   FX_Restart();
   FX_Check(g_eng.st.led.lockFault, "fault survives restart");

   // Risk overrun from an adverse fill.
   FX_Reset(1, TP_FIXED_V1);
   FX_BuildSetup(0, true, dec);
   FX_BootAt(dec - 120);
   FX_Cycle(0);
   FH_fillSlip = 0.0010;
   FH_now = dec + 5;
   FX_SetEntryQuote(0, true);
   FX_Cycle(0);
   FX_Cycle(1);
   FX_Check(g_eng.st.led.lockFault && FH_EventHas("RISK_OVERRUN"), "risk overrun raises FAULT_LOCK");
   FX_Cycle(1);
   FX_Check(FX_BrokerCount() == 0, "risk overrun: position closed");

   // Small favourable-to-tolerable slip: target recalculates from the actual fill, S0 unchanged.
   FX_Reset(1, TP_FIXED_V1);
   FX_BuildSetup(0, true, dec);
   FX_BootAt(dec - 120);
   FX_Cycle(0);
   FH_fillSlip = -0.00002;
   FH_now = dec + 5;
   FX_SetEntryQuote(0, true);
   FX_Cycle(0);
   double reqS0 = g_eng.st.intents[0].S0;
   FX_Cycle(1);
   FX_Near(g_eng.st.pos[0].S0, reqS0, 0.0000001, "S0 unchanged by the fill");
   FX_Near(g_eng.st.pos[0].D0, MathAbs(g_eng.st.pos[0].P0 - reqS0), 0.0000001, "D0 from the actual fill");
   FX_Near(FH_pos[0].tp, g_eng.st.pos[0].P0 + 2.0 * g_eng.st.pos[0].D0, 0.00002, "target recalculated from P0 and D0");

   // Unexpected manual change blocks entries.
   FX_OpenSingle(1, TP_FIXED_V1, true, dec);
   FH_pos[0].sl = FH_pos[0].sl - 0.0005;
   FX_Cycle(1);
   FX_Check(g_eng.st.led.lockFault && FH_EventHas("PROTECTION_CHANGED"), "manual stop change blocks entries");
   FX_OpenSingle(1, TP_FIXED_V1, true, dec);
   FH_pos[0].sl = 0;
   FX_Cycle(1);
   FX_Check(g_eng.st.led.lockFaultFlatten && FX_BrokerCount() == 0, "removed stop closes the position");
   // Manual close from a terminal.
   FX_OpenSingle(1, TP_FIXED_V1, true, dec);
   FH_CloseVolume(0, FH_pos[0].volume, FH_q[0].bid, true);
   FX_Cycle(1);
   FX_Check(g_eng.st.led.lockFault && FH_EventHas("MANUAL_CLOSE"), "manual close blocks entries");
   // Foreign position: fault, and never liquidated.
   FX_OpenSingle(1, TP_FIXED_V1, true, dec);
   int k = FH_OpenPosition(0, 777, true, 0.5, 1.1, 1.0, 1.2);
   int closeBefore = FH_closeCount;
   FX_Cycle(1);
   FX_Check(g_eng.st.led.lockFault && FH_EventHas("FOREIGN"), "foreign position blocks entries");
   FX_Check(FH_pos[k].active && FH_closeCount == closeBefore, "foreign position is not liquidated");
   // Foreign pending order.
   FX_OpenSingle(1, TP_FIXED_V1, true, dec);
   FH_foreignPending = 1;
   FX_Cycle(1);
   FX_Check(g_eng.st.led.lockFault, "foreign pending order blocks entries");

   // Persistence: failure blocks entry; corrupt state blocks entries.
   FX_Reset(1, TP_FIXED_V1);
   FX_BuildSetup(0, true, dec);
   FX_BootAt(dec - 120);
   FX_Cycle(0);
   FH_saveFail = true;
   FH_now = dec + 5;
   FX_SetEntryQuote(0, true);
   FX_Cycle(0);
   FX_Check(FH_sendCount == 0, "no order when the intent cannot be persisted");
   FX_Reset(1, TP_FIXED_V1);
   FX_BuildSetup(0, true, dec);
   FX_BootAt(dec - 120);
   FX_Cycle(0);
   FH_blob = StringSubstr(FH_blob, 0, StringLen(FH_blob) / 2);
   FX_Restart();
   FX_Check(g_eng.recoveryFailed && g_eng.st.led.lockFault, "truncated snapshot blocks entries");
   FH_now = dec + 5;
   FX_SetEntryQuote(0, true);
   FX_Cycle(0);
   FX_Check(FH_sendCount == 0, "incomplete recovery sends nothing");
   g_eng.ManualReview("QA reviewed corrupted snapshot");
   FX_Check(!g_eng.recoveryFailed && !g_eng.st.led.lockFault && FH_EventHas("MANUAL_REVIEW"), "recorded manual review clears the fault");
   // Config change is a new version: blocked until reviewed.
   FX_OpenSingle(1, TP_ADAPTIVE_V2, true, dec);
   g_eng.cfg.exitMode = TP_FIXED_V1;
   FX_Restart();
   FX_Check(g_eng.st.led.lockFault && FH_EventHas("CONFIG_CHANGED"), "config change blocks entries");
   FX_Check(g_eng.st.pos[0].exitMode == TP_ADAPTIVE_V2, "open trade keeps its exit mode");

   // State round trip keeps every durable field.
   FX_OpenSingle(1, TP_ADAPTIVE_V2, false, dec);
   string blob;
   TP_StateSerialize(g_eng.st, blob);
   TP_Persist copy;
   FX_Check(TP_StateDeserialize(blob, copy), "snapshot parses");
   string blob2;
   TP_StateSerialize(copy, blob2);
   FX_Check(blob == blob2, "snapshot round trip is exact");
   string bad = blob;
   int pos = StringFind(bad, "E0=");
   bad = StringSubstr(bad, 0, pos) + "E0=9" + StringSubstr(bad, pos + 4);
   FX_Check(!TP_StateDeserialize(bad, copy), "altered snapshot fails its checksum");

   // Pause blocks new entries only.
   FX_Reset(1, TP_FIXED_V1);
   FX_BuildSetup(0, true, dec);
   FX_BootAt(dec - 120);
   FX_Cycle(0);
   g_eng.SetPause(true);
   FH_now = dec + 5;
   FX_SetEntryQuote(0, true);
   FX_Cycle(0);
   FX_Check(FH_sendCount == 0 && g_eng.lastReason[0] == TP_R_PAUSED, "pause blocks new entries");
   // Pause does not disable protective exits.
   FX_OpenSingle(1, TP_ADAPTIVE_V2, true, dec);
   g_eng.SetPause(true);
   double p0 = g_eng.st.pos[0].P0, d0 = g_eng.st.pos[0].D0, s0 = g_eng.st.pos[0].S0;
   FX_Quote(0, p0 + 1.6 * d0, p0 + 1.6 * d0 + 0.00005);
   FX_Cycle(5);
   FX_Check(FH_pos[0].sl > s0, "pause keeps protection active");
   // Emergency flatten persists.
   g_eng.EmergencyFlatten("TEST");
   FX_Cycle(1);
   FX_Check(FX_BrokerCount() == 0 && g_eng.st.led.lockEmergency, "emergency flatten closes and latches");
   FX_Restart();
   FX_Check(g_eng.st.led.lockEmergency, "emergency lock survives restart");
}

// ---------- Ledger ----------
void FX_TestLedger()
{
   FX_Section("Ledger");
   TP_Config c;
   TP_Ledger l;
   TP_LedgerActivate(l, 1000, 100);
   TP_LedgerNewDay(l, 1000, 0);
   FX_Near(TP_DailyFloor(c, l), 990, 0.000001, "daily floor 0.99 E0");
   FX_Near(TP_OverallFloor(c, l), 950, 0.000001, "overall floor 0.95 H");
   TP_LedgerUpdatePeak(l, 1100);
   FX_Near(TP_OverallFloor(c, l), 1045, 0.000001, "peak 1,100 implies floor 1,045");
   TP_LedgerCashFlow(l, 200);
   FX_Near(TP_OverallFloor(c, l), 1245, 0.000001, "deposit of 200 shifts raw floor to 1,245");
   FX_Check(!TP_LedgerUpdatePeak(l, 1250), "deposit does not create a false peak");
   FX_Near(l.H, 1100, 0.000001, "drawdown is not erased by the deposit");
   FX_Near(TP_DailyFloor(c, l), 1190, 0.000001, "daily floor includes the deposit");
   FX_Near(TP_DailyNet(l, 1250), 50, 0.000001, "daily net excludes the deposit");
   TP_Ledger w;
   TP_LedgerActivate(w, 1000, 100);
   TP_LedgerNewDay(w, 1000, 0);
   TP_LedgerCashFlow(w, -300);
   FX_Near(TP_DailyNet(w, 700), 0, 0.000001, "withdrawal is not a loss");
   FX_Check(!TP_LedgerEvaluate(c, w, 700, 0), "withdrawal triggers no lock");
   FX_Near(TP_OverallFloor(c, w), 650, 0.000001, "withdrawal lowers the raw floor");

   // Engine: restart never resets the baseline. Deposits arrive through broker history.
   i64 dec = FX_Server(8, 0);
   FX_Reset(1, TP_FIXED_V1);
   FX_BuildSetup(0, true, dec);
   FX_BootAt(dec - 300);
   FX_Cycle(0);
   double e0 = g_eng.st.led.E0;
   FX_Near(e0, 10000, 0.000001, "mid-day activation reconstructs the baseline");
   FH_balance -= 50;   // a realised loss not from this bot's day would be a fault; here equity simply moves
   FX_Restart();
   FX_Near(g_eng.st.led.E0, e0, 0.000001, "restart does not reset the baseline");
   FH_balance += 50;
   FH_now += 10;
   FH_CashFlow(500);
   FX_Cycle(5);
   FX_Near(g_eng.st.led.F, 500, 0.000001, "deposit read from broker history");
   FX_Near(g_eng.st.led.Fday, 500, 0.000001, "deposit counted in Fday");
   FX_Near(g_eng.st.led.H, 10000, 0.000001, "deposit does not raise the high-water mark");
   FX_Check(!g_eng.st.led.lockFault, "balance deposit is not a fault");
   FX_Cycle(5);
   FX_Near(g_eng.st.led.F, 500, 0.000001, "deposit is counted once");
   // Credit or correction blocks entries.
   FH_AddDeal(0, -1, 0, TP_DEAL_OTHER, false, false, 0, 0, 25);
   FX_Cycle(5);
   FX_Check(g_eng.st.led.lockFault && FH_EventHas("AMBIGUOUS_ADJUSTMENT"), "ambiguous adjustment blocks entries");

   // Live midnight crossing.
   FX_Reset(1, TP_FIXED_V1);
   FX_BuildSetup(0, true, dec);
   i64 nextMid = TP_FloorBar(dec, TP_DAY_SEC) + TP_DAY_SEC;
   FX_BootAt(nextMid - 120);
   FX_Cycle(0);
   g_eng.st.led.consecLosses = 2;
   g_eng.st.led.entriesToday = 4;
   FX_Cycle(60);
   FH_balance = 10100;
   FH_now = nextMid + 5;
   FX_Cycle(0);
   FX_Near(g_eng.st.led.E0, 10100, 0.000001, "verified midnight stores raw equity");
   FX_Check(g_eng.st.led.consecLosses == 0 && g_eng.st.led.entriesToday == 0, "midnight resets daily counters");
   FX_Check(g_eng.st.led.dayValid, "live crossing is verified");

   // Missed boundary over a weekend with the EA offline: reconstructed from the ledger.
   FX_Reset(1, TP_FIXED_V1);
   FX_BuildSetup(0, true, dec);
   FX_BootAt(FX_Server(9, 0));
   FX_Cycle(0);
   FX_Restart();
   FH_now = TP_Epoch(2026, 3, 9, 3, 0, 0) + FX_OFFSET;   // Monday
   FX_Cycle(0);
   FX_Check(g_eng.st.led.dayValid, "weekend gap with flat book reconstructs the day");
   FX_Near(g_eng.st.led.E0, 10000, 0.000001, "reconstructed E0");

   // Position spanning midnight while offline: cannot be proven, so entries wait.
   FX_OpenSingle(1, TP_FIXED_V1, true, dec);
   FH_now = TP_FloorBar(dec, TP_DAY_SEC) + TP_DAY_SEC + 3 * 3600;
   FH_pos[0].sl = FH_pos[0].sl;
   FX_Quote(0, FH_q[0].bid, FH_q[0].ask);
   g_eng.st.lastCycle = dec;
   FX_Cycle(0);
   FX_Check(!g_eng.st.led.dayValid, "position across a missed midnight leaves the day unverified");
   FX_Check(g_eng.EntryGate(FH_now) != TP_R_OK, "unverified day blocks entries");
   // Overall and fault locks survive a new day.
   FX_Reset(1, TP_FIXED_V1);
   FX_BuildSetup(0, true, dec);
   FX_BootAt(nextMid - 120);
   FX_Cycle(0);
   g_eng.st.led.lockOverall = true; g_eng.st.led.reasonOverall = "TEST";
   g_eng.st.led.lockFault = true; g_eng.st.led.reasonFault = "TEST";
   g_eng.st.led.lockDaily = true; g_eng.st.led.reasonDaily = "TEST";
   FX_Cycle(60);
   FH_now = nextMid + 5;
   FX_Cycle(0);
   FX_Check(!g_eng.st.led.lockDaily, "new day clears the daily lock");
   FX_Check(g_eng.st.led.lockOverall && g_eng.st.led.lockFault, "new day clears neither overall nor fault locks");
   g_eng.ManualReview("QA signed off");
   FX_Check(!g_eng.st.led.lockOverall && !g_eng.st.led.lockFault, "manual review clears them");
   g_eng.st.led.lockOverall = true;
   g_eng.ManualReview("QA signed off");
   FX_Check(g_eng.st.led.lockOverall, "the same review note cannot be reused");
}

// ---------- Shutdowns ----------
void FX_TestShutdowns()
{
   FX_Section("Shutdowns");
   TP_Config c;
   TP_Ledger l;
   TP_LedgerActivate(l, 1000, 100);
   TP_LedgerNewDay(l, 1000, 0);
   FX_Check(!TP_LedgerEvaluate(c, l, 990.01, 0), "just above the floor is fine");
   FX_Check(TP_LedgerEvaluate(c, l, 990, 0) && l.lockDaily && l.reasonDaily == "DAILY_LOSS", "equity at the floor latches");
   TP_LedgerEvaluate(c, l, 1020, 0);
   FX_Check(l.lockDaily, "daily lock stays latched when equity recovers");

   TP_Ledger s;
   TP_LedgerActivate(s, 1000, 100);
   TP_LedgerNewDay(s, 1000, 0);
   TP_LedgerPositionClosed(s, -1);
   TP_LedgerPositionClosed(s, -1);
   TP_LedgerPositionClosed(s, 0);
   FX_Check(s.consecLosses == 2, "zero does not reset the streak");
   TP_LedgerPositionClosed(s, 1);
   FX_Check(s.consecLosses == 0, "positive resets the streak");
   TP_LedgerPositionClosed(s, -1);
   TP_LedgerPositionClosed(s, -1);
   TP_LedgerPositionClosed(s, -1);
   TP_LedgerEvaluate(c, s, 999, 0);
   FX_Check(s.lockDaily && s.reasonDaily == "CONSECUTIVE_LOSSES", "three net losses latch");

   // Profit threshold.
   TP_Ledger p;
   TP_LedgerActivate(p, 1000, 100);
   TP_LedgerNewDay(p, 1000, 0);
   FX_Check(!TP_LedgerEvaluate(c, p, 1100, 0) && !p.lockDaily, "disabled profit threshold never triggers");
   c.profitEnabled = true;
   FX_Check(!TP_LedgerEvaluate(c, p, 1050.5, 1) && !p.lockDaily, "enabled threshold reserves exit costs");
   FX_Check(TP_LedgerEvaluate(c, p, 1051, 1) && p.reasonDaily == "PROFIT_SHUTDOWN", "enabled threshold latches");

   // Overall lock.
   TP_Config c2;
   TP_Ledger o;
   TP_LedgerActivate(o, 1000, 100);
   TP_LedgerNewDay(o, 1000, 0);
   TP_LedgerEvaluate(c2, o, 950, 0);
   FX_Check(o.lockOverall, "overall floor latches");

   // Daily loss includes floating PnL at the engine, and flattens.
   i64 dec = FX_Server(8, 0);
   FX_OpenSingle(1, TP_FIXED_V1, true, dec);
   double p0 = g_eng.st.pos[0].P0;
   FH_pos[0].sl = 0.5;                        // stay open past the stop for this check
   g_eng.st.pos[0].curSL = 0.5;
   FH_pos[0].volume = 5.0; g_eng.st.pos[0].volume = 5.0; g_eng.st.pos[0].maxVolume = 5.0; g_eng.st.pos[0].plannedVolume = 5.0;
   FX_Quote(0, p0 - 0.0021, p0 - 0.00205);    // 5 lots x 21 pips = about -1050 floating
   FX_Cycle(1);
   FX_Check(g_eng.st.led.lockDaily && g_eng.st.led.reasonDaily == "DAILY_LOSS", "floating loss triggers the daily lock");
   FX_Check(FX_BrokerCount() == 0, "daily lock flattens");
   FX_Check(g_eng.EntryGate(FH_now) == TP_R_LOCKED, "daily lock blocks entries");

   // Three net losses at the engine: bot positions stopped out.
   for(int run = 0; run < 1; run++)
   {
      FX_Reset(1, TP_FIXED_V1);
      FX_BootAt(dec - 120);
      FX_Cycle(0);
      for(int t = 0; t < 3; t++)
      {
         i64 d = dec + t * 3600;
         FX_BuildSetup(0, true, d);
         FH_now = d + 5;
         FX_SetEntryQuote(0, true);
         FX_Cycle(0);
         FX_Cycle(1);
         FX_Check(FX_BrokerCount() == 1, "loss sequence entry " + TP_I(t + 1));
         double sl = FH_pos[0].sl;
         FX_Quote(0, sl - 0.00001, sl + 0.00004);
         FX_Cycle(1);
         FX_Cycle(1);
      }
      FX_Check(g_eng.st.led.consecLosses == 3, "three stop-outs counted, net of commission");
      FX_Check(g_eng.st.led.lockDaily && g_eng.st.led.reasonDaily == "CONSECUTIVE_LOSSES", "three stop-outs latch the daily lock");
      FX_Check(FH_tradeRows == 3, "ledger has three rows");
      i64 d4 = dec + 3 * 3600;
      FX_BuildSetup(0, true, d4);
      FH_now = d4 + 5;
      FX_SetEntryQuote(0, true);
      int sends = FH_sendCount;
      FX_Cycle(0);
      FX_Check(FH_sendCount == sends, "no entry after the streak lock");
   }

   // Ten entries block the eleventh, and open positions keep being managed.
   FX_Reset(1, TP_FIXED_V1);
   FX_BuildSetup(0, true, dec);
   FX_BootAt(dec - 120);
   FX_Cycle(0);
   g_eng.st.led.entriesToday = 10;
   FH_now = dec + 5;
   FX_SetEntryQuote(0, true);
   FX_Cycle(0);
   FX_Check(FH_sendCount == 0 && g_eng.lastReason[0] == TP_R_MAX_ENTRIES, "ten entries block the eleventh");
   FX_Check(!g_eng.st.led.lockDaily, "entry cap is not a shutdown");

   // 16:00 flatten; session lock; next session opens again.
   FX_OpenSingle(1, TP_FIXED_V1, true, dec);
   FH_now = FX_Server(15, 59);
   FX_Cycle(0);
   FX_Check(FX_BrokerCount() == 1, "still open at 15:59 UTC");
   FH_now = FX_Server(16, 0);
   FX_Cycle(0);
   FX_Check(FX_BrokerCount() == 0, "flattened at 16:00 UTC");
   FX_Cycle(1);
   FX_Check(g_eng.ActivePositions() == 0 && !g_eng.st.led.flattenPending, "flat only after broker confirmation");
   FX_Check(g_eng.SessionLocked(FH_now), "SESSION_LOCK active after the flatten");
   FX_Check(!g_eng.SessionLocked(TP_Epoch(2026, 3, 5, 8, 0, 0) + FX_OFFSET), "next session is clear");

   // Disconnection: protection stays, FLATTEN_PENDING persists across midnight, then retries.
   FX_OpenSingle(1, TP_FIXED_V1, true, dec);
   double brokerSL = FH_pos[0].sl;
   FH_connected = false;
   FH_now = FX_Server(16, 0);
   FX_Cycle(0);
   FX_Check(g_eng.st.led.flattenPending && FX_BrokerCount() == 1, "disconnected at cutoff: FLATTEN_PENDING and still open");
   FX_Check(FH_pos[0].sl == brokerSL, "broker protection retained");
   FX_Check(g_eng.CurrentState() == TP_ST_FLATTEN_PENDING, "not reported flat");
   FX_Restart();
   FX_Check(g_eng.st.led.flattenPending, "FLATTEN_PENDING survives restart");
   FH_now = TP_FloorBar(FX_Server(16, 0), TP_DAY_SEC) + TP_DAY_SEC + 60;
   g_eng.st.lastCycle = FH_now - 90;
   FX_Cycle(0);
   FX_Check(g_eng.st.led.flattenPending && FX_BrokerCount() == 1, "closure stays pending across midnight");
   FH_connected = true;
   FX_Cycle(1);
   FX_Cycle(1);
   FX_Check(FX_BrokerCount() == 0 && !g_eng.st.led.flattenPending, "reconnect closes the position, then reports flat");

   // Market closed: same retention, retries after rejection.
   FX_OpenSingle(1, TP_FIXED_V1, true, dec);
   FH_closeMode = 1;
   FH_now = FX_Server(16, 0);
   FX_Cycle(0);
   FX_Check(FX_BrokerCount() == 1 && g_eng.st.led.flattenPending && FH_alerts > 0, "market closed: pending with an alert");
   int c1 = FH_closeCount;
   FX_Cycle(1);
   FX_Check(FH_closeCount == c1, "retry waits for reconciliation interval");
   FX_Cycle(2);
   FX_Check(FH_closeCount == c1 + 1, "retries after the interval");
   FH_closeMode = 0;
   FX_Cycle(2);
   FX_Cycle(1);
   FX_Check(FX_BrokerCount() == 0 && !g_eng.st.led.flattenPending, "closes once the market opens");
}

// ---------- Boundaries found by mutation testing ----------
void FX_SetH1Close(int shift, double c, bool buy)
{
   int n = FH_h1[0].n;
   double m = FX_Mirror(c, 1.1, buy);
   FH_h1[0].b[n - shift].c = m;
   FH_h1[0].b[n - shift].o = m;
   FH_h1[0].b[n - shift].h = m + 0.0003;
   FH_h1[0].b[n - shift].l = m - 0.0003;
}

void FX_WidenAsian(bool buy)
{
   for(int i = FH_m15[0].n - 1; i >= 0; i--)
   {
      i64 uu = FH_m15[0].b[i].t - FX_OFFSET;
      if(TP_UtcDay(uu) != TP_UtcDay(FX_Utc(0, 0))) break;
      if(TP_SecOfDay(uu) == 3 * 3600)
      {
         if(buy) { FH_m15[0].b[i].h = 1.1 + 6.0 * 0.0001; FH_m15[0].b[i].l = 1.1 - 24.0 * 0.0001; }
         else { FH_m15[0].b[i].l = 1.1 - 6.0 * 0.0001; FH_m15[0].b[i].h = 1.1 + 24.0 * 0.0001; }
      }
   }
}

void FX_Ready(int phase, int mode, i64 dec)
{
   FX_Reset(phase, mode);
   FX_BuildSetup(0, true, dec);
   FX_BootAt(dec - 120);
   FX_Cycle(0);
   FH_now = dec + 5;
}

void FX_TestBoundaries()
{
   FX_Section("Boundaries");
   i64 dec = FX_Server(8, 0);
   double u = 0.0001;
   double p = 1.1;

   for(int dir = 0; dir < 2; dir++)
   {
      bool buy = (dir == 0);
      // Slope: price and EMAs still aligned, but EMA50 is falling.
      FX_Reset(1, TP_FIXED_V1);
      FX_BuildSetup(0, buy, dec);
      for(int j = 1; j <= 5; j++) FX_SetH1Close(j, p - 60 * u, buy);
      FX_PrepareMarket(0, dec);
      int nh = g_m.h1.n;
      double c1 = g_m.h1.b[nh - 1].c, e50 = g_m.ema50h.v[nh - 1], e50p = g_m.ema50h.v[nh - 4], e200 = g_m.ema200h.v[nh - 1];
      if(buy) FX_Check(c1 > e200 && e50 > e200 && e50 < e50p, "slope case is set up as intended (buy)");
      else FX_Check(c1 < e200 && e50 < e200 && e50 > e50p, "slope case is set up as intended (sell)");
      FX_Check(TP_H1Bias(g_m) == 0, "EMA50 slope against the trend gives no bias");

      // Close filter: EMA50 aligned and rising, but Close[1] is on the wrong side of EMA200.
      FX_Reset(1, TP_FIXED_V1);
      FX_BuildSetup(0, buy, dec);
      FX_SetH1Close(3, p + 1000 * u, buy);
      FX_SetH1Close(2, p + 1000 * u, buy);
      FX_SetH1Close(1, p - 400 * u, buy);
      FX_PrepareMarket(0, dec);
      nh = g_m.h1.n;
      c1 = g_m.h1.b[nh - 1].c; e50 = g_m.ema50h.v[nh - 1]; e50p = g_m.ema50h.v[nh - 4]; e200 = g_m.ema200h.v[nh - 1];
      if(buy) FX_Check(c1 < e200 && e50 > e200 && e50 > e50p, "close-filter case is set up as intended (buy)");
      else FX_Check(c1 > e200 && e50 < e200 && e50 < e50p, "close-filter case is set up as intended (sell)");
      FX_Check(TP_H1Bias(g_m) == 0, "Close[1] on the wrong side of EMA200 gives no bias");

      // London window edges with a valid range.
      FX_Reset(1, TP_FIXED_V1);
      FX_BuildSetup(0, buy, FX_Server(10, 0));
      FX_WidenAsian(buy);
      FX_PrepareMarket(0, FX_Server(10, 0));
      TP_Signal w1;
      TP_EvalSignal(g_eng.cfg, g_m, g_eng.clk, TP_LONDON_BREAK_V1, FX_Server(10, 0), w1);
      FX_Check(w1.valid, "LONDON_BREAK candle opening 09:45 UTC qualifies");
      FX_Reset(1, TP_FIXED_V1);
      FX_BuildSetup(0, buy, FX_Server(10, 15));
      FX_WidenAsian(buy);
      FX_PrepareMarket(0, FX_Server(10, 15));
      TP_Signal w2;
      TP_EvalSignal(g_eng.cfg, g_m, g_eng.clk, TP_LONDON_BREAK_V1, FX_Server(10, 15), w2);
      FX_Check(!w2.valid, "LONDON_BREAK candle opening 10:00 UTC does not qualify, even with a valid range");
   }

   // Sell equality mirror: Close[1] == Low[2] is not a confirmation.
   FX_Reset(1, TP_FIXED_V1);
   FX_BuildSetup(0, false, dec);
   FH_m15[0].b[FH_m15[0].n - 1].c = FH_m15[0].b[FH_m15[0].n - 2].l;
   FX_PrepareMarket(0, dec);
   TP_Signal se;
   TP_EvalSignal(g_eng.cfg, g_m, g_eng.clk, TP_PULLBACK_V1, dec, se);
   FX_Check(!se.valid, "Close[1] == Low[2] does not confirm");

   // Partial not before +2R.
   TP_ManagedPos m;
   TP_ExitInput in;
   TP_ExitAction a;
   FX_Pos(m, true, TP_PARTIAL_TRAIL_V1);
   FX_ExitInput(in, 1.1039, 1.1040);
   TP_EvalExit(m, in, a);
   FX_Check(!a.partial && m.partialState == 0, "no partial at +1.95R");
   FX_Pos(m, false, TP_PARTIAL_TRAIL_V1);
   FX_ExitInput(in, 1.0960, 1.0961);
   TP_EvalExit(m, in, a);
   FX_Check(!a.partial && m.partialState == 0, "sell: no partial at +1.95R on Ask");

   // Drift through the engine.
   FX_Ready(1, TP_FIXED_V1, dec);
   FX_Quote(0, p + 8.5 * u, p + 9.0 * u);
   FX_Cycle(0);
   FX_Check(FH_sendCount == 0 && g_eng.lastReason[0] == TP_R_DRIFT, "adverse drift blocks entry");

   // Phase 1 spread limit: 1.5 pips passes that filter, above it rejects.
   FX_Ready(1, TP_FIXED_V1, dec);
   FX_Quote(0, p + 5.6 * u, p + 7.6 * u);
   FX_Cycle(0);
   FX_Check(FH_sendCount == 0 && g_eng.lastReason[0] == TP_R_SPREAD, "spread above 1.5 pips rejected");
   FX_Ready(1, TP_FIXED_V1, dec);
   FX_Quote(0, p + 6.0 * u, p + 7.5 * u);
   FX_Cycle(0);
   FX_Check(g_eng.lastReason[0] != TP_R_SPREAD, "spread of exactly 1.5 pips passes the spread filter");

   // Phase 2 spread limit: 1.5 times the symbol's own median (0.5 pip here).
   FX_Ready(2, TP_FIXED_V1, dec);
   FX_Quote(0, p + 6.7 * u, p + 7.5 * u);
   FX_Cycle(0);
   FX_Check(FH_sendCount == 0 && g_eng.lastReason[0] == TP_R_SPREAD, "spread above 1.5x own median rejected");
   FX_Ready(2, TP_FIXED_V1, dec);
   FX_Quote(0, p + 6.75 * u, p + 7.5 * u);
   FX_Cycle(0);
   FX_Check(FH_sendCount == 1, "spread at 1.5x own median passes");

   // Cooldown through the engine.
   FX_OpenSingle(1, TP_FIXED_V1, true, dec);
   double sl = FH_pos[0].sl;
   FX_Quote(0, sl - 0.00001, sl + 0.00004);
   FX_Cycle(1);
   FX_Check(FX_BrokerCount() == 0 && g_eng.ActivePositions() == 0, "stopped out");
   FX_BuildSetup(0, true, dec + 900);
   FH_now = dec + 905;
   FX_SetEntryQuote(0, true);
   int sends = FH_sendCount;
   FX_Cycle(0);
   FX_Check(FH_sendCount == sends && g_eng.lastReason[0] == TP_R_COOLDOWN, "next bar is inside the cooldown");
   FX_BuildSetup(0, true, dec + 1800);
   FH_now = dec + 1805;
   FX_SetEntryQuote(0, true);
   FX_Cycle(0);
   FX_Check(FH_sendCount == sends + 1, "entry allowed after one complete candle");

   // Consumed bar is the only guard here: first look fails a filter, later look would pass.
   FX_Ready(1, TP_FIXED_V1, dec);
   FX_SetEntryQuote(0, true);
   FH_q[0].time = dec - 3;
   g_eng.Cycle();
   FX_Check(g_eng.lastReason[0] == TP_R_QUOTE_STALE, "first look at the bar is skipped");
   FH_now = dec + 7;
   FX_SetEntryQuote(0, true);
   FX_Cycle(0);
   FX_Check(FH_sendCount == 0, "a skipped bar stays consumed");
   // The same, across a restart.
   FX_Ready(1, TP_FIXED_V1, dec);
   FX_SetEntryQuote(0, true);
   FH_q[0].time = dec - 3;
   g_eng.Cycle();
   FX_Restart();
   FH_now = dec + 7;
   FX_SetEntryQuote(0, true);
   FX_Cycle(0);
   FX_Check(FH_sendCount == 0, "consumed bar survives restart");

   // Signal key is the only guard here: the consumed marker is lost, the key must still block.
   FX_Ready(1, TP_FIXED_V1, dec);
   FX_SetEntryQuote(0, true);
   FH_sendMode = FH_SEND_REJECT;
   FX_Cycle(0);
   FX_Check(FH_sendCount == 1, "first attempt sent");
   FX_Restart();
   g_eng.st.consumed[0] = 0;
   FH_sendMode = FH_SEND_NORMAL;
   FH_now = dec + 7;
   FX_SetEntryQuote(0, true);
   FX_Cycle(0);
   FX_Check(FH_sendCount == 1 && g_eng.lastReason[0] == TP_R_DUPLICATE, "signal key survives restart and blocks a duplicate");

   // High-water mark survives restart.
   FX_Ready(1, TP_FIXED_V1, dec);
   FH_balance = 10800;
   FX_Cycle(1);
   FX_Near(g_eng.st.led.H, 10800, 0.000001, "peak updated");
   FX_Restart();
   FX_Near(g_eng.st.led.H, 10800, 0.000001, "peak survives restart");

   // Other positions reduce the budget.
   FX_PortfolioOpen(1, 0, 0, 0);
   FX_Check(FX_BrokerCount() == 1, "first portfolio position open");
   g_eng.st.pos[0].estRisk = 60;
   i64 d2 = dec + 900;
   FX_BuildSetup(1, true, d2);
   FH_now = d2 + 5;
   FX_SetEntryQuote(1, true);
   FX_Cycle(0);
   FX_Cycle(1);
   int k2 = g_eng.FindPosBySymbol(1);
   FX_Check(k2 >= 0, "second portfolio position open");
   if(k2 >= 0) FX_Near(g_eng.st.pos[k2].plannedBudget, 15, 0.1, "budget reduced by the open risk of other positions");

   // Acknowledged but unapplied modification: no duplicates, then one retry after reconciling.
   FX_OpenSingle(1, TP_ADAPTIVE_V2, true, dec);
   double p0 = g_eng.st.pos[0].P0, d0 = g_eng.st.pos[0].D0, s0 = g_eng.st.pos[0].S0;
   FH_modifyMode = 3;
   int mods = FH_modifyCount;
   FX_Quote(0, p0 + 1.6 * d0, p0 + 1.6 * d0 + 0.00005);
   FX_Cycle(1);
   FX_Check(FH_modifyCount == mods + 1, "one modification sent");
   FX_Cycle(1);
   FX_Cycle(1);
   FX_Check(FH_modifyCount == mods + 1, "no duplicate on the next ticks");
   FX_Check(FH_pos[0].sl == s0 && !g_eng.st.led.lockFault, "old stop remains, no fault while waiting");
   FX_Cycle(2);
   FX_Check(FH_modifyCount == mods + 2, "retried only after the reconcile interval");

   // Foreign position with no new deal (opened before activation): the position scan alone must catch it.
   FX_OpenSingle(1, TP_FIXED_V1, true, dec);
   double balanceBefore = FH_balance;
   int kf = FH_OpenPosition(0, 777, true, 0.5, 1.1, 1.0, 1.2);
   FH_nDeals--;
   FH_balance = balanceBefore;
   int closeBefore = FH_closeCount;
   FX_Cycle(1);
   FX_Check(g_eng.st.led.lockFault && FH_EventHas("FOREIGN_POSITION"), "foreign position found by the position scan");
   FX_Check(FH_pos[kf].active && FH_closeCount == closeBefore, "that position is left alone");
}

// ---------- Research version 4.0: TREND_D1_V1 ----------
i64 FX_DAY = 0;   // set in FX_TestTrendD1: server midnight, Wednesday 4 March 2026

void FX_D1Config(int strat)
{
   g_eng.cfg.strategies[0] = strat;
   g_eng.cfg.nStrategies = 1;
   g_eng.cfg.exitMode = TP_CHANDELIER_V1;
   g_eng.cfg.volConf = false;
   g_eng.cfg.holdOvernight = true;
   g_eng.cfg.dailyLockFlatten = false;
   g_eng.cfg.minLotOverallLock = true;
   g_eng.cfg.overrunTol = 0.05;
}

// mode 0: steady trend into 'today' (close 10 units a day, true range 13 units, so ATR20 = 13 units).
// mode 1: long fall, 59 flat days, then a jump above the 50-day high that stays below EMA200.
void FX_BuildD1(int s, bool isBuy, i64 today, int count, int mode)
{
   double u = FX_Unit(s);
   double p = FX_Pivot(s);
   FH_d1[s].n = 0;
   i64 tb[600];
   int c = 0;
   i64 t = today - TP_DAY_SEC;
   while(c < count)
   {
      int w = TP_Weekday(t);
      if(w >= 1 && w <= 5) { tb[c] = t; c++; }
      t -= TP_DAY_SEC;
   }
   for(int i = count - 1; i >= 0; i--)
   {
      double cl = p - i * 10.0 * u;
      double o = cl - 5.0 * u;
      if(mode == 1)
      {
         if(i >= 60) cl = p + (i - 59) * 3.0 * u;
         else if(i >= 1) cl = p;
         else cl = p + 10.0 * u;
         o = cl;
      }
      FX_SetBar(FH_d1[s].b[FH_d1[s].n], tb[i], o, cl + 3.0 * u, cl - 3.0 * u, cl, p, isBuy, 1000, 5);
      FH_d1[s].n++;
   }
}

void FX_AddD1(int s, i64 t, double o, double h, double l, double c)
{
   TP_Bar b;
   b.t = t; b.o = o; b.h = h; b.l = l; b.c = c; b.tv = 1000; b.spreadPts = 5;
   FH_d1[s].b[FH_d1[s].n] = b;
   FH_d1[s].n++;
}

void FX_D1Quote(int s, bool isBuy)
{
   double u = FX_Unit(s);
   double p = FX_Pivot(s);
   if(isBuy) FX_Quote(s, p, p + 0.5 * u);
   else FX_Quote(s, p - 0.5 * u, p);
}

void FX_PrepareD1(int s, i64 now)
{
   Host_CopyBars(s, TP_DAY_SEC, 600, g_m.d1);
   TP_BuildMarketD1(g_m, now);
}

// Booted at 01:00 server, before the entry window opens.
void FX_D1Ready(int strat, bool isBuy)
{
   FX_Reset(1, TP_CHANDELIER_V1);
   FX_D1Config(strat);
   FX_BuildD1(0, isBuy, FX_DAY, 400, 0);
   FX_BootAt(FX_DAY + 3600);
   FX_D1Quote(0, isBuy);
   FX_Cycle(0);
}

void FX_D1Open(int strat, bool isBuy)
{
   FX_D1Ready(strat, isBuy);
   FH_now = FX_DAY + 7205;
   FX_D1Quote(0, isBuy);
   FX_Cycle(0);
   FX_Cycle(1);
}

void FX_TestTrendD1()
{
   FX_Section("TREND_D1_V1 (research version 4.0)");
   FX_DAY = TP_Epoch(2026, 3, 4, 0, 0, 0);
   double u = 0.0001;
   double p = 1.1;
   i64 at0205 = FX_DAY + 7205;

   for(int dir = 0; dir < 2; dir++)
   {
      bool buy = (dir == 0);
      string side = buy ? " (buy)" : " (sell)";
      FX_Reset(1, TP_CHANDELIER_V1);
      FX_D1Config(TP_TREND_D1_V1);
      FX_BuildD1(0, buy, FX_DAY, 400, 0);
      FX_PrepareD1(0, at0205);
      TP_Signal sg;
      TP_EvalTrendD1(g_eng.cfg, g_m, TP_TREND_D1_V1, at0205, sg);
      FX_Check(sg.valid && sg.isBuy == buy, "50-day breakout with the EMA200 filter signals" + side);
      FX_Near(sg.atr, 13 * u, 0.0000001, "ATR20 Wilder on D1" + side);
      FX_Near(buy ? sg.high1 : sg.low1, buy ? p - 7 * u : p + 7 * u, 0.0000001, "breakout level from bars 2 to 51" + side);
      TP_Geometry g;
      double entry = buy ? p + 0.5 * u : p - 0.5 * u;
      TP_CalcGeometryTrend(buy, sg.atr, 3.0, entry, FH_spec[0], g);
      FX_Near(g.S0, buy ? p - 38.5 * u : p + 38.5 * u, 0.0000001, "initial stop 3 ATR from entry" + side);
      FX_Near(MathAbs(g.target - entry), 20 * g.D, 0.00002, "20R catastrophe cap" + side);

      // Forming D1 bar is never read.
      FX_AddD1(0, FX_DAY, 5, 9, 0.1, 0.2);
      FX_PrepareD1(0, at0205);
      TP_Signal sf;
      TP_EvalTrendD1(g_eng.cfg, g_m, TP_TREND_D1_V1, at0205, sf);
      FX_Check(sf.valid == sg.valid && sf.close1 == sg.close1 && sf.atr == sg.atr, "forming D1 bar ignored" + side);

      // Strict inequality: a close exactly at the breakout level does not signal.
      FX_Reset(1, TP_CHANDELIER_V1);
      FX_D1Config(TP_TREND_D1_V1);
      FX_BuildD1(0, buy, FX_DAY, 400, 0);
      int n = FH_d1[0].n;
      FH_d1[0].b[n - 1].c = buy ? FH_d1[0].b[n - 2].h : FH_d1[0].b[n - 2].l;
      FX_PrepareD1(0, at0205);
      TP_Signal se;
      TP_EvalTrendD1(g_eng.cfg, g_m, TP_TREND_D1_V1, at0205, se);
      FX_Check(!se.valid, "close equal to the 50-day extreme does not signal" + side);

      // EMA200 filter.
      FX_Reset(1, TP_CHANDELIER_V1);
      FX_D1Config(TP_TREND_D1_V1);
      FX_BuildD1(0, buy, FX_DAY, 400, 1);
      FX_PrepareD1(0, at0205);
      int nm = g_m.d1.n;
      bool brokeOut = buy ? (g_m.d1.b[nm - 1].c > g_m.d1.b[nm - 2].h) : (g_m.d1.b[nm - 1].c < g_m.d1.b[nm - 2].l);
      bool wrongSideOfEma = buy ? (g_m.d1.b[nm - 1].c < g_m.ema200d1.v[nm - 1]) : (g_m.d1.b[nm - 1].c > g_m.ema200d1.v[nm - 1]);
      FX_Check(brokeOut && wrongSideOfEma, "EMA200 case is set up as intended" + side);
      TP_Signal sm;
      TP_EvalTrendD1(g_eng.cfg, g_m, TP_TREND_D1_V1, at0205, sm);
      FX_Check(!sm.valid, "breakout against EMA200 does not signal" + side);

      // SLOW challenger: 100-day lookback, 4 ATR.
      FX_Reset(1, TP_CHANDELIER_V1);
      FX_D1Config(TP_TREND_D1_SLOW);
      FX_BuildD1(0, buy, FX_DAY, 400, 0);
      n = FH_d1[0].n;
      if(buy) FH_d1[0].b[n - 80].h = p + 50 * u; else FH_d1[0].b[n - 80].l = p - 50 * u;
      FX_PrepareD1(0, at0205);
      TP_Signal v1, slow;
      TP_EvalTrendD1(g_eng.cfg, g_m, TP_TREND_D1_V1, at0205, v1);
      TP_EvalTrendD1(g_eng.cfg, g_m, TP_TREND_D1_SLOW, at0205, slow);
      FX_Check(v1.valid && !slow.valid, "SLOW uses the 100-day extreme, V1 the 50-day" + side);
   }
   // The window is exactly bars 2 to 51: an extreme on bar 51 counts, one on bar 52 does not.
   for(int dir = 0; dir < 2; dir++)
   {
      bool buy = (dir == 0);
      for(int shift = 51; shift <= 52; shift++)
      {
         FX_Reset(1, TP_CHANDELIER_V1);
         FX_D1Config(TP_TREND_D1_V1);
         FX_BuildD1(0, buy, FX_DAY, 400, 0);
         int nn = FH_d1[0].n;
         if(buy) FH_d1[0].b[nn - shift].h = p + 1 * u; else FH_d1[0].b[nn - shift].l = p - 1 * u;
         FX_PrepareD1(0, at0205);
         TP_Signal sw;
         TP_EvalTrendD1(g_eng.cfg, g_m, TP_TREND_D1_V1, at0205, sw);
         if(shift == 51) FX_Check(!sw.valid, "an extreme on bar 51 is inside the 50-day window");
         else FX_Check(sw.valid, "an extreme on bar 52 is outside the 50-day window");
      }
   }
   // Stop rounding on a value between ticks: buys down, sells up, so risk is never understated.
   TP_Geometry gr;
   TP_CalcGeometryTrend(true, 0.00133333, 3.0, 1.10005, FH_spec[0], gr);
   FX_Near(gr.S0, 1.09605, 0.0000001, "trend buy stop rounds down");
   TP_CalcGeometryTrend(false, 0.00133333, 3.0, 1.10005, FH_spec[0], gr);
   FX_Near(gr.S0, 1.10405, 0.0000001, "trend sell stop rounds up");
   FX_Check(TP_D1AtrMult(g_eng.cfg, TP_TREND_D1_SLOW) == 4.0 && TP_D1AtrMult(g_eng.cfg, TP_TREND_D1_V1) == 3.0, "SLOW uses 4 ATR, V1 3 ATR");

   // Data checks.
   FX_Reset(1, TP_CHANDELIER_V1);
   FX_D1Config(TP_TREND_D1_V1);
   FX_BuildD1(0, true, FX_DAY, 250, 0);
   FX_PrepareD1(0, at0205);
   TP_Signal sd;
   TP_EvalTrendD1(g_eng.cfg, g_m, TP_TREND_D1_V1, at0205, sd);
   FX_Check(!sd.valid && sd.reason == TP_R_DATA_MISSING, "fewer than 260 D1 bars blocks");
   FX_BuildD1(0, true, FX_DAY, 400, 0);
   FX_PrepareD1(0, FX_DAY + 6 * TP_DAY_SEC);
   TP_Signal ss;
   TP_EvalTrendD1(g_eng.cfg, g_m, TP_TREND_D1_V1, FX_DAY + 6 * TP_DAY_SEC, ss);
   FX_Check(!ss.valid && ss.reason == TP_R_DATA_STALE, "stale D1 history blocks");

   // Entry window: not before 02:00 server, enters at 02:00, geometry and broker protection.
   FX_D1Ready(TP_TREND_D1_V1, true);
   FH_now = FX_DAY + 5400;
   FX_Cycle(0);
   FX_Check(FH_sendCount == 0, "no entry before 02:00 server");
   FH_now = at0205;
   FX_D1Quote(0, true);
   FX_Cycle(0);
   FX_Cycle(1);
   FX_Check(FX_BrokerCount() == 1 && FH_sendCount == 1, "enters inside the window");
   FX_Check(g_eng.st.pos[0].exitMode == TP_CHANDELIER_V1 && g_eng.st.pos[0].strat == TP_TREND_D1_V1, "position carries CHANDELIER_V1 and the strategy");
   FX_Near(FH_pos[0].sl, p - 38.5 * u, 0.0000001, "broker stop at 3 ATR");
   FX_Near(FH_pos[0].tp - FH_pos[0].priceOpen, 20.0 * (FH_pos[0].priceOpen - FH_pos[0].sl), 0.00002, "broker TP at the 20R cap");
   FX_Check(g_eng.st.pos[0].plannedBudget <= 25.0 + 0.0000001 && g_eng.st.pos[0].estRisk <= 25.0 + 0.0000001, "0.25% risk including costs");
   FX_Check(StringFind(g_eng.st.pos[0].key, "TREND_D1_V1") >= 0, "signal key carries the strategy");
   FX_Cycle(900);
   FX_Cycle(900);
   FX_Check(FH_sendCount == 1, "one entry per day");

   // Window end: a first look at 06:00 consumes the day; next day's signal can enter.
   FX_D1Ready(TP_TREND_D1_V1, true);
   FH_now = FX_DAY + 6 * 3600 + 5;
   FX_D1Quote(0, true);
   FX_Cycle(0);
   FX_Check(FH_sendCount == 0 && g_eng.lastReason[0] == TP_R_OUTSIDE_WINDOW, "06:00 is outside the window");
   FX_Check(g_eng.st.consumedDay[0] == FX_DAY, "the day is consumed at the window end");
   FH_now = FX_DAY + TP_DAY_SEC + 7205;
   FX_BuildD1(0, true, FX_DAY + TP_DAY_SEC, 400, 0);
   FX_D1Quote(0, true);
   FX_Cycle(0);
   FX_Check(FH_sendCount == 1, "next day's signal is evaluated afresh");

   // Retry within the window after a temporary block.
   FX_D1Ready(TP_TREND_D1_V1, true);
   TP_NewsAdd(g_eng.news, FX_DAY + 7800 - FX_OFFSET, "USD");   // 02:10 server
   FH_now = at0205;
   FX_D1Quote(0, true);
   FX_Cycle(0);
   FX_Check(FH_sendCount == 0 && g_eng.lastReason[0] == TP_R_NEWS_BLOCK, "news blocks the 02:00 look");
   FX_Check(g_eng.st.consumedDay[0] != FX_DAY, "a temporary block does not consume the day");
   FH_now = FX_DAY + 2 * 3600 + 45 * 60 + 5;
   FX_D1Quote(0, true);
   FX_Cycle(0);
   FX_Check(FH_sendCount == 1, "enters later in the window once the block clears");

   // Cost cap is retried; unknown cost is not.
   FX_D1Ready(TP_TREND_D1_V1, true);
   g_eng.cfg.commPerLot[0] = 500;
   FH_now = at0205;
   FX_D1Quote(0, true);
   FX_Cycle(0);
   FX_Check(FH_sendCount == 0 && g_eng.lastReason[0] == TP_R_COST_CAP && g_eng.st.consumedDay[0] != FX_DAY, "cost cap blocks and is retried");
   FX_D1Ready(TP_TREND_D1_V1, true);
   g_eng.cfg.commKnown[0] = false;
   FH_now = at0205;
   FX_D1Quote(0, true);
   FX_Cycle(0);
   FX_Check(FH_sendCount == 0 && g_eng.lastReason[0] == TP_R_COST_UNKNOWN && g_eng.st.consumedDay[0] == FX_DAY, "unknown cost blocks and consumes the day");

   // Opposite signal while open is ignored.
   FX_D1Open(TP_TREND_D1_V1, true);
   FX_BuildD1(0, false, FX_DAY + TP_DAY_SEC, 400, 0);
   FX_Quote(0, FH_pos[0].priceOpen, FH_pos[0].priceOpen + 0.5 * u);
   FH_now = FX_DAY + TP_DAY_SEC - 60;
   FX_Cycle(0);
   FH_now = FX_DAY + TP_DAY_SEC + 5;
   FX_Cycle(0);   // live midnight crossing, so the new day is verified
   FH_now = FX_DAY + TP_DAY_SEC + 7205;
   FX_Quote(0, FH_pos[0].priceOpen, FH_pos[0].priceOpen + 0.5 * u);
   FX_Cycle(0);
   FX_Check(g_eng.st.led.dayValid && g_eng.lastReason[0] == TP_R_EXPOSURE, "an open position blocks the next signal on that pair");
   FX_Check(FH_sendCount == 1 && FX_BrokerCount() == 1 && FH_pos[0].isBuy, "no reversing on an opposite signal");

   // Chandelier trailing through the engine, across a restart.
   FX_D1Open(TP_TREND_D1_V1, true);
   FX_Check(FX_BrokerCount() == 1, "trend position open for trailing test");
   double s0 = FH_pos[0].sl;
   FX_AddD1(0, FX_DAY, p, p + 23 * u, p + 15 * u, p + 20 * u);           // Wed: true range 23 -> ATR 13.5
   FH_now = FX_DAY + TP_DAY_SEC + 300;
   FX_Quote(0, p + 18 * u, p + 18.5 * u);
   FX_Cycle(0);
   double want1 = TP_RoundDown(p + 20 * u - 3.0 * 13.5 * u, 0.00001);
   FX_Near(FH_pos[0].sl, want1, 0.0000001, "stop trails to best close - 3 ATR");
   FX_Check(FH_pos[0].sl > s0, "trailing stop tightened");
   FX_AddD1(0, FX_DAY + TP_DAY_SEC, p + 20 * u, p + 70 * u, p + 5 * u, p + 19 * u);   // Thu: wide range, lower close
   FH_now = FX_DAY + 2 * TP_DAY_SEC + 300;
   FX_Quote(0, p + 18 * u, p + 18.5 * u);
   FX_Cycle(0);
   FX_Near(FH_pos[0].sl, want1, 0.0000001, "wider ATR and a lower close never loosen the stop");
   FX_Check(g_eng.st.pos[0].lastDayBar == FX_DAY + 2 * TP_DAY_SEC, "last evaluated day recorded");
   FX_Restart();
   FX_Check(g_eng.st.pos[0].lastDayBar == FX_DAY + 2 * TP_DAY_SEC, "last evaluated day survives restart");
   FX_AddD1(0, FX_DAY + 2 * TP_DAY_SEC, p + 19 * u, p + 62 * u, p + 18 * u, p + 60 * u);   // Fri: new best close
   FH_now = FX_DAY + 5 * TP_DAY_SEC + 300;                                                 // Monday
   FX_Quote(0, p + 58 * u, p + 58.5 * u);
   FX_Cycle(0);
   double atrNow = g_eng.mkt.atrD1.v[g_eng.mkt.atrD1.n - 1];
   FX_Near(FH_pos[0].sl, TP_RoundDown(p + 60 * u - 3.0 * atrNow, 0.00001), 0.0000001, "after restart the trail continues from the best close");
   FX_Check(!g_eng.st.led.lockFault, "trailing raises no fault");

   // Sell mirror of the trailing rule (pure).
   TP_ManagedPos m;
   m.Clear();
   m.active = true; m.isBuy = false; m.exitMode = TP_CHANDELIER_V1; m.volume = 1; m.P0 = 1.1; m.S0 = 1.1039; m.D0 = 0.0039; m.curSL = 1.1039;
   TP_ExitInput in;
   in.bid = 1.0979; in.ask = 1.0980; in.tick = 0.00001; in.volMin = 0.01; in.volStep = 0.01;
   in.dayNewBar = true; in.dayOk = true; in.trailRef = 1.0980; in.atrD1 = 0.00135; in.trailMult = 3.0;
   TP_ExitAction a;
   TP_EvalExit(m, in, a);
   FX_Check(a.modify, "sell trail tightens");
   FX_Near(a.newSL, TP_RoundUp(1.0980 + 3.0 * 0.00135, 0.00001), 0.0000001, "sell candidate = lowest close + 3 ATR");
   m.curSL = a.newSL;
   in.trailRef = 1.0990; in.atrD1 = 0.0020;
   TP_EvalExit(m, in, a);
   FX_Check(!a.modify, "sell trail never loosens");
   in.dayNewBar = false; in.trailRef = 1.0950;   // would give 1.1010: tighter, not crossed
   TP_EvalExit(m, in, a);
   FX_Check(!a.modify && a.closeReason == TP_X_NONE, "trail only moves on a new D1 bar");
   in.bid = 1.1039; in.ask = 1.1040; in.dayNewBar = true; in.trailRef = 1.0980; in.atrD1 = 0.00100;
   TP_EvalExit(m, in, a);
   FX_Check(a.closeReason == TP_X_CROSSED_STOP, "price beyond the intended stop closes at market");
   m.Clear();
   m.active = true; m.isBuy = true; m.exitMode = TP_CHANDELIER_V1; m.volume = 1; m.P0 = 1.1; m.S0 = 1.0961; m.D0 = 0.0039; m.curSL = 1.0961; m.levelLH = 1.0961;
   TP_ExitInput in2;
   in2.bid = 1.1060; in2.ask = 1.1061; in2.tick = 0.00001; in2.volMin = 0.01; in2.volStep = 0.01;
   in2.newBar = true; in2.barsOk = true; in2.close1 = 1.0;
   TP_EvalExit(m, in2, a);
   FX_Check(a.closeReason == TP_X_NONE && !m.protLatch && !a.partial, "no structural exit, +1.5R latch or partial in CHANDELIER_V1");

   // Held overnight: no 16:00 flatten.
   FX_D1Open(TP_TREND_D1_V1, true);
   FH_now = FX_Server(16, 0) + 600;
   FX_Quote(0, p + 5 * u, p + 5.5 * u);
   FX_Cycle(0);
   FX_Cycle(1);
   FX_Check(FX_BrokerCount() == 1 && !g_eng.SessionLocked(FH_now) && !g_eng.st.led.flattenPending, "held through 16:00 UTC");

   // D1: daily loss lock blocks entries but does not flatten.
   FX_D1Open(TP_TREND_D1_V1, true);
   FH_pos[0].volume = 3.0;
   g_eng.st.pos[0].volume = 3.0; g_eng.st.pos[0].maxVolume = 3.0; g_eng.st.pos[0].plannedVolume = 3.0;
   FX_Quote(0, p - 6.5 * u, p - 6 * u);   // about -2%: past the 1% daily floor, well inside the 5% overall floor
   FX_Cycle(1);
   FX_Cycle(1);
   FX_Check(g_eng.st.led.lockDaily && g_eng.st.led.reasonDaily == "DAILY_LOSS" && !g_eng.st.led.lockOverall, "daily loss latches");
   FX_Check(FX_BrokerCount() == 1 && !g_eng.st.led.flattenPending, "decision D1: open trend position is not flattened");
   FX_Check(g_eng.EntryGate(FH_now) == TP_R_LOCKED, "decision D1: new entries blocked");
   FX_Reset(1, TP_FIXED_V1);
   FX_Check(g_eng.cfg.dailyLockFlatten, "version 3.2 default still flattens on a daily lock");

   // D2: allowance above the overall floor below the minimum lot latches OVERALL_LOCK.
   FX_D1Ready(TP_TREND_D1_V1, true);
   g_eng.st.led.H = (Host_Equity() - g_eng.st.led.F - 2.0) / 0.95;
   FH_now = at0205;
   FX_D1Quote(0, true);
   FX_Cycle(0);
   FX_Check(FH_sendCount == 0 && g_eng.st.led.lockOverall && g_eng.st.led.reasonOverall == "ALLOWANCE_BELOW_MIN_LOT", "decision D2: stall becomes OVERALL_LOCK");
   FX_D1Ready(TP_TREND_D1_V1, true);
   g_eng.cfg.minLotOverallLock = false;
   g_eng.st.led.H = (Host_Equity() - g_eng.st.led.F - 2.0) / 0.95;
   FH_now = at0205;
   FX_D1Quote(0, true);
   FX_Cycle(0);
   FX_Check(!g_eng.st.led.lockOverall && g_eng.lastReason[0] == TP_R_MIN_VOLUME, "without D2 the old skip behaviour remains");

   // D5: overrun tolerance of 5% of the planned budget.
   FX_D1Ready(TP_TREND_D1_V1, true);
   FH_fillSlip = 0.0003;
   FH_now = at0205;
   FX_D1Quote(0, true);
   FX_Cycle(0);
   FX_Cycle(1);
   double ratio = g_eng.st.pos[0].estRisk / g_eng.st.pos[0].plannedBudget;
   FX_Check(ratio > 1.0 && ratio <= 1.05 && !g_eng.st.led.lockFault && FX_BrokerCount() == 1, "decision D5: an overrun within 5% is accepted");
   FX_D1Ready(TP_TREND_D1_V1, true);
   FH_fillSlip = 0.0010;
   FH_now = at0205;
   FX_D1Quote(0, true);
   FX_Cycle(0);
   FX_Cycle(1);
   FX_Check(g_eng.st.led.lockFault && FH_EventHas("RISK_OVERRUN"), "decision D5: an overrun above 5% still faults");
   FX_D1Ready(TP_TREND_D1_V1, true);
   g_eng.cfg.overrunTol = 0;
   FH_fillSlip = 0.0003;
   FH_now = at0205;
   FX_D1Quote(0, true);
   FX_Cycle(0);
   FX_Cycle(1);
   FX_Check(g_eng.st.led.lockFault, "with zero tolerance the same fill faults");

   // Consumed day survives restart even if the signal key is lost.
   FX_D1Ready(TP_TREND_D1_V1, true);
   FH_sendMode = FH_SEND_REJECT;
   FH_now = at0205;
   FX_D1Quote(0, true);
   FX_Cycle(0);
   FX_Check(FH_sendCount == 1 && g_eng.st.consumedDay[0] == FX_DAY, "a rejected entry consumes the day");
   FX_Restart();
   for(int k = 0; k < TP_MAX_KEYS; k++) g_eng.st.keys[k] = "";
   FH_sendMode = FH_SEND_NORMAL;
   FH_now = FX_DAY + 3 * 3600 + 5;
   FX_D1Quote(0, true);
   FX_Cycle(0);
   FX_Check(FH_sendCount == 1, "consumed day survives restart");

   // Currencies and USD direction for the new pairs.
   FX_Check(TP_UsdDirection("USDCHF", true) == 1 && TP_UsdDirection("USDCAD", false) == -1, "USDCHF and USDCAD direction");
   FX_Check(TP_UsdDirection("AUDUSD", true) == -1 && TP_UsdDirection("NZDUSD", false) == 1, "AUDUSD and NZDUSD direction");
   TP_News nw;
   nw.coverFromUtc = FX_Utc(0, 0); nw.coverToUtc = FX_Utc(23, 0);
   TP_NewsAdd(nw, FX_Utc(10, 0), "CAD");
   TP_NewsAdd(nw, FX_Utc(14, 0), "NZD");
   FX_Check(TP_NewsCheck(nw, "USDCAD", FX_Utc(10, 0), 1800) == TP_R_NEWS_BLOCK, "CAD event blocks USDCAD");
   FX_Check(TP_NewsCheck(nw, "EURUSD", FX_Utc(10, 0), 1800) == TP_R_OK, "CAD event does not block EURUSD");
   FX_Check(TP_NewsCheck(nw, "NZDUSD", FX_Utc(14, 0), 1800) == TP_R_NEWS_BLOCK, "NZD event blocks NZDUSD");
   FX_Check(TP_CcyCode("CHF") >= 0 && TP_CcyCode("AUD") >= 0, "CHF and AUD calendars recognised");

   // Portfolio caps with the new pairs: EUR long and GBP long (short USD), USDCHF long and USDJPY long (long USD).
   FX_Reset(2, TP_CHANDELIER_V1);
   FX_D1Config(TP_TREND_D1_V1);
   FX_ConfigSymbol(2, "USDCHF", 5, 0.00001);
   FH_spec[2].tick = 0.00001; FH_spec[2].point = 0.00001; FH_quoteJpy[2] = false; FH_contract[2] = 100000;
   for(int s2 = 0; s2 < 4; s2++) FX_BuildD1(s2, true, FX_DAY, 400, 0);
   FX_BootAt(FX_DAY + 3600);
   for(int s2 = 0; s2 < 4; s2++) FX_D1Quote(s2, true);
   FX_Cycle(0);
   FH_now = at0205;
   for(int s2 = 0; s2 < 4; s2++) FX_D1Quote(s2, true);
   FX_Cycle(0);
   FX_Cycle(1);
   FX_Check(FX_BrokerCount() == 3 && g_eng.lastReason[3] == TP_R_MAX_POSITIONS, "fourth trend position rejected by the 3-position cap");
   FX_Check(g_eng.OpenRisk() <= 10000 * 0.0075 + 0.000001, "open risk within 0.75%");

   // US summer Monday: 02:00 server is Sunday 23:00 UTC. The day must not be lost; 03:00 server enters.
   FX_D1Ready(TP_TREND_D1_V1, true);
   TP_Clock summer;
   TP_ClockAdd(summer, TP_Epoch(2020, 1, 1, 0, 0, 0), 10800);
   summer.validUntil = TP_Epoch(2030, 1, 1, 0, 0, 0);
   g_eng.clk = summer;
   i64 mon = FX_DAY + 5 * TP_DAY_SEC;                   // Monday 9 March 2026, server midnight
   FX_BuildD1(0, true, mon, 400, 0);
   FH_now = mon - 2 * TP_DAY_SEC - 1800;                // Friday 23:30, so the weekend gap is verified
   FX_D1Quote(0, true);
   FX_Cycle(0);
   FH_now = mon + 7205;
   FX_D1Quote(0, true);
   FX_Cycle(0);
   FX_Check(FH_sendCount == 0 && g_eng.lastReason[0] == TP_R_WEEKEND && g_eng.st.consumedDay[0] != mon, "summer Monday 02:00 is Sunday UTC: wait, keep the day");
   FH_now = mon + 3 * 3600 + 5;
   FX_D1Quote(0, true);
   FX_Cycle(0);
   FX_Check(FH_sendCount == 1, "summer Monday enters at 03:00 server");

   // Weekend with a position open: a quiet gap counts as a verified midnight; a gap with a trading day does not.
   FX_D1Open(TP_TREND_D1_V1, true);
   i64 fri = FX_DAY + 2 * TP_DAY_SEC;                 // Friday
   FH_now = fri + TP_DAY_SEC - 1800;                   // Friday 23:30 server
   FX_Quote(0, p + 2 * u, p + 2.5 * u);
   FX_Cycle(0);
   FH_now = fri + 3 * TP_DAY_SEC + 120;                // Monday 00:02 server
   FX_Quote(0, p + 2 * u, p + 2.5 * u);
   FX_Cycle(0);
   FX_Check(g_eng.st.led.dayValid && g_eng.st.led.dayKey == fri + 3 * TP_DAY_SEC, "quiet weekend gap with an open position verifies Monday");
   FX_D1Open(TP_TREND_D1_V1, true);
   FH_now = FX_DAY + TP_DAY_SEC - 1800;                // Wednesday 23:30
   FX_Cycle(0);
   FH_now = FX_DAY + 2 * TP_DAY_SEC + 120;             // Friday 00:02: Thursday was missed
   FX_Cycle(0);
   FX_Check(!g_eng.st.led.dayValid, "a missed trading day is not a quiet gap");
   FX_D1Open(TP_TREND_D1_V1, true);
   FH_now = fri + 18 * 3600;                           // Friday 18:00: not observed near the close
   FX_Cycle(0);
   FH_now = fri + 3 * TP_DAY_SEC + 120;
   FX_Cycle(0);
   FX_Check(!g_eng.st.led.dayValid, "a gap not observed near the close is not verified");

   // Version 3.2 configuration is untouched by the new options.
   TP_Config base;
   FX_Check(!base.holdOvernight && base.dailyLockFlatten && !base.minLotOverallLock && base.overrunTol == 0, "version 3.2 defaults unchanged");
}

// ---------- Soak on synthetic prices: invariants only, never evidence of an edge ----------
uint g_lcg = 12345;
double FX_Rand()
{
   g_lcg = g_lcg * 1664525 + 1013904223;
   return ((double)(g_lcg >> 8)) / 16777216.0;
}
double FX_Gauss() { return (FX_Rand() + FX_Rand() + FX_Rand() + FX_Rand() + FX_Rand() + FX_Rand() - 3.0) / 0.7071; }

void FX_AppendPrice(FH_Series &ser, int tfSec, i64 now, double px, double tv, double sprPts)
{
   i64 open = TP_FloorBar(now, tfSec);
   if(ser.n == 0 || ser.b[ser.n - 1].t != open)
   {
      if(ser.n >= FH_MAX_BARS) return;
      ser.b[ser.n].t = open; ser.b[ser.n].o = px; ser.b[ser.n].h = px; ser.b[ser.n].l = px; ser.b[ser.n].c = px;
      ser.b[ser.n].tv = tv; ser.b[ser.n].spreadPts = sprPts;
      ser.n++;
   }
   else
   {
      TP_Bar b = ser.b[ser.n - 1];
      if(px > b.h) b.h = px;
      if(px < b.l) b.l = px;
      b.c = px;
      b.tv += tv;
      ser.b[ser.n - 1] = b;
   }
}

struct FX_SoakResult
{
   int closed, entries, viol1, violNoStop, violTooMany, violAfterFlatten, violNotWindow, faults, lockedDays;
   double finalEquity;
};

void FX_Soak(int phase, int exitMode, int strat, uint seed, int days, FX_SoakResult &r)
{
   FX_Reset(phase, exitMode);
   FH_keepEvents = false;
   g_lcg = seed;
   g_eng.cfg.strategies[0] = strat;
   for(int s = 0; s < g_eng.cfg.nSymbols; s++) { g_eng.cfg.slipKnown[s] = true; }
   r.closed = 0; r.entries = 0; r.viol1 = 0; r.violNoStop = 0; r.violTooMany = 0; r.violAfterFlatten = 0; r.violNotWindow = 0; r.faults = 0; r.lockedDays = 0;
   double px[TP_MAX_SYMBOLS];
   double vol[TP_MAX_SYMBOLS];
   double drift[TP_MAX_SYMBOLS];
   for(int s = 0; s < g_eng.cfg.nSymbols; s++)
   {
      px[s] = FX_Pivot(s);
      vol[s] = 1.4 * FX_Unit(s);
      drift[s] = 0;
   }
   i64 t = TP_Epoch(2026, 1, 5, 0, 0, 0) + FX_OFFSET;
   int warmDays = 40;
   int totalDays = warmDays + days;
   int dayIdx = 0;
   bool booted = false;
   i64 lastDay = TP_UtcDay(t - FX_OFFSET);
   while(dayIdx < totalDays)
   {
      i64 utc = t - FX_OFFSET;
      if(TP_UtcDay(utc) != lastDay) { lastDay = TP_UtcDay(utc); if(TP_IsWeekday(utc)) dayIdx++; }
      if(!TP_IsWeekday(utc)) { t += 60; continue; }
      FH_now = t;
      for(int s = 0; s < g_eng.cfg.nSymbols; s++)
      {
         if(TP_SecOfDay(utc) % 7200 == 0) drift[s] = (FX_Rand() - 0.5) * 0.5 * vol[s];
         double u = FX_Unit(s);
         double step = FX_Gauss() * vol[s] + drift[s];
         // Bars at bid. Move in small increments so highs and lows form within a minute.
         px[s] = NormalizeDouble(px[s] + step, TP_TickDigits(FH_spec[s].tick));
         double spreadPrice = 0.4 * u;
         double sprPts = spreadPrice / FH_spec[s].point;
         double tv = 5 + FX_Rand() * 20;
         FX_AppendPrice(FH_m15[s], TP_M15_SEC, t, px[s], tv, sprPts);
         FX_AppendPrice(FH_h1[s], TP_H1_SEC, t, px[s], tv, sprPts);
         FX_Quote(s, px[s], px[s] + spreadPrice);
      }
      if(dayIdx >= warmDays)
      {
         if(!booted) { g_eng.Boot(); booted = true; }
         FH_ApplyProtection();
         int entriesBefore = g_eng.st.led.entriesToday;
         g_eng.Cycle();
         // Invariants.
         int perSym[TP_MAX_SYMBOLS];
         for(int s = 0; s < TP_MAX_SYMBOLS; s++) perSym[s] = 0;
         int open = 0;
         for(int i = 0; i < FH_MAX_POS; i++)
         {
            if(!FH_pos[i].active) continue;
            open++;
            perSym[FH_pos[i].sym]++;
            if(FH_pos[i].sl <= 0 || FH_pos[i].tp <= 0) r.violNoStop++;
         }
         for(int s = 0; s < TP_MAX_SYMBOLS; s++) if(perSym[s] > 1) r.viol1++;
         if(open > g_eng.cfg.maxOpenPositions) r.violTooMany++;
         int sec = TP_SecOfDay(utc);
         // One-minute grace at 16:00 for the close to be booked.
         if(open > 0 && sec >= g_eng.cfg.flattenSec + 120) r.violAfterFlatten++;
         if(g_eng.st.led.entriesToday > entriesBefore && (sec < g_eng.cfg.entryStartSec || sec >= g_eng.cfg.entryCutoffSec + 60)) r.violNotWindow++;
         if(g_eng.st.led.entriesToday > g_eng.cfg.maxEntriesDay) r.violTooMany++;
      }
      t += 60;
   }
   r.closed = g_eng.closedTrades;
   r.entries = FH_sendCount;
   r.faults = g_eng.st.led.lockFault ? 1 : 0;
   r.finalEquity = Host_Equity();
}

void FX_TestSoak()
{
   FX_Section("Synthetic soak (software invariants only; no profitability meaning)");
   for(int cfgIdx = 0; cfgIdx < 6; cfgIdx++)
   {
      int phase = (cfgIdx == 5) ? 2 : 1;
      int mode = (cfgIdx == 1 || cfgIdx == 5) ? TP_ADAPTIVE_V2 : ((cfgIdx == 2) ? TP_PARTIAL_TRAIL_V1 : TP_FIXED_V1);
      int strat = (cfgIdx == 3) ? TP_TREND_STRENGTH_V1 : ((cfgIdx == 4) ? TP_LONDON_BREAK_V1 : TP_PULLBACK_V1);
      FX_SoakResult r;
      FX_Soak(phase, mode, strat, 777 + cfgIdx, (strat == TP_LONDON_BREAK_V1) ? 200 : 60, r);
      string label = "phase" + TP_I(phase) + " " + TP_StrategyName(strat) + " " + TP_ExitModeName(mode);
      TP_Print("  " + label + ": entries=" + TP_I(r.entries) + " closed=" + TP_I(r.closed) + " faults=" + TP_I(r.faults));
      string hist = "    skip reasons:";
      for(int h = 0; h < 40; h++)
         if(FH_reasonHits[h] > 0 && h != TP_R_NO_SIGNAL) hist += " " + TP_ReasonName(h) + "=" + TP_I(FH_reasonHits[h]);
      TP_Print(hist);
      FX_Check(r.entries > 0, label + " produced trades, so the invariants were exercised");
      FX_Check(r.viol1 == 0, label + " never more than one position per instrument");
      FX_Check(r.violNoStop == 0, label + " every position carried SL and TP");
      FX_Check(r.violTooMany == 0, label + " position and entry caps held");
      FX_Check(r.violAfterFlatten == 0, label + " flat after the 16:00 flatten");
      FX_Check(r.violNotWindow == 0, label + " entries only inside the window");
      FX_Check(r.faults == 0, label + " no fault on a clean broker");
   }
}

int TP_RunAllFixtures()
{
   FX_pass = 0;
   FX_fail = 0;
   FX_TestSignals();
   FX_TestVolume();
   FX_TestSizing();
   FX_TestAdaptive();
   FX_TestPartial();
   FX_TestPortfolio();
   FX_TestExecution();
   FX_TestLedger();
   FX_TestShutdowns();
   FX_TestBoundaries();
   FX_TestTrendD1();
#ifndef TP_SKIP_SOAK
   FX_TestSoak();
#endif
   TP_Print("Fixtures: " + TP_I(FX_pass) + " passed, " + TP_I(FX_fail) + " failed");
   return FX_fail;
}

#endif
