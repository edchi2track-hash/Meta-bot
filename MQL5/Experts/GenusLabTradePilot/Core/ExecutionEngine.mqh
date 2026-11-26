// ExecutionEngine: the plan's event order, reconciliation, durable intents and lock handling.
// Before including this file, include a host that provides the Host_* functions:
//
//   i64  Host_ServerNow();                     bool Host_Connected();
//   string Host_AccountId();                   double Host_Equity();   double Host_Balance();
//   bool Host_GetSpec(int sym, TP_SymbolSpec &s);
//   bool Host_GetQuote(int sym, TP_Quote &q);
//   bool Host_CopyBars(int sym, int tfSec, int count, TP_BarSeries &out);
//   bool Host_CalcProfit(int sym, bool isBuy, double vol, double open, double close, double &profit);
//   int  Host_PosCount();                      bool Host_PosGet(int i, TP_BrokerPos &p);
//   int  Host_ForeignPendingCount();           void Host_CancelOwnPending();
//   int  Host_DealCount(i64 fromServer);       bool Host_DealGet(int i, TP_Deal &d);
//   bool Host_OrderCheck(const TP_EntryRequest &r);
//   void Host_SendEntry(const TP_EntryRequest &r, TP_SendResult &out);
//   void Host_Close(ulong ticket, int sym, bool isBuy, double vol, TP_SendResult &out);
//   void Host_Modify(ulong ticket, int sym, double sl, double tp, TP_SendResult &out);
//   bool Host_SaveState(string blob);   int  Host_LoadState(string &blob);  // 1 ok, 0 none, -1 unreadable
//   bool Host_AcquireOwnerLock();
//   void Host_Audit(int channel, string line);   void Host_Alert(string msg);
#ifndef TP_EXECUTIONENGINE_MQH
#define TP_EXECUTIONENGINE_MQH
#include "Types.mqh"
#include "MarketDataClock.mqh"
#include "NewsProvider.mqh"
#include "SignalEngine.mqh"
#include "RiskLedger.mqh"
#include "ExitManager.mqh"
#include "StateStore.mqh"
#include "AuditReporter.mqh"

class TP_Engine
{
public:
   TP_Config cfg;
   TP_Clock  clk;
   TP_News   news;
   TP_Persist st;
   TP_Market mkt;   // work buffer, rebuilt per symbol per decision
   TP_SymbolSpec spec[TP_MAX_SYMBOLS];
   bool   booted, owner, recoveryFailed, dirty;
   string account, cfgHash;
   int    txnQueued;
   i64    lastPersist;
   string lastAlertText;
   // Diagnostics read by the dashboard and fixtures.
   int    lastReason[TP_MAX_SYMBOLS];
   int    closedTrades;

   TP_Engine() { ResetMemory(); }

   void ResetMemory()
   {
      st.Clear();
      booted = false; owner = false; recoveryFailed = false; dirty = false;
      account = ""; cfgHash = ""; txnQueued = 0; lastPersist = 0; lastAlertText = ""; closedTrades = 0;
      for(int i = 0; i < TP_MAX_SYMBOLS; i++) { lastReason[i] = TP_R_NO_SIGNAL; TP_SymbolSpec blank; spec[i] = blank; }
   }

   string ConfigString()
   {
      string s = TP_SOURCE_REVISION;
      s += "|ph" + TP_I(cfg.phase) + "|n" + TP_I(cfg.nSymbols);
      for(int i = 0; i < cfg.nSymbols; i++)
         s += "|" + cfg.canon[i] + ":" + TP_D(cfg.commPerLot[i], 4) + ":" + TP_B(cfg.commKnown[i]) + ":" + TP_D(cfg.slipPrice[i], 6) + ":" + TP_B(cfg.slipKnown[i]);
      for(int i = 0; i < cfg.nStrategies; i++) s += "|" + TP_StrategyName(cfg.strategies[i]);
      s += "|" + TP_ExitModeName(cfg.exitMode) + "|vc" + TP_B(cfg.volConf) + "|r" + TP_D(cfg.riskFraction, 6) + "|c" + TP_D(cfg.maxCostFraction, 4);
      s += "|cut" + TP_I(cfg.entryCutoffSec) + "|sp" + TP_D(cfg.spreadPipsMax, 3) + "|m" + TP_D(cfg.spreadMedianMult, 3);
      s += "|d" + TP_D(cfg.dailyLossFrac, 4) + "|o" + TP_D(cfg.overallLossFrac, 4) + "|pe" + TP_B(cfg.profitEnabled) + "|pf" + TP_D(cfg.profitFrac, 4);
      s += "|mag" + TP_I(cfg.magic);
      s += "|hold" + TP_B(cfg.holdOvernight) + "|dlf" + TP_B(cfg.dailyLockFlatten) + "|mlo" + TP_B(cfg.minLotOverallLock) + "|ot" + TP_D(cfg.overrunTol, 4);
      s += "|d1L" + TP_I(cfg.d1Lookback) + "|d1M" + TP_D(cfg.d1AtrMult, 2) + "|d1W" + TP_I(cfg.d1EntryStartHour) + "-" + TP_I(cfg.d1EntryEndHour);
      return s;
   }

   // ---------- start-up and recovery ----------
   bool Boot()
   {
      owner = Host_AcquireOwnerLock();
      account = Host_AccountId();
      cfgHash = TP_Hash(ConfigString());
      bool specsOk = true;
      for(int i = 0; i < cfg.nSymbols; i++)
      {
         if(!Host_GetSpec(i, spec[i]) || !spec[i].ok || !spec[i].slTpWithEntry) specsOk = false;
      }
      i64 now = Host_ServerNow();
      string blob = "";
      int ls = Host_LoadState(blob);
      bool restored = false;
      if(ls == 1)
      {
         restored = TP_StateDeserialize(blob, st);
         if(!restored) st.Clear();
      }
      if(ls == -1 || (ls == 1 && !restored))
      {
         recoveryFailed = true;
         st.account = account;
         st.configHash = cfgHash;
         TP_LedgerActivate(st.led, Host_Equity(), now);
         st.lastDealScan = now;
         Fault("INCOMPLETE_RECOVERY", false);
      }
      else if(restored)
      {
         if(st.account != account) Fault("STATE_ACCOUNT_MISMATCH", false);
         else if(st.configHash != cfgHash) Fault("CONFIG_CHANGED", false);
         Event("RESTORED state from " + st.revision);
      }
      else
      {
         st.account = account;
         st.configHash = cfgHash;
         TP_LedgerActivate(st.led, Host_Equity(), now);
         st.lastDealScan = now;
         st.lastCycle = 0;
         dirty = true;
         Event("ACTIVATED equity=" + TP_D(st.led.startEquity, 2));
      }
      if(!specsOk) Fault("SYMBOL_SPEC_UNAVAILABLE_OR_NO_SLTP_WITH_ENTRY", false);
      booted = true;
      if(owner) Persist();
      return owner;
   }

   // Explicit recorded manual review. The only path that clears overall, fault and emergency locks.
   void ManualReview(string note)
   {
      if(StringLen(note) == 0 || note == st.led.lastReviewNote) return;
      st.led.lastReviewNote = note;
      st.led.lockOverall = false; st.led.reasonOverall = "";
      st.led.lockFault = false; st.led.reasonFault = "";
      st.led.lockFaultFlatten = false;
      st.led.lockEmergency = false; st.led.reasonEmergency = "";
      recoveryFailed = false;
      // After an overall lock the high-water mark continues from observed equity. It is not reset.
      st.configHash = cfgHash;
      Event("MANUAL_REVIEW " + note);
      dirty = true;
      Persist();
   }

   void SetPause(bool paused) { if(st.led.pauseEntries != paused) { st.led.pauseEntries = paused; dirty = true; Event(paused ? "PAUSE_ON" : "PAUSE_OFF"); Persist(); } }
   void EmergencyFlatten(string why)
   {
      st.led.lockEmergency = true;
      st.led.reasonEmergency = why;
      dirty = true;
      Event("EMERGENCY " + why);
      Persist();
      Host_Alert("Emergency flatten: " + why);
   }
   // OnTradeTransaction only queues; broker state is reconciled in Cycle.
   void NoteTransaction() { txnQueued++; }

