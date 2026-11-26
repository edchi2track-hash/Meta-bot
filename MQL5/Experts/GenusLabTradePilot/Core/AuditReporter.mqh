// AuditReporter: builds CSV records. The host decides where they are written.
#ifndef TP_AUDITREPORTER_MQH
#define TP_AUDITREPORTER_MQH
#include "Types.mqh"
#include "MarketDataClock.mqh"
#include "SignalEngine.mqh"

string TP_AuditDecisionHeader()
{
   return "server_time,utc_time,symbol,strategy,bar,direction,reason,atr,close1,open1,high1,low1,ema20,h1_close,ema50,ema200,"
          "bid,ask,spread,tick_volume,same_slot_median,rel_vol,slot_samples,D,S0,target,volume,budget,exit_mode,config_hash,revision";
}

string TP_AuditDecision(i64 now, i64 utc, string symbol, const TP_Signal &s, int reason, const TP_RelVol &rv,
                        const TP_Quote &q, const TP_Geometry &g, double volume, double budget, int exitMode, string cfgHash)
{
   return TP_I(now) + "," + TP_I(utc) + "," + symbol + "," + TP_StrategyName(s.strat) + "," + TP_I(s.decisionBar) + ","
          + (s.valid ? (s.isBuy ? "BUY" : "SELL") : "NONE") + "," + TP_ReasonName(reason) + ","
          + TP_D(s.atr, 6) + "," + TP_D(s.close1, 6) + "," + TP_D(s.open1, 6) + "," + TP_D(s.high1, 6) + "," + TP_D(s.low1, 6) + ","
          + TP_D(s.ema20, 6) + "," + TP_D(s.h1Close, 6) + "," + TP_D(s.ema50, 6) + "," + TP_D(s.ema200, 6) + ","
          + TP_D(q.bid, 6) + "," + TP_D(q.ask, 6) + "," + TP_D(q.ask - q.bid, 6) + ","
          + TP_D(rv.tickVol, 0) + "," + TP_D(rv.median, 1) + "," + TP_D(rv.relVol, 4) + "," + TP_I(rv.samples) + ","
          + TP_D(g.D, 6) + "," + TP_D(g.S0, 6) + "," + TP_D(g.target, 6) + "," + TP_D(volume, 2) + "," + TP_D(budget, 4) + ","
          + TP_ExitModeName(exitMode) + "," + cfgHash + "," + TP_SOURCE_REVISION;
}

string TP_AuditTradeHeader()
{
   return "close_time_server,symbol,strategy,exit_mode,direction,key,ticket,open_time_server,volume,P0,S0,D0,level_LH,target,est_risk,planned_budget,"
          "net_pnl,net_r,exit_reason,prot_latch,partial_state,config_hash,revision";
}

string TP_ExitReasonName(int r)
{
   switch(r)
   {
      case TP_X_NONE: return "BROKER_OR_UNKNOWN";
      case TP_X_BROKER: return "BROKER";
      case TP_X_STRUCTURAL: return "STRUCTURAL";
      case TP_X_CROSSED_STOP: return "CROSSED_STOP";
      case TP_X_PARTIAL_UNAVAILABLE: return "PARTIAL_UNAVAILABLE";
      case TP_X_FLATTEN: return "FLATTEN";
      case TP_X_UNSAFE: return "UNSAFE";
   }
   return "UNKNOWN";
}

// net_r is net money relative to the planned risk at entry.
string TP_AuditTrade(i64 closeTime, string symbol, const TP_ManagedPos &m, string cfgHash)
{
   double r = (m.estRisk > 0) ? m.netPnl / m.estRisk : 0;
   return TP_I(closeTime) + "," + symbol + "," + TP_StrategyName(m.strat) + "," + TP_ExitModeName(m.exitMode) + ","
          + (m.isBuy ? "BUY" : "SELL") + "," + m.key + "," + TP_I((i64)m.ticket) + "," + TP_I(m.openTime) + ","
          + TP_D(m.maxVolume, 2) + "," + TP_D(m.P0, 6) + "," + TP_D(m.S0, 6) + "," + TP_D(m.D0, 6) + "," + TP_D(m.levelLH, 6) + ","
          + TP_D(m.target, 6) + "," + TP_D(m.estRisk, 4) + "," + TP_D(m.plannedBudget, 4) + "," + TP_D(m.netPnl, 4) + "," + TP_D(r, 4) + ","
          + TP_ExitReasonName(m.exitReason) + "," + TP_B(m.protLatch) + "," + TP_I(m.partialState) + "," + cfgHash + "," + TP_SOURCE_REVISION;
}

#endif
