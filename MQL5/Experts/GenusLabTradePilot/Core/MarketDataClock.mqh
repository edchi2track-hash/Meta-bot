// MarketDataClock: broker-to-UTC mapping, deterministic indicators, medians, same-slot history.
#ifndef TP_MARKETDATACLOCK_MQH
#define TP_MARKETDATACLOCK_MQH
#include "Types.mqh"

// ---------- calendar arithmetic (no platform time functions, so replay == live) ----------
i64 TP_UtcDay(i64 t) { return (t >= 0) ? t / TP_DAY_SEC : -((-t + TP_DAY_SEC - 1) / TP_DAY_SEC); }
int TP_SecOfDay(i64 t) { return (int)(t - TP_UtcDay(t) * TP_DAY_SEC); }
int TP_Weekday(i64 t)  // 0 = Sunday .. 6 = Saturday
{
   i64 d = (TP_UtcDay(t) + 4) % 7;
   if(d < 0) d += 7;
   return (int)d;
}
bool TP_IsWeekday(i64 t) { int w = TP_Weekday(t); return (w >= 1 && w <= 5); }

i64 TP_DaysFromCivil(int y, int m, int d)
{
   if(m <= 2) y -= 1;
   i64 era = (y >= 0 ? y : y - 399) / 400;
   i64 yoe = y - era * 400;
   i64 doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1;
   i64 doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
   return era * 146097 + doe - 719468;
}
i64 TP_Epoch(int y, int mo, int d, int hh, int mm, int ss)
{
   return TP_DaysFromCivil(y, mo, d) * TP_DAY_SEC + hh * 3600 + mm * 60 + ss;
}
i64 TP_FloorBar(i64 t, int tfSec) { return TP_UtcDay(t) * TP_DAY_SEC + (TP_SecOfDay(t) / tfSec) * tfSec; }

// ---------- dated historical offset schedule: UTC = server - offset ----------
struct TP_Clock
{
   i64 from[TP_MAX_CLOCK];
   int offset[TP_MAX_CLOCK];
   int n;
   i64 validUntil;      // beyond this date the mapping is uncertain
   bool liveMismatch;   // live broker offset disagrees with the schedule
   TP_Clock() { n = 0; validUntil = 0; liveMismatch = false; }
};

void TP_ClockAdd(TP_Clock &c, i64 fromServer, int offsetSec)
{
   if(c.n >= TP_MAX_CLOCK) return;
   c.from[c.n] = fromServer;
   c.offset[c.n] = offsetSec;
   c.n++;
}

// False means uncertain: entries must block.
bool TP_ToUtc(const TP_Clock &c, i64 server, i64 &utc)
{
   utc = 0;
   if(c.n == 0 || c.liveMismatch || server < c.from[0] || server >= c.validUntil) return false;
   int k = 0;
   for(int i = 0; i < c.n; i++)
   {
      if(c.from[i] <= server) k = i;
      else break;
   }
   utc = server - c.offset[k];
   return true;
}

// For the protective 16:00 flatten only: use the latest known offset rather than disable the exit.
i64 TP_ToUtcBestEffort(const TP_Clock &c, i64 server)
{
   int off = 0;
   for(int i = 0; i < c.n; i++)
      if(c.from[i] <= server) off = c.offset[i];
   return server - off;
}

// ---------- bars ----------
// Removes every bar not closed at the decision time, including the forming bar. This is what
// keeps forming data and future H1 candles out of the signal.
void TP_KeepClosed(TP_BarSeries &s, int tfSec, i64 decisionTime)
{
   while(s.n > 0 && s.b[s.n - 1].t + tfSec > decisionTime)
      s.n--;
}

// Shift j (1 = latest completed) to array index.
int TP_Ix(int n, int j) { return n - j; }

// ---------- indicators (fixed window, so identical in replay and live) ----------
void TP_CalcEMA(const TP_BarSeries &s, int period, int start, TP_Line &out)
{
   out.n = s.n;
   for(int i = 0; i < s.n; i++) out.v[i] = 0;
   if(s.n - start < period) return;
   double sum = 0;
   for(int i = start; i < start + period; i++) sum += s.b[i].c;
   double e = sum / period;
   double k = 2.0 / (period + 1.0);
   out.v[start + period - 1] = e;
   for(int i = start + period; i < s.n; i++)
   {
      e = s.b[i].c * k + e * (1.0 - k);
      out.v[i] = e;
   }
}

void TP_CalcATR(const TP_BarSeries &s, int period, int start, TP_Line &out)
{
   out.n = s.n;
   for(int i = 0; i < s.n; i++) out.v[i] = 0;
   if(s.n - start < period + 1) return;
   double sum = 0;
   double a = 0;
   for(int i = start + 1; i < s.n; i++)
   {
      double pc = s.b[i - 1].c;
      double tr = MathMax(s.b[i].h - s.b[i].l, MathMax(MathAbs(s.b[i].h - pc), MathAbs(s.b[i].l - pc)));
      if(i <= start + period)
      {
         sum += tr;
         if(i == start + period) { a = sum / period; out.v[i] = a; }
      }
      else
      {
         a = (a * (period - 1) + tr) / period;  // Wilder smoothing
         out.v[i] = a;
      }
   }
}