   // ---------- one pass of the plan's event order ----------
   void Cycle()
   {
      if(!booted || !owner) return;
      i64 now = Host_ServerNow();
      txnQueued = 0;
      Reconcile(now);        // 1
      EvaluateLocks(now);    // 2 (locks persist before any close request)
      ProcessFlatten(now);
      ManagePositions(now);  // 3
      EvaluateEntries(now);  // 4
      st.lastCycle = now;
      if(dirty || now - lastPersist >= 60) Persist();
   }

   // ---------- step 1: reconcile ----------
   void Reconcile(i64 now)
   {
      if(!Host_Connected()) return;
      ScanDeals(now);
      ScanPositions(now);
      ResolveIntents(now);
      if(Host_ForeignPendingCount() > 0) Fault("FOREIGN_PENDING_ORDER", false);
      double equity = Host_Equity();
      RollDay(now, equity);
      if(TP_LedgerUpdatePeak(st.led, equity)) dirty = true;
   }

   bool DealSeen(ulong t)
   {
      for(int i = 0; i < TP_MAX_SEEN_DEALS; i++)
         if(st.seen[i] == t) return true;
      return false;
   }

   void ScanDeals(i64 now)
   {
      i64 from = st.lastDealScan - 300;
      if(from < st.led.activationTime) from = st.led.activationTime;
      int n = Host_DealCount(from);
      for(int i = 0; i < n; i++)
      {
         TP_Deal d;
         if(!Host_DealGet(i, d)) continue;
         if(d.time <= st.led.activationTime) continue;
         if(DealSeen(d.ticket)) continue;
         st.seen[st.seenNext] = d.ticket;
         st.seenNext = (st.seenNext + 1) % TP_MAX_SEEN_DEALS;
         dirty = true;
         ApplyDeal(d);
      }
      st.lastDealScan = now;
   }

   void ApplyDeal(const TP_Deal &d)
   {
      if(d.kind == TP_DEAL_BALANCE)
      {
         TP_LedgerCashFlow(st.led, d.amount);
         Event("CASHFLOW " + TP_D(d.amount, 2));
         return;
      }
      if(d.kind == TP_DEAL_OTHER)
      {
         Fault("AMBIGUOUS_ADJUSTMENT deal=" + TP_I((i64)d.ticket), false);
         return;
      }
      int k = FindPos(d.positionId);
      if(d.kind == TP_DEAL_TRADE_IN)
      {
         if(d.magic != cfg.magic) { Fault("FOREIGN_TRADE deal=" + TP_I((i64)d.ticket), false); return; }
         if(k < 0)
         {
            int ii = FindIntent(d.sym);
            if(ii < 0) { Fault("FILL_WITHOUT_INTENT deal=" + TP_I((i64)d.ticket), false); return; }
            k = AdoptFill(ii, d.positionId, d.price, d.volume, d.time);
            if(k < 0) return;
         }
         st.pos[k].dealIn += d.volume;
         st.pos[k].netPnl += d.amount;
         return;
      }
      // TP_DEAL_TRADE_OUT
      if(k < 0)
      {
         if(d.magic != cfg.magic) Fault("FOREIGN_TRADE deal=" + TP_I((i64)d.ticket), false);
         return;
      }
      if(d.byClient || d.magic != cfg.magic) Fault("MANUAL_CLOSE deal=" + TP_I((i64)d.ticket), false);
      st.pos[k].dealOut += d.volume;
      st.pos[k].netPnl += d.amount;
      if(d.time > st.pos[k].lastExitTime) st.pos[k].lastExitTime = d.time;
   }

   int FindPos(ulong ticket)
   {
      for(int i = 0; i < TP_MAX_POS; i++)
         if(st.pos[i].active && st.pos[i].ticket == ticket) return i;
      return -1;
   }
   int FindPosBySymbol(int sym)
   {
      for(int i = 0; i < TP_MAX_POS; i++)
         if(st.pos[i].active && st.pos[i].sym == sym) return i;
      return -1;
   }
   int FindIntent(int sym)
   {
      for(int i = 0; i < TP_MAX_INTENTS; i++)
         if(st.intents[i].active && st.intents[i].sym == sym) return i;
      return -1;
   }
   int ActivePositions()
   {
      int c = 0;
      for(int i = 0; i < TP_MAX_POS; i++) if(st.pos[i].active) c++;
      return c;
   }
   double OpenRisk()
   {
      double r = 0;
      for(int i = 0; i < TP_MAX_POS; i++) if(st.pos[i].active) r += st.pos[i].estRisk;
      for(int i = 0; i < TP_MAX_INTENTS; i++) if(st.intents[i].active) r += st.intents[i].budget;
      return r;
   }
   double ReservedExitCharges()
   {
      double r = 0;
      for(int i = 0; i < TP_MAX_POS; i++)
         if(st.pos[i].active) r += cfg.commPerLot[st.pos[i].sym] * st.pos[i].volume;
      return r;
   }

   // The first fill of a logical entry counts once, whatever the number of partial fills or callbacks.
   int AdoptFill(int ii, ulong ticket, double price, double volume, i64 time)
   {
      int k = -1;
      for(int i = 0; i < TP_MAX_POS; i++) if(!st.pos[i].active) { k = i; break; }
      if(k < 0) { Fault("POSITION_TABLE_FULL", true); return -1; }
      st.pos[k].Clear();
      st.pos[k].active = true;
      st.pos[k].ticket = ticket;
      st.pos[k].sym = st.intents[ii].sym;
      st.pos[k].strat = st.intents[ii].strat;
      st.pos[k].exitMode = cfg.exitMode;
      st.pos[k].isBuy = st.intents[ii].isBuy;
      st.pos[k].volume = volume;
      st.pos[k].maxVolume = volume;
      st.pos[k].plannedVolume = st.intents[ii].volume;
      st.pos[k].P0 = price;
      st.pos[k].S0 = st.intents[ii].S0;
      st.pos[k].D0 = MathAbs(price - st.pos[k].S0);
      st.pos[k].levelLH = st.intents[ii].levelLH;
      st.pos[k].target = TP_TargetPrice(st.pos[k].isBuy, price, st.pos[k].D0, TP_TargetR(cfg.exitMode), spec[st.pos[k].sym].tick);
      st.pos[k].plannedBudget = st.intents[ii].budget;
      st.pos[k].estRisk = st.intents[ii].budget;
      st.pos[k].openTime = time;
      st.pos[k].lastBar = TP_FloorBar(time, TP_M15_SEC);
      st.pos[k].lastDayBar = TP_FloorBar(time, TP_DAY_SEC);
      st.pos[k].key = st.intents[ii].key;
      st.led.entriesToday++;
      st.intents[ii].Clear();
      dirty = true;
      Event("FILL " + st.pos[k].key + " price=" + TP_D(price, 6) + " vol=" + TP_D(volume, 2));
      return k;
   }

   void ScanPositions(i64 now)
   {
      int n = Host_PosCount();
      bool present[TP_MAX_POS];
      for(int i = 0; i < TP_MAX_POS; i++) present[i] = false;
      for(int i = 0; i < n; i++)
      {
         TP_BrokerPos p;
         if(!Host_PosGet(i, p)) continue;
         if(p.magic != cfg.magic || p.sym < 0)
         {
            Fault("FOREIGN_POSITION ticket=" + TP_I((i64)p.ticket), false);  // never liquidated automatically
            continue;
         }
         int k = FindPos(p.ticket);
         if(k < 0)
         {
            int ii = FindIntent(p.sym);
            if(ii < 0) { Fault("UNRECOGNISED_POSITION ticket=" + TP_I((i64)p.ticket), false); continue; }
            k = AdoptFill(ii, p.ticket, p.priceOpen, p.volume, p.timeOpen);
            if(k < 0) continue;
         }
         present[k] = true;
         st.pos[k].missingSince = 0;
         VerifyPosition(k, p, now);
      }
      for(int k = 0; k < TP_MAX_POS; k++)
      {
         if(!st.pos[k].active || present[k]) continue;
         if(st.pos[k].dealIn > 0 && st.pos[k].dealOut >= st.pos[k].dealIn - 0.0000001)
         {
            FinalizePosition(k, now);
            continue;
         }
         // History can lag the position list. Do not report flat until deals confirm it.
         if(st.pos[k].missingSince == 0) { st.pos[k].missingSince = now; dirty = true; }
         else if(now - st.pos[k].missingSince > 60)
         {
            Fault("POSITION_VANISHED ticket=" + TP_I((i64)st.pos[k].ticket), false);
            FinalizePosition(k, now);
         }
      }
   }

