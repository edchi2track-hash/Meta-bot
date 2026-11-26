// ExitManager: FIXED_V1, ADAPTIVE_V2, PARTIAL_TRAIL_V1. Pure decisions; the engine executes them.
// The exit mode is frozen on the position and never changes during a trade.
#ifndef TP_EXITMANAGER_MQH
#define TP_EXITMANAGER_MQH
#include "Types.mqh"
#include "MarketDataClock.mqh"

struct TP_ExitInput
{
   double bid, ask;
   bool   newBar;          // a new M15 bar completed since the last evaluation
   bool   barsOk;
   double close1, atr1;
   double low14, high14;   // lowest Low / highest High of bars 1 to 4
   double tick, stopDist, freezeDist, volMin, volStep;
   // CHANDELIER_V1 (research version 4.0)
   bool   dayNewBar, dayOk;
   double trailRef;        // highest daily close since entry (buys) or lowest (sells)
   double atrD1, trailMult;
   TP_ExitInput()
   {
      bid = 0; ask = 0; newBar = false; barsOk = false; close1 = 0; atr1 = 0; low14 = 0; high14 = 0;
      tick = 0; stopDist = 0; freezeDist = 0; volMin = 0; volStep = 0;
      dayNewBar = false; dayOk = false; trailRef = 0; atrD1 = 0; trailMult = 0;
   }
};

struct TP_ExitAction
{
   int    closeReason;     // TP_X_NONE when no full close is wanted
   bool   partial;
   double partialVol;
   bool   modify;
   double newSL;
   bool   waitingOnBroker; // intended stop cannot legally be placed yet
   bool   stateChanged;    // latch or intent moved: persist before acting
   TP_ExitAction() { closeReason = TP_X_NONE; partial = false; partialVol = 0; modify = false; newSL = 0; waitingOnBroker = false; stateChanged = false; }
};

bool TP_IsTighter(bool isBuy, double candidate, double current)
{
   if(current <= 0) return true;
   return isBuy ? (candidate > current) : (candidate < current);
}

// Updates the persisted stop intent, never loosening it.
void TP_RaiseStopIntent(TP_ManagedPos &m, double candidate, double tick, TP_ExitAction &a)
{
   double c = m.isBuy ? TP_RoundDown(candidate, tick) : TP_RoundUp(candidate, tick);
   if(m.stopIntent <= 0 || TP_IsTighter(m.isBuy, c, m.stopIntent))
   {
      m.stopIntent = c;
      a.stateChanged = true;
   }
}

void TP_EvalExit(TP_ManagedPos &m, const TP_ExitInput &in, TP_ExitAction &a)
{
   a.closeReason = TP_X_NONE; a.partial = false; a.partialVol = 0; a.modify = false; a.newSL = 0;
   a.waitingOnBroker = false; a.stateChanged = false;
   if(m.exitMode == TP_FIXED_V1) return;

   double px = m.isBuy ? in.bid : in.ask;   // executable quote for closing this side
   double fav = m.isBuy ? (px - m.P0) : (m.P0 - px);

   if(m.exitMode == TP_CHANDELIER_V1)
   {
      // At each new D1 bar: stop candidate = best close since entry -/+ mult x ATR20[1]. Tighten only.
      if(in.dayNewBar && in.dayOk && in.atrD1 > 0)
         TP_RaiseStopIntent(m, m.isBuy ? (in.trailRef - in.trailMult * in.atrD1) : (in.trailRef + in.trailMult * in.atrD1), in.tick, a);
   }
   else
   {

   // Structural invalidation on a completed bar. Equality alone does not invalidate.
   if(in.newBar && in.barsOk)
   {
      bool failed = m.isBuy ? (in.close1 < m.levelLH) : (in.close1 > m.levelLH);
      if(failed) { a.closeReason = TP_X_STRUCTURAL; return; }
   }

   if(!m.protLatch && TP_GE(fav, 1.5 * m.D0))
   {
      m.protLatch = true;
      a.stateChanged = true;
   }
   if(m.protLatch)
      TP_RaiseStopIntent(m, m.isBuy ? (m.P0 + 0.25 * m.D0) : (m.P0 - 0.25 * m.D0), in.tick, a);

   if(m.exitMode == TP_PARTIAL_TRAIL_V1)
   {
      if(m.partialState == 0 && TP_GE(fav, 2.0 * m.D0))
      {
         double half = MathFloor(m.volume / 2.0 / in.volStep + 0.000000001) * in.volStep;
         double rest = m.volume - half;
         if(half < in.volMin - TP_EPS || rest < in.volMin - TP_EPS)
         {
            a.closeReason = TP_X_PARTIAL_UNAVAILABLE;
            return;
         }
         m.partialState = 1;          // persisted before the request, so a restart cannot repeat it
         m.partialVol = NormalizeDouble(half, 8);
         a.partial = true;
         a.partialVol = m.partialVol;
         a.stateChanged = true;
         return;
      }
      if(m.partialState == 2)
      {
         TP_RaiseStopIntent(m, m.isBuy ? (m.P0 + m.D0) : (m.P0 - m.D0), in.tick, a);
         if(in.newBar && in.barsOk)
            TP_RaiseStopIntent(m, m.isBuy ? (in.low14 - 0.2 * in.atr1) : (in.high14 + 0.2 * in.atr1), in.tick, a);
      }
   }

   }

   if(m.stopIntent <= 0 || !TP_IsTighter(m.isBuy, m.stopIntent, m.curSL)) return;

   // Price already through the intended stop: close at market, since it cannot be installed.
   bool crossed = m.isBuy ? (in.bid <= m.stopIntent) : (in.ask >= m.stopIntent);
   if(crossed) { a.closeReason = TP_X_CROSSED_STOP; return; }

   double gap = m.isBuy ? (in.bid - m.stopIntent) : (m.stopIntent - in.ask);
   double toCurrent = m.isBuy ? (in.bid - m.curSL) : (m.curSL - in.ask);
   if(gap < in.stopDist || (in.freezeDist > 0 && toCurrent <= in.freezeDist))
   {
      a.waitingOnBroker = true;  // keep the old broker stop and retry later
      return;
   }
   a.modify = true;
   a.newSL = m.stopIntent;
}

#endif