// ---------- median over a bounded buffer ----------
struct TP_Buf
{
   double v[TP_SERIES_MAX];
   int    n;
   TP_Buf() { n = 0; }
};

void TP_BufAdd(TP_Buf &b, double x)
{
   if(b.n < TP_SERIES_MAX) { b.v[b.n] = x; b.n++; }
}

double TP_Median(TP_Buf &b)
{
   if(b.n == 0) return 0;
   for(int i = 1; i < b.n; i++)
   {
      double x = b.v[i];
      int j = i - 1;
      while(j >= 0 && b.v[j] > x) { b.v[j + 1] = b.v[j]; j--; }
      b.v[j + 1] = x;
   }
   if(b.n % 2 == 1) return b.v[b.n / 2];
   return 0.5 * (b.v[b.n / 2 - 1] + b.v[b.n / 2]);
}

// Median of ATR at shifts 2..97. Returns false when any value is missing.
bool TP_AtrBaseline(const TP_Line &atr, double &median)
{
   median = 0;
   if(atr.n < 98) return false;
   TP_Buf b;
   for(int j = 2; j <= 97; j++)
   {
      double x = atr.v[TP_Ix(atr.n, j)];
      if(x <= 0) return false;
      TP_BufAdd(b, x);
   }
   median = TP_Median(b);
   return true;
}

// ---------- same-slot tick volume (VOLCONF_V1) ----------
struct TP_RelVol
{
   bool   ok;
   double tickVol, median, relVol;
   int    samples;
   TP_RelVol() { ok = false; tickVol = 0; median = 0; relVol = 0; samples = 0; }
};

// bar1Index is the signal candle. Slots are UTC, so a DST change does not move them. The previous
// 20 trading days are the 20 most recent weekdays (UTC) with any candle before the signal's day.
void TP_CalcRelVol(const TP_BarSeries &m15, int bar1Index, const TP_Clock &clk, int days, int minSamples, TP_RelVol &out)
{
   out.ok = false;
   if(bar1Index < 0 || bar1Index >= m15.n) return;
   i64 sigUtc;
   if(!TP_ToUtc(clk, m15.b[bar1Index].t, sigUtc)) return;
   out.tickVol = m15.b[bar1Index].tv;
   if(out.tickVol <= 0) return;
   int slot = TP_SecOfDay(sigUtc);
   i64 sigDay = TP_UtcDay(sigUtc);
   i64 curDay = sigDay;
   int daysSeen = 0;
   TP_Buf buf;
   for(int i = bar1Index - 1; i >= 0; i--)
   {
      i64 u;
      if(!TP_ToUtc(clk, m15.b[i].t, u)) return;
      if(!TP_IsWeekday(u)) continue;
      i64 d = TP_UtcDay(u);
      if(d == sigDay) continue;
      if(d != curDay)
      {
         curDay = d;
         daysSeen++;
         if(daysSeen > days) break;
      }
      if(TP_SecOfDay(u) == slot && m15.b[i].tv > 0)
         TP_BufAdd(buf, m15.b[i].tv);
   }
   out.samples = buf.n;
   if(buf.n < minSamples) return;
   out.median = TP_Median(buf);
   if(out.median <= 0) return;
   out.relVol = out.tickVol / out.median;
   out.ok = true;
}

// Phase 2 spread limit input: median spread in the entry window over the previous 20 trading days.
bool TP_MedianWindowSpread(const TP_BarSeries &m15, const TP_Clock &clk, i64 todayUtc, int days, int startSec, int endSec,
                           double point, double &median)
{
   median = 0;
   i64 sigDay = TP_UtcDay(todayUtc);
   i64 curDay = sigDay;
   int daysSeen = 0;
   TP_Buf buf;
   for(int i = m15.n - 1; i >= 0; i--)
   {
      i64 u;
      if(!TP_ToUtc(clk, m15.b[i].t, u)) return false;
      if(!TP_IsWeekday(u)) continue;
      i64 d = TP_UtcDay(u);
      if(d == sigDay) continue;
      if(d != curDay)
      {
         curDay = d;
         daysSeen++;
         if(daysSeen > days) break;
      }
      int sec = TP_SecOfDay(u);
      if(sec >= startSec && sec < endSec && m15.b[i].spreadPts > 0)
         TP_BufAdd(buf, m15.b[i].spreadPts * point);
   }
   if(buf.n == 0) return false;
   median = TP_Median(buf);
   return median > 0;
}

// ---------- tick rounding (never in the direction that would hide risk) ----------
int TP_TickDigits(double tick)
{
   int d = 0;
   double t = tick;
   while(d < 10 && MathAbs(t - MathRound(t)) > 0.00000001) { t *= 10.0; d++; }
   return d;
}
double TP_RoundDown(double p, double tick) { return NormalizeDouble(MathFloor(p / tick + 0.0000001) * tick, TP_TickDigits(tick)); }
double TP_RoundUp(double p, double tick)   { return NormalizeDouble(MathCeil(p / tick - 0.0000001) * tick, TP_TickDigits(tick)); }

#endif