   void VerifyPosition(int k, const TP_BrokerPos &p, i64 now)
   {
      double tick = spec[st.pos[k].sym].tick;
      double tol = tick * 0.5;
      // Delayed or partial fills of the same logical entry.
      if(p.volume > st.pos[k].maxVolume + 0.0000001)
      {
         if(p.volume > st.pos[k].plannedVolume + 0.0000001)
         {
            Fault("VOLUME_ABOVE_PLAN ticket=" + TP_I((i64)p.ticket), true);
            return;
         }
         st.pos[k].maxVolume = p.volume;
         st.pos[k].volume = p.volume;
         st.pos[k].verified = false;
         dirty = true;
      }
      else if(p.volume < st.pos[k].volume - 0.0000001)
      {
         st.pos[k].volume = p.volume;
         dirty = true;
         if(st.pos[k].partialState == 1)
         {
            st.pos[k].partialState = 2;
            Event("PARTIAL_CONFIRMED " + st.pos[k].key);
         }
         else if(!st.pos[k].closeReq) Fault("UNEXPECTED_VOLUME_CHANGE ticket=" + TP_I((i64)p.ticket), false);
      }

      if(!st.pos[k].verified)
      {
         st.pos[k].P0 = p.priceOpen;
         st.pos[k].D0 = MathAbs(st.pos[k].P0 - st.pos[k].S0);
         st.pos[k].target = TP_TargetPrice(st.pos[k].isBuy, st.pos[k].P0, st.pos[k].D0, TP_TargetR(st.pos[k].exitMode), tick);
         if(p.sl <= 0 || p.tp <= 0 || MathAbs(p.sl - st.pos[k].S0) > tol)
         {
            st.pos[k].exitReason = TP_X_UNSAFE;
            Fault("MISSING_PROTECTION ticket=" + TP_I((i64)p.ticket), true);
            return;
         }
         double loss = 0;
         if(!Host_CalcProfit(st.pos[k].sym, st.pos[k].isBuy, p.volume, st.pos[k].P0, st.pos[k].S0, loss))
         {
            st.pos[k].exitReason = TP_X_UNSAFE;
            Fault("RISK_UNVERIFIABLE ticket=" + TP_I((i64)p.ticket), true);
            return;
         }
         double est = MathAbs(loss) + cfg.commPerLot[st.pos[k].sym] * p.volume;
         st.pos[k].estRisk = est;
         if(est > st.pos[k].plannedBudget * (1.0 + cfg.overrunTol) + TP_EPS)
         {
            st.pos[k].exitReason = TP_X_UNSAFE;
            Fault("RISK_OVERRUN planned=" + TP_D(st.pos[k].plannedBudget, 4) + " actual=" + TP_D(est, 4), true);
            return;
         }
         st.pos[k].curSL = p.sl;
         st.pos[k].curTP = p.tp;
         st.pos[k].verified = true;
         dirty = true;
         if(MathAbs(p.tp - st.pos[k].target) > tol)
         {
            // Target is recalculated from the actual fill. Protection stays in place throughout.
            TP_SendResult res;
            Host_Modify(p.ticket, st.pos[k].sym, st.pos[k].curSL, st.pos[k].target, res);
            if(res.cls == TP_SEND_OK) st.pos[k].curTP = st.pos[k].target;
         }
         return;
      }

      if(p.sl <= 0)
      {
         st.pos[k].exitReason = TP_X_UNSAFE;
         Fault("PROTECTION_REMOVED ticket=" + TP_I((i64)p.ticket), true);
         return;
      }
      if(st.pos[k].modPending && MathAbs(p.sl - st.pos[k].modSL) <= tol)
      {
         st.pos[k].curSL = p.sl;
         st.pos[k].modPending = false;
         st.pos[k].modFails = 0;
         dirty = true;
      }
      else if(MathAbs(p.sl - st.pos[k].curSL) > tol)
      {
         Fault("PROTECTION_CHANGED ticket=" + TP_I((i64)p.ticket), false);
         st.pos[k].curSL = p.sl;
         dirty = true;
      }
      if(MathAbs(p.tp - st.pos[k].curTP) > tol)
      {
         if(MathAbs(p.tp - st.pos[k].target) <= tol) st.pos[k].curTP = p.tp;
         else { Fault("TARGET_CHANGED ticket=" + TP_I((i64)p.ticket), false); st.pos[k].curTP = p.tp; }
         dirty = true;
      }
   }

   // Broker-confirmed closure. Net includes every charge booked on the position's deals.
   void FinalizePosition(int k, i64 now)
   {
      int s = st.pos[k].sym;
      i64 exitT = (st.pos[k].lastExitTime > 0) ? st.pos[k].lastExitTime : now;
      if(st.pos[k].exitReason == TP_X_NONE) st.pos[k].exitReason = TP_X_BROKER;
      TP_LedgerPositionClosed(st.led, st.pos[k].netPnl);
      st.lastExit[s] = exitT;
      Host_Audit(TP_AUDIT_TRADE, TP_AuditTrade(exitT, cfg.canon[s], st.pos[k], cfgHash));
      Event("CLOSED " + st.pos[k].key + " net=" + TP_D(st.pos[k].netPnl, 2));
      st.pos[k].Clear();
      closedTrades++;
      dirty = true;
   }

   // Timeout means unknown. After the wait with no position or deal the entry is treated as not filled.
   // The bar is already consumed, so there is no retry and no chase.
   void ResolveIntents(i64 now)
   {
      for(int i = 0; i < TP_MAX_INTENTS; i++)
      {
         if(!st.intents[i].active) continue;
         if(now - st.intents[i].sentTime > 60)
         {
            Event("INTENT_EXPIRED_NO_FILL " + st.intents[i].key + (st.intents[i].unknownOutcome ? " unknown_outcome" : ""));
            if(st.intents[i].unknownOutcome) Host_Alert("Entry outcome was unknown and no fill appeared: " + st.intents[i].key);
            st.intents[i].Clear();
            dirty = true;
         }
      }
   }

   // Daily boundary. A live crossing stores raw equity. Anything else reconstructs from the ledger,
   // or leaves the day unverified with entries blocked until the next verified midnight.
   void RollDay(i64 now, double equity)
   {
      i64 midnight = TP_FloorBar(now, TP_DAY_SEC);
      if(midnight == st.led.dayKey) return;
      bool liveCrossing = (st.lastCycle > 0 && st.lastCycle >= midnight - 600 && now - midnight <= 600);
      if(!liveCrossing && QuietGapCrossing(now, midnight)) liveCrossing = true;
      if(liveCrossing)
      {
         TP_LedgerNewDay(st.led, equity, midnight);
         Event("NEW_DAY E0=" + TP_D(equity, 2));
      }
      else if(!ReconstructDay(midnight))
      {
         TP_LedgerNewDay(st.led, equity, midnight);
         st.led.dayValid = false;
         Event("DAY_UNVERIFIED waiting for next verified midnight");
      }
      dirty = true;
   }

   // A weekend with no trading day in between, observed up to the last hour of the previous trading day and
   // again just after the new midnight, is equivalent to a live crossing: nothing can trade while the market
   // is closed. In live trading the timer crosses weekends anyway; the Strategy Tester sends no ticks then.
   bool QuietGapCrossing(i64 now, i64 midnight)
   {
      if(st.lastCycle <= 0 || now - midnight > 3600) return false;
      i64 lastDay = TP_FloorBar(st.lastCycle, TP_DAY_SEC);
      if(st.lastCycle < lastDay + TP_DAY_SEC - 3600) return false;
      for(i64 d = lastDay + TP_DAY_SEC; d < midnight; d += TP_DAY_SEC)
      {
         int w = TP_Weekday(d);
         if(w != 0 && w != 6) return false;
      }
      return true;
   }

   bool ReconstructDay(i64 midnight)
   {
      ulong ids[64];
      double dIn[64], dOut[64], net[64];
      for(int i = 0; i < 64; i++) { ids[i] = 0; dIn[i] = 0; dOut[i] = 0; net[i] = 0; }
      int cnt = 0;
      double cash = 0, tradeNet = 0;
      int entries = 0, streak = 0;
      int n = Host_DealCount(midnight);
      for(int i = 0; i < n; i++)
      {
         TP_Deal d;
         if(!Host_DealGet(i, d)) return false;
         if(d.time < midnight) continue;
         if(d.kind == TP_DEAL_BALANCE) { cash += d.amount; continue; }
         if(d.kind == TP_DEAL_OTHER) return false;
         if(d.magic != cfg.magic && d.kind == TP_DEAL_TRADE_IN) return false;
         int x = -1;
         for(int j = 0; j < cnt; j++) if(ids[j] == d.positionId) x = j;
         if(d.kind == TP_DEAL_TRADE_IN)
         {
            if(x < 0)
            {
               if(cnt >= 64) return false;
               x = cnt; cnt++;
               ids[x] = d.positionId; dIn[x] = 0; dOut[x] = 0; net[x] = 0;
               entries++;
            }
            dIn[x] += d.volume;
         }
         else
         {
            if(x < 0) return false;  // position spanned midnight, so midnight equity cannot be proven
            dOut[x] += d.volume;
         }
         net[x] += d.amount;
         tradeNet += d.amount;
         if(d.kind == TP_DEAL_TRADE_OUT && dOut[x] >= dIn[x] - 0.0000001)
         {
            if(net[x] > 0) streak = 0;
            else if(net[x] < 0) streak++;
         }
      }
      int np = Host_PosCount();
      for(int i = 0; i < np; i++)
      {
         TP_BrokerPos p;
         if(Host_PosGet(i, p) && p.timeOpen < midnight) return false;
      }
      double e0 = Host_Balance() - tradeNet - cash;
      if(e0 <= 0) return false;
      TP_LedgerNewDay(st.led, e0, midnight);
      st.led.Fday = cash;
      st.led.entriesToday = entries;
      st.led.consecLosses = streak;
      Event("DAY_RECONSTRUCTED E0=" + TP_D(e0, 2) + " entries=" + TP_I(entries) + " streak=" + TP_I(streak));
      return true;
   }

   // ---------- step 2: locks and flattening ----------
   bool SessionLocked(i64 now)
   {
      i64 u = TP_ToUtcBestEffort(clk, now);
      return st.led.sessionLockUtcDay == TP_UtcDay(u);
   }

   void EvaluateLocks(i64 now)
   {
      // Equity is only trusted while connected. The time-based session lock below always runs.
      if(Host_Connected() && TP_LedgerEvaluate(cfg, st.led, Host_Equity(), ReservedExitCharges()))
      {
         dirty = true;
         Persist();
         Host_Alert("Lock set. daily=" + st.led.reasonDaily + " overall=" + st.led.reasonOverall);
         Event("LOCK daily=" + st.led.reasonDaily + " overall=" + st.led.reasonOverall);
      }
      i64 u = TP_ToUtcBestEffort(clk, now);
      if(!cfg.holdOvernight && TP_IsWeekday(u) && TP_SecOfDay(u) >= cfg.flattenSec && st.led.sessionLockUtcDay != TP_UtcDay(u))
      {
         st.led.sessionLockUtcDay = TP_UtcDay(u);
         dirty = true;
         Persist();
         Event("SESSION_LOCK");
      }
      bool need = (st.led.lockDaily && cfg.dailyLockFlatten) || st.led.lockOverall || st.led.lockEmergency || st.led.lockFaultFlatten || SessionLocked(now);
      if(need && ActivePositions() > 0 && !st.led.flattenPending)
      {
         st.led.flattenPending = true;
         dirty = true;
         Persist();
         Event("FLATTEN_PENDING");
      }
   }

   void RequestClose(int k, int reason, i64 now)
   {
      if(st.pos[k].closeReq && now - st.pos[k].closeTime < 2) return;  // reconcile before retrying
      st.pos[k].closeReq = true;
      st.pos[k].closeTime = now;
      if(st.pos[k].exitReason == TP_X_NONE) st.pos[k].exitReason = reason;
      Persist();
      TP_SendResult res;
      Host_Close(st.pos[k].ticket, st.pos[k].sym, st.pos[k].isBuy, st.pos[k].volume, res);
      if(res.cls != TP_SEND_OK)
         AlertOnce("Close not confirmed ticket=" + TP_I((i64)st.pos[k].ticket) + " code=" + TP_I(res.retcode));
   }

   void ProcessFlatten(i64 now)
   {
      if(!st.led.flattenPending) return;
      if(ActivePositions() == 0)
      {
         // Broker state has confirmed every close by this point.
         st.led.flattenPending = false;
         dirty = true;
         Event("FLAT_CONFIRMED");
         return;
      }
      if(!Host_Connected())
      {
         AlertOnce("Flatten pending and terminal disconnected. Broker stops remain in place.");
         return;
      }
      Host_CancelOwnPending();
      for(int k = 0; k < TP_MAX_POS; k++)
         if(st.pos[k].active) RequestClose(k, TP_X_FLATTEN, now);
   }

   // ---------- step 3: per-position management ----------
   void ManagePositions(i64 now)
   {
      if(st.led.flattenPending || !Host_Connected()) return;
      for(int k = 0; k < TP_MAX_POS; k++)
      {
         if(!st.pos[k].active || !st.pos[k].verified) continue;
         if(st.pos[k].closeReq)
         {
            RequestClose(k, st.pos[k].exitReason, now);
            continue;
         }
         if(st.pos[k].exitMode == TP_FIXED_V1) continue;
         ManageOne(k, now);
      }
   }

   void ManageOne(int k, i64 now)
   {
      int s = st.pos[k].sym;
      TP_Quote q;
      if(!Host_GetQuote(s, q) || !q.ok) return;
      TP_ExitInput in;
      in.bid = q.bid; in.ask = q.ask;
      in.tick = spec[s].tick;
      in.stopDist = spec[s].stopsLevelPts * spec[s].point;
      in.freezeDist = spec[s].freezeLevelPts * spec[s].point;
      in.volMin = spec[s].volMin; in.volStep = spec[s].volStep;
      in.close1 = 0; in.atr1 = 0; in.low14 = 0; in.high14 = 0;
      i64 bar = TP_FloorBar(now, TP_M15_SEC);
      in.newBar = (bar > st.pos[k].lastBar);
      in.barsOk = false;
      if(st.pos[k].exitMode == TP_CHANDELIER_V1)
      {
         in.newBar = false;
         ChandelierInputs(k, now, in);
      }
      else if(in.newBar)
      {
         if(Host_CopyBars(s, TP_M15_SEC, TP_M15_WINDOW + 2, mkt.m15))
         {
            TP_KeepClosed(mkt.m15, TP_M15_SEC, bar);
            if(mkt.m15.n >= 20)
            {
               TP_CalcATR(mkt.m15, 14, 0, mkt.atr14);
               int n = mkt.m15.n;
               in.close1 = mkt.m15.b[TP_Ix(n, 1)].c;
               in.atr1 = mkt.atr14.v[TP_Ix(n, 1)];
               in.low14 = mkt.m15.b[TP_Ix(n, 1)].l;
               in.high14 = mkt.m15.b[TP_Ix(n, 1)].h;
               for(int j = 2; j <= 4; j++)
               {
                  in.low14 = MathMin(in.low14, mkt.m15.b[TP_Ix(n, j)].l);
                  in.high14 = MathMax(in.high14, mkt.m15.b[TP_Ix(n, j)].h);
               }
               in.barsOk = (mkt.m15.b[TP_Ix(n, 1)].t == bar - TP_M15_SEC && in.atr1 > 0);
            }
         }
         if(in.barsOk) { st.pos[k].lastBar = bar; dirty = true; }
         else in.newBar = false;   // try again next cycle; a missing bar never counts as complete
      }

      TP_ExitAction a;
      TP_EvalExit(st.pos[k], in, a);
      if(a.stateChanged) { dirty = true; Persist(); }

      if(a.closeReason != TP_X_NONE)
      {
         if(a.closeReason == TP_X_PARTIAL_UNAVAILABLE) Event("PARTIAL_UNAVAILABLE " + st.pos[k].key);
         RequestClose(k, a.closeReason, now);
         return;
      }
      if(a.partial)
      {
         SendPartial(k, now);
         return;
      }
      // A partial that has not been confirmed retries only while the broker volume is unchanged.
      if(st.pos[k].partialState == 1 && now - st.pos[k].closeTime >= 15)
      {
         SendPartial(k, now);
         return;
      }
      if(a.modify) SendModify(k, a.newSL, now);
   }

   void SendPartial(int k, i64 now)
   {
      st.pos[k].closeTime = now;
      dirty = true;
      Persist();
      TP_SendResult res;
      Host_Close(st.pos[k].ticket, st.pos[k].sym, st.pos[k].isBuy, st.pos[k].partialVol, res);
      if(res.cls != TP_SEND_OK) AlertOnce("Partial close not confirmed code=" + TP_I(res.retcode));
   }

   void SendModify(int k, double newSL, i64 now)
   {
      if(now - st.pos[k].modTime < 3) return;  // no duplicates on every tick
      st.pos[k].modPending = true;
      st.pos[k].modSL = newSL;
      st.pos[k].modTime = now;
      dirty = true;
      Persist();
      TP_SendResult res;
      Host_Modify(st.pos[k].ticket, st.pos[k].sym, newSL, st.pos[k].curTP, res);
      if(res.cls == TP_SEND_OK || res.cls == TP_SEND_UNKNOWN) return;
      // Rejected: the old broker stop stays, and the intent stays latched for a later retry.
      st.pos[k].modPending = false;
      st.pos[k].modFails++;
      AlertOnce("Stop modification rejected ticket=" + TP_I((i64)st.pos[k].ticket) + " code=" + TP_I(res.retcode));
      if(st.pos[k].modFails >= 5) Fault("MODIFY_REPEATED_FAILURE ticket=" + TP_I((i64)st.pos[k].ticket), false);
   }

   // ---------- step 4: entries ----------
   int EntryGate(i64 now)
   {
      if(st.led.lockFault || st.led.lockFaultFlatten || recoveryFailed) return TP_R_LOCKED;
      if(st.led.lockOverall || st.led.lockEmergency || st.led.lockDaily) return TP_R_LOCKED;
      if(st.led.flattenPending || SessionLocked(now)) return TP_R_LOCKED;
      if(st.led.pauseEntries) return TP_R_PAUSED;
      if(!st.led.dayValid) return TP_R_DAY_UNVERIFIED;
      if(!Host_Connected()) return TP_R_DISCONNECTED;
      return TP_R_OK;
   }

   void EvaluateEntries(i64 now)
   {
      if(TP_IsD1Strategy(cfg.strategies[0])) { EvaluateEntriesD1(now); return; }
      i64 bar = TP_FloorBar(now, TP_M15_SEC);
      for(int s = 0; s < cfg.nSymbols; s++)
      {
         if(st.consumed[s] == bar) continue;
         st.consumed[s] = bar;   // the bar is consumed even if the entry is skipped
         dirty = true;
         int gate = EntryGate(now);
         if(gate == TP_R_OK && (FindPosBySymbol(s) >= 0 || FindIntent(s) >= 0)) gate = TP_R_EXPOSURE;
         if(gate != TP_R_OK) { lastReason[s] = gate; continue; }
         EvaluateSymbol(s, bar, now);
      }
   }

   void EvaluateSymbol(int s, i64 bar, i64 now)
   {
      if(!Host_CopyBars(s, TP_H1_SEC, TP_H1_REQUIRED + 2, mkt.h1) || !Host_CopyBars(s, TP_M15_SEC, TP_SERIES_MAX, mkt.m15))
      {
         lastReason[s] = TP_R_DATA_MISSING;
         return;
      }
      TP_BuildMarket(mkt, bar);
      for(int k = 0; k < cfg.nStrategies; k++)
      {
         TP_Signal sig;
         TP_EvalSignal(cfg, mkt, clk, cfg.strategies[k], bar, sig);
         TP_RelVol rv;
         TP_Quote q;
         TP_Geometry g;
         if(sig.reason == TP_R_OK || sig.reason == TP_R_NO_SIGNAL)
            TP_CalcRelVol(mkt.m15, TP_Ix(mkt.m15.n, 1), clk, cfg.volDays, cfg.volMinSamples, rv);
         if(!sig.valid)
         {
            lastReason[s] = sig.reason;
            Decision(s, now, sig, sig.reason, rv, q, g, 0, 0);
            continue;
         }
         // The earlier-registered setup has priority for this bar, so stop after the first signal.
         double volume = 0, budget = 0;
         int r = PrepareAndSend(s, sig, rv, now, q, g, volume, budget);
         lastReason[s] = r;
         Decision(s, now, sig, r, rv, q, g, volume, budget);
         return;
      }
   }

   int PreTradeChecks(int s, const TP_Signal &sig, i64 now, i64 nowUtc, TP_Quote &q, TP_Geometry &g, double &commPerLot, double &valuePerUnit)
   {
      if(!Host_GetQuote(s, q) || !q.ok) return TP_R_QUOTE_MISSING;
      if(now - q.time > cfg.quoteMaxAgeSec) return TP_R_QUOTE_STALE;
      double spread = q.ask - q.bid;
      if(cfg.phase <= 1)
      {
         if(!TP_LE(spread, cfg.spreadPipsMax * 0.0001)) return TP_R_SPREAD;
      }
      else
      {
         double med = 0;
         if(!TP_MedianWindowSpread(mkt.m15, clk, TP_ToUtcBestEffort(clk, sig.decisionBar), cfg.volDays, cfg.entryStartSec, cfg.entryCutoffSec, spec[s].point, med))
            return TP_R_DATA_MISSING;
         if(!TP_LE(spread, cfg.spreadMedianMult * med)) return TP_R_SPREAD;
      }
      int nr = TP_NewsCheck(news, cfg.canon[s], nowUtc, cfg.newsWindowSec);
      if(nr != TP_R_OK) return nr;
      if(!TP_DriftOk(sig.isBuy, q.ask, q.bid, sig.close1, sig.atr, cfg.driftAtr)) return TP_R_DRIFT;
      double entry = sig.isBuy ? q.ask : q.bid;
      TP_CalcGeometry(mkt.m15, sig.isBuy, sig.atr, entry, spec[s], cfg.exitMode, g);
      if(g.reason != TP_R_OK) return g.reason;
      if(!cfg.commKnown[s] || !cfg.slipKnown[s]) return TP_R_COST_UNKNOWN;
      double probe = 100.0 * spec[s].tick;
      double pv = 0;
      if(!Host_CalcProfit(s, true, 1.0, q.ask, q.ask + probe, pv) || pv <= 0) return TP_R_COST_UNKNOWN;
      valuePerUnit = pv / probe;
      commPerLot = cfg.commPerLot[s];
      if(!TP_CostOk(spread, commPerLot / valuePerUnit, cfg.slipPrice[s], g.D, cfg.maxCostFraction)) return TP_R_COST_CAP;
      return TP_R_OK;
   }

   bool KeySeen(string key)
   {
      for(int i = 0; i < TP_MAX_KEYS; i++) if(st.keys[i] == key) return true;
      return false;
   }

   int PrepareAndSend(int s, const TP_Signal &sig, const TP_RelVol &rv, i64 now, TP_Quote &q, TP_Geometry &g, double &volume, double &budget)
   {
      i64 decUtc, nowUtc;
      if(!TP_ToUtc(clk, sig.decisionBar, decUtc) || !TP_ToUtc(clk, now, nowUtc)) return TP_R_CLOCK_UNCERTAIN;
      int wr = TP_CheckWindow(cfg, decUtc);
      if(wr != TP_R_OK) return wr;
      if(now - sig.decisionBar > cfg.entryWindowSec) return TP_R_LATE_FOR_BAR;
      if(!TP_CooldownClear(st.lastExit[s], sig.decisionBar)) return TP_R_COOLDOWN;
      if(st.led.entriesToday >= cfg.maxEntriesDay) return TP_R_MAX_ENTRIES;
      int ar = TP_CheckAtrSpike(mkt.atr14, sig.atr);
      if(ar != TP_R_OK) return ar;
      if(cfg.volConf)
      {
         if(!rv.ok) return TP_R_VOL_DATA;
         if(!TP_GE(rv.tickVol, cfg.volMult * rv.median)) return TP_R_VOL_LOW;
      }
      // Portfolio caps, checked before any request so account limits stay atomic.
      int open = ActivePositions();
      for(int i = 0; i < TP_MAX_INTENTS; i++) if(st.intents[i].active) open++;
      if(open >= cfg.maxOpenPositions) return TP_R_MAX_POSITIONS;
      int newDir = TP_UsdDirection(cfg.canon[s], sig.isBuy);
      if(newDir != 0)
      {
         int same = 0;
         for(int i = 0; i < TP_MAX_POS; i++)
            if(st.pos[i].active && TP_UsdDirection(cfg.canon[st.pos[i].sym], st.pos[i].isBuy) == newDir) same++;
         for(int i = 0; i < TP_MAX_INTENTS; i++)
            if(st.intents[i].active && TP_UsdDirection(cfg.canon[st.intents[i].sym], st.intents[i].isBuy) == newDir) same++;
         if(same >= cfg.maxSameUsd) return TP_R_USD_EXPOSURE;
      }

      double commPerLot = 0, valuePerUnit = 0;
      int pr = PreTradeChecks(s, sig, now, nowUtc, q, g, commPerLot, valuePerUnit);
      if(pr != TP_R_OK) return pr;

      double entry = sig.isBuy ? q.ask : q.bid;
      double loss = 0;
      if(!Host_CalcProfit(s, sig.isBuy, 1.0, entry, g.S0, loss)) return TP_R_COST_UNKNOWN;
      TP_SizingInput in;
      in.equity = Host_Equity();
      in.riskFraction = cfg.riskFraction;
      in.dailyFloor = TP_DailyFloor(cfg, st.led);
      in.overallFloor = TP_OverallFloor(cfg, st.led);
      in.otherOpenRisk = OpenRisk();
      in.reservedCharges = 0;  // round-trip charges of open positions are already inside otherOpenRisk
      in.maxOpenRiskFrac = cfg.maxOpenRiskFrac;
      in.lossPerLot = MathAbs(loss);
      in.commPerLot = commPerLot;
      in.slipPerLot = cfg.slipPrice[s] * valuePerUnit;
      in.volMin = spec[s].volMin; in.volMax = spec[s].volMax; in.volStep = spec[s].volStep;
      TP_SizingResult sz;
      TP_CalcSize(in, sz);
      budget = sz.budget;
      if(sz.reason != TP_R_OK) return sz.reason;
      volume = sz.volume;

      string key = account + "|" + TP_StrategyName(sig.strat) + "|" + cfg.canon[s] + "|" + TP_I(decUtc) + "|" + (sig.isBuy ? "B" : "S");
      if(KeySeen(key)) return TP_R_DUPLICATE;

      TP_EntryRequest req;
      req.sym = s; req.isBuy = sig.isBuy; req.volume = volume; req.price = entry; req.sl = g.S0; req.tp = g.target;
      req.deviationPrice = cfg.slipPrice[s];
      req.comment = "GTP" + TP_I(sig.strat) + "_" + TP_I(decUtc);
      if(!Host_OrderCheck(req)) return TP_R_ORDER_CHECK;

      // Final recheck at the latest quote. Locks and exposure were resolved earlier in this same cycle.
      TP_Quote q2; TP_Geometry g2;
      int pr2 = PreTradeChecks(s, sig, now, nowUtc, q2, g2, commPerLot, valuePerUnit);
      if(pr2 != TP_R_OK) return pr2;
      double entry2 = sig.isBuy ? q2.ask : q2.bid;
      double loss2 = 0;
      if(!Host_CalcProfit(s, sig.isBuy, volume, entry2, g2.S0, loss2)) return TP_R_COST_UNKNOWN;
      if(MathAbs(loss2) + volume * (commPerLot + cfg.slipPrice[s] * valuePerUnit) > budget + TP_EPS) return TP_R_BUDGET;
      q = q2; g = g2;
      req.price = entry2; req.sl = g2.S0; req.tp = g2.target;

      // Persist the intent before submission.
      int ii = -1;
      for(int i = 0; i < TP_MAX_INTENTS; i++) if(!st.intents[i].active) { ii = i; break; }
      if(ii < 0) return TP_R_EXPOSURE;
      st.intents[ii].active = true;
      st.intents[ii].key = key;
      st.intents[ii].sym = s;
      st.intents[ii].strat = sig.strat;
      st.intents[ii].isBuy = sig.isBuy;
      st.intents[ii].levelLH = g2.levelLH;
      st.intents[ii].S0 = g2.S0;
      st.intents[ii].volume = volume;
      st.intents[ii].budget = budget;
      st.intents[ii].sentTime = now;
      st.keys[st.keyNext] = key;
      st.keyNext = (st.keyNext + 1) % TP_MAX_KEYS;
      dirty = true;
      if(!Persist())
      {
         st.intents[ii].Clear();
         return TP_R_LOCKED;
      }

      TP_SendResult res;
      Host_SendEntry(req, res);
      if(res.cls == TP_SEND_REJECT || res.cls == TP_SEND_MARKET_CLOSED || res.cls == TP_SEND_ILLEGAL_STOP)
      {
         st.intents[ii].Clear();
         dirty = true;
         Event("ENTRY_REJECTED " + key + " code=" + TP_I(res.retcode));
         return TP_R_SEND_REJECT;
      }
      if(res.cls == TP_SEND_UNKNOWN)
      {
         st.intents[ii].unknownOutcome = true;
         dirty = true;
         Event("ENTRY_UNKNOWN " + key + " code=" + TP_I(res.retcode));
      }
      return TP_R_OK;
   }


   // ================= Research version 4.0 =================
   // D1 inputs for CHANDELIER_V1: best close since entry and ATR20[1], once per new D1 bar.
   void ChandelierInputs(int k, i64 now, TP_ExitInput &in)
   {
      int s = st.pos[k].sym;
      i64 day = TP_FloorBar(now, TP_DAY_SEC);
      in.trailMult = TP_D1AtrMult(cfg, st.pos[k].strat);
      in.dayNewBar = (day > st.pos[k].lastDayBar);
      in.dayOk = false;
      if(!in.dayNewBar) return;
      if(!Host_CopyBars(s, TP_DAY_SEC, 600, mkt.d1)) return;
      TP_BuildMarketD1(mkt, now);
      int n = mkt.d1.n;
      if(n < 21) return;
      i64 entryDay = TP_FloorBar(st.pos[k].openTime, TP_DAY_SEC);
      bool found = false;
      double ref = 0;
      for(int i = n - 1; i >= 0 && mkt.d1.b[i].t >= entryDay; i--)
      {
         double c = mkt.d1.b[i].c;
         if(!found || (st.pos[k].isBuy ? c > ref : c < ref)) ref = c;
         found = true;
      }
      if(!found) return;
      in.trailRef = ref;
      in.atrD1 = mkt.atrD1.v[n - 1];
      in.dayOk = (in.atrD1 > 0);
      if(in.dayOk) { st.pos[k].lastDayBar = day; dirty = true; }
   }

   // Decision D2: when the allowance above the overall floor cannot fund the minimum lot, latch OVERALL_LOCK.
   bool MinLotOverallLock(int s, double perLot)
   {
      if(!cfg.minLotOverallLock) return false;
      double allowance = Host_Equity() - TP_OverallFloor(cfg, st.led) - OpenRisk();
      if(allowance >= spec[s].volMin * perLot) return false;
      st.led.lockOverall = true;
      st.led.reasonOverall = "ALLOWANCE_BELOW_MIN_LOT";
      dirty = true;
      Persist();
      Host_Alert("OVERALL_LOCK: remaining allowance above the overall floor is below the minimum lot");
      Event("LOCK overall=ALLOWANCE_BELOW_MIN_LOT");
      return true;
   }

   int PortfolioCapsD1(int s, bool isBuy)
   {
      int open = ActivePositions();
      for(int i = 0; i < TP_MAX_INTENTS; i++) if(st.intents[i].active) open++;
      if(open >= cfg.maxOpenPositions) return TP_R_MAX_POSITIONS;
      int newDir = TP_UsdDirection(cfg.canon[s], isBuy);
      if(newDir != 0)
      {
         int same = 0;
         for(int i = 0; i < TP_MAX_POS; i++)
            if(st.pos[i].active && TP_UsdDirection(cfg.canon[st.pos[i].sym], st.pos[i].isBuy) == newDir) same++;
         for(int i = 0; i < TP_MAX_INTENTS; i++)
            if(st.intents[i].active && TP_UsdDirection(cfg.canon[st.intents[i].sym], st.intents[i].isBuy) == newDir) same++;
         if(same >= cfg.maxSameUsd) return TP_R_USD_EXPOSURE;
      }
      return TP_R_OK;
   }

   // Filter failures that may clear later inside the same day's entry window.
   bool D1Retryable(int r)
   {
      // WEEKEND: in US summer, 02:00 server on Monday is still Sunday in UTC; an hour later it is Monday.
      return (r == TP_R_NEWS_BLOCK || r == TP_R_NEWS_UNKNOWN || r == TP_R_QUOTE_STALE || r == TP_R_QUOTE_MISSING ||
              r == TP_R_COST_CAP || r == TP_R_ORDER_CHECK || r == TP_R_DISCONNECTED || r == TP_R_CLOCK_UNCERTAIN ||
              r == TP_R_WEEKEND);
   }

   void EvaluateEntriesD1(i64 now)
   {
      i64 bar = TP_FloorBar(now, TP_M15_SEC);
      i64 day = TP_FloorBar(now, TP_DAY_SEC);
      int hour = TP_SecOfDay(now) / 3600;   // server clock
      for(int s = 0; s < cfg.nSymbols; s++)
      {
         if(st.consumed[s] == bar) continue;   // at most one look per M15 bar
         st.consumed[s] = bar;
         dirty = true;
         if(st.consumedDay[s] == day) continue;
         if(hour < cfg.d1EntryStartHour) continue;   // wait for the window
         if(hour >= cfg.d1EntryEndHour) { st.consumedDay[s] = day; lastReason[s] = TP_R_OUTSIDE_WINDOW; continue; }
         int gate = EntryGate(now);
         if(gate == TP_R_OK && (FindPosBySymbol(s) >= 0 || FindIntent(s) >= 0)) gate = TP_R_EXPOSURE;
         if(gate != TP_R_OK)
         {
            lastReason[s] = gate;
            if(gate != TP_R_DISCONNECTED) st.consumedDay[s] = day;
            continue;
         }
         EvaluateSymbolD1(s, day, now);
      }
   }

   void EvaluateSymbolD1(int s, i64 day, i64 now)
   {
      TP_Signal sig;
      TP_RelVol rv;
      TP_Quote q;
      TP_Geometry g;
      sig.decisionBar = day;
      if(!Host_CopyBars(s, TP_DAY_SEC, 600, mkt.d1))
      {
         lastReason[s] = TP_R_DATA_MISSING;
         st.consumedDay[s] = day;
         return;
      }
      TP_BuildMarketD1(mkt, now);
      TP_EvalTrendD1(cfg, mkt, cfg.strategies[0], now, sig);
      sig.decisionBar = day;
      if(!sig.valid)
      {
         lastReason[s] = sig.reason;
         st.consumedDay[s] = day;
         Decision(s, now, sig, sig.reason, rv, q, g, 0, 0);
         return;
      }
      double volume = 0, budget = 0;
      int r = PrepareAndSendD1(s, sig, now, q, g, volume, budget);
      lastReason[s] = r;
      if(!D1Retryable(r)) st.consumedDay[s] = day;
      Decision(s, now, sig, r, rv, q, g, volume, budget);
   }

   int PreTradeChecksD1(int s, const TP_Signal &sig, i64 now, i64 nowUtc, TP_Quote &q, TP_Geometry &g, double &commPerLot, double &valuePerUnit)
   {
      if(!Host_GetQuote(s, q) || !q.ok) return TP_R_QUOTE_MISSING;
      if(now - q.time > cfg.quoteMaxAgeSec) return TP_R_QUOTE_STALE;
      int nr = TP_NewsCheck(news, cfg.canon[s], nowUtc, cfg.newsWindowSec);
      if(nr != TP_R_OK) return nr;
      double entry = sig.isBuy ? q.ask : q.bid;
      TP_CalcGeometryTrend(sig.isBuy, sig.atr, TP_D1AtrMult(cfg, sig.strat), entry, spec[s], g);
      if(g.reason != TP_R_OK) return g.reason;
      if(!cfg.commKnown[s] || !cfg.slipKnown[s]) return TP_R_COST_UNKNOWN;
      double probe = 100.0 * spec[s].tick;
      double pv = 0;
      if(!Host_CalcProfit(s, true, 1.0, q.ask, q.ask + probe, pv) || pv <= 0) return TP_R_COST_UNKNOWN;
      valuePerUnit = pv / probe;
      commPerLot = cfg.commPerLot[s];
      if(!TP_CostOk(q.ask - q.bid, commPerLot / valuePerUnit, cfg.slipPrice[s], g.D, cfg.maxCostFraction)) return TP_R_COST_CAP;
      return TP_R_OK;
   }

   int PrepareAndSendD1(int s, const TP_Signal &sig, i64 now, TP_Quote &q, TP_Geometry &g, double &volume, double &budget)
   {
      i64 nowUtc;
      if(!TP_ToUtc(clk, now, nowUtc)) return TP_R_CLOCK_UNCERTAIN;
      if(!TP_IsWeekday(nowUtc)) return TP_R_WEEKEND;
      if(!TP_CooldownClear(st.lastExit[s], TP_FloorBar(now, TP_M15_SEC))) return TP_R_COOLDOWN;
      if(st.led.entriesToday >= cfg.maxEntriesDay) return TP_R_MAX_ENTRIES;
      int pc = PortfolioCapsD1(s, sig.isBuy);
      if(pc != TP_R_OK) return pc;
      double commPerLot = 0, valuePerUnit = 0;
      int pr = PreTradeChecksD1(s, sig, now, nowUtc, q, g, commPerLot, valuePerUnit);
      if(pr != TP_R_OK) return pr;
      double entry = sig.isBuy ? q.ask : q.bid;
      double loss = 0;
      if(!Host_CalcProfit(s, sig.isBuy, 1.0, entry, g.S0, loss)) return TP_R_COST_UNKNOWN;
      TP_SizingInput in;
      in.equity = Host_Equity();
      in.riskFraction = cfg.riskFraction;
      in.dailyFloor = TP_DailyFloor(cfg, st.led);
      in.overallFloor = TP_OverallFloor(cfg, st.led);
      in.otherOpenRisk = OpenRisk();
      in.reservedCharges = 0;
      in.maxOpenRiskFrac = cfg.maxOpenRiskFrac;
      in.lossPerLot = MathAbs(loss);
      in.commPerLot = commPerLot;
      in.slipPerLot = cfg.slipPrice[s] * valuePerUnit;
      in.volMin = spec[s].volMin; in.volMax = spec[s].volMax; in.volStep = spec[s].volStep;
      TP_SizingResult sz;
      TP_CalcSize(in, sz);
      budget = sz.budget;
      if(sz.reason != TP_R_OK)
      {
         if(MinLotOverallLock(s, in.lossPerLot + in.commPerLot + in.slipPerLot)) return TP_R_LOCKED;
         return sz.reason;
      }
      volume = sz.volume;

      string key = account + "|" + TP_StrategyName(sig.strat) + "|" + cfg.canon[s] + "|D" + TP_I(TP_UtcDay(nowUtc)) + "|" + (sig.isBuy ? "B" : "S");
      if(KeySeen(key)) return TP_R_DUPLICATE;
      TP_EntryRequest req;
      req.sym = s; req.isBuy = sig.isBuy; req.volume = volume; req.price = entry; req.sl = g.S0; req.tp = g.target;
      req.deviationPrice = cfg.slipPrice[s];
      req.comment = "GTP" + TP_I(sig.strat) + "_D" + TP_I(TP_UtcDay(nowUtc));
      if(!Host_OrderCheck(req)) return TP_R_ORDER_CHECK;

      TP_Quote q2; TP_Geometry g2;
      int pr2 = PreTradeChecksD1(s, sig, now, nowUtc, q2, g2, commPerLot, valuePerUnit);
      if(pr2 != TP_R_OK) return pr2;
      double entry2 = sig.isBuy ? q2.ask : q2.bid;
      double loss2 = 0;
      if(!Host_CalcProfit(s, sig.isBuy, volume, entry2, g2.S0, loss2)) return TP_R_COST_UNKNOWN;
      if(MathAbs(loss2) + volume * (commPerLot + cfg.slipPrice[s] * valuePerUnit) > budget + TP_EPS) return TP_R_BUDGET;
      q = q2; g = g2;
      req.price = entry2; req.sl = g2.S0; req.tp = g2.target;

      int ii = -1;
      for(int i = 0; i < TP_MAX_INTENTS; i++) if(!st.intents[i].active) { ii = i; break; }
      if(ii < 0) return TP_R_EXPOSURE;
      st.intents[ii].active = true;
      st.intents[ii].key = key;
      st.intents[ii].sym = s;
      st.intents[ii].strat = sig.strat;
      st.intents[ii].isBuy = sig.isBuy;
      st.intents[ii].levelLH = g2.S0;
      st.intents[ii].S0 = g2.S0;
      st.intents[ii].volume = volume;
      st.intents[ii].budget = budget;
      st.intents[ii].sentTime = now;
      st.keys[st.keyNext] = key;
      st.keyNext = (st.keyNext + 1) % TP_MAX_KEYS;
      dirty = true;
      if(!Persist())
      {
         st.intents[ii].Clear();
         return TP_R_LOCKED;
      }
      TP_SendResult res;
      Host_SendEntry(req, res);
      if(res.cls == TP_SEND_REJECT || res.cls == TP_SEND_MARKET_CLOSED || res.cls == TP_SEND_ILLEGAL_STOP)
      {
         st.intents[ii].Clear();
         dirty = true;
         Event("ENTRY_REJECTED " + key + " code=" + TP_I(res.retcode));
         return TP_R_SEND_REJECT;
      }
      if(res.cls == TP_SEND_UNKNOWN)
      {
         st.intents[ii].unknownOutcome = true;
         dirty = true;
         Event("ENTRY_UNKNOWN " + key + " code=" + TP_I(res.retcode));
      }
      return TP_R_OK;
   }

   // ---------- plumbing ----------
   bool Persist()
   {
      string blob;
      st.revision = TP_SOURCE_REVISION;
      TP_StateSerialize(st, blob);
      if(!Host_SaveState(blob))
      {
         // Without durable state no new risk may be accepted.
         if(!st.led.lockFault) { st.led.lockFault = true; st.led.reasonFault = "PERSIST_FAILED"; Host_Alert("State could not be saved. Entries blocked."); }
         return false;
      }
      dirty = false;
      lastPersist = Host_ServerNow();
      return true;
   }

   void Fault(string reason, bool flatten)
   {
      bool isNew = !st.led.lockFault;
      st.led.lockFault = true;
      if(isNew) st.led.reasonFault = reason;
      if(flatten) st.led.lockFaultFlatten = true;
      dirty = true;
      if(isNew || flatten) { Event("FAULT " + reason); Host_Alert("FAULT_LOCK: " + reason); }
   }

   void Event(string text) { Host_Audit(TP_AUDIT_EVENT, TP_I(Host_ServerNow()) + "," + text); }

   void AlertOnce(string text)
   {
      if(text == lastAlertText) return;
      lastAlertText = text;
      Host_Alert(text);
      Event("ALERT " + text);
   }

   void Decision(int s, i64 now, const TP_Signal &sig, int reason, const TP_RelVol &rv, const TP_Quote &q, const TP_Geometry &g, double vol, double budget)
   {
      Host_Audit(TP_AUDIT_DECISION, TP_AuditDecision(now, TP_ToUtcBestEffort(clk, now), cfg.canon[s], sig, reason, rv, q, g, vol, budget, cfg.exitMode, cfgHash));
   }

   int CurrentState()
   {
      if(!booted) return TP_ST_BOOTSTRAP;
      if(st.led.lockFault || st.led.lockEmergency || recoveryFailed) return TP_ST_FAULT_LOCK;
      if(st.led.lockOverall) return TP_ST_OVERALL_LOCK;
      if(st.led.flattenPending) return TP_ST_FLATTEN_PENDING;
      if(st.led.lockDaily) return TP_ST_DAILY_LOCK;
      for(int i = 0; i < TP_MAX_INTENTS; i++) if(st.intents[i].active) return TP_ST_ENTRY_PENDING;
      if(ActivePositions() > 0) return TP_ST_OPEN;
      return TP_ST_READY;
   }

   string StateName()
   {
      switch(CurrentState())
      {
         case TP_ST_BOOTSTRAP: return "BOOTSTRAP";
         case TP_ST_READY: return "READY";
         case TP_ST_ENTRY_PENDING: return "ENTRY_PENDING";
         case TP_ST_OPEN: return "OPEN";
         case TP_ST_DAILY_LOCK: return "DAILY_LOCK";
         case TP_ST_OVERALL_LOCK: return "OVERALL_LOCK";
         case TP_ST_FAULT_LOCK: return "FAULT_LOCK";
         case TP_ST_FLATTEN_PENDING: return "FLATTEN_PENDING";
      }
      return "UNKNOWN";
   }

   string StatusText()
   {
      double eq = Host_Equity();
      i64 now = Host_ServerNow();
      i64 utc;
      bool clockOk = TP_ToUtc(clk, now, utc);
      string nl = "\n";
      string s = "GenusLab Trade Pilot ";
      s += TP_SOURCE_REVISION;
      s += " [" + StateName() + "]" + (owner ? "" : " READ-ONLY (another instance owns this account)") + nl;
      s += "Mode " + TP_ExitModeName(cfg.exitMode) + "  VOLCONF " + (cfg.volConf ? "on" : "off") + "  Paused " + (st.led.pauseEntries ? "yes" : "no") + nl;
      s += "Equity " + TP_D(eq, 2) + "  Daily net " + TP_D(TP_DailyNet(st.led, eq), 2) + "  Daily floor " + TP_D(TP_DailyFloor(cfg, st.led), 2) + nl;
      s += "High-water " + TP_D(st.led.H, 2) + "  Overall floor " + TP_D(TP_OverallFloor(cfg, st.led), 2) + "  Drawdown " + TP_D(st.led.H - (eq - st.led.F), 2) + nl;
      s += "Entries today " + TP_I(st.led.entriesToday) + "/" + TP_I(cfg.maxEntriesDay) + "  Loss streak " + TP_I(st.led.consecLosses) + "  Open risk " + TP_D(OpenRisk(), 2) + nl;
      s += "Clock ";
      s += (clockOk ? "ok" : "UNCERTAIN");
      s += "  Calendar ";
      s += (TP_NewsCheck(news, "EURUSD", TP_ToUtcBestEffort(clk, now), 0) == TP_R_NEWS_UNKNOWN ? "UNKNOWN" : "ok");
      s += nl;
      s += "Locks: daily=" + st.led.reasonDaily + " overall=" + st.led.reasonOverall + " fault=" + st.led.reasonFault + " emergency=" + st.led.reasonEmergency + nl;
      for(int i = 0; i < cfg.nSymbols; i++) s += cfg.canon[i] + ": " + TP_ReasonName(lastReason[i]) + nl;
      return s;
   }
};

#endif
