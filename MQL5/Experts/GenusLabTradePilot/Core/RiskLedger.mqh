// RiskLedger: position sizing, portfolio caps, daily and overall accounting.
#ifndef TP_RISKLEDGER_MQH
#define TP_RISKLEDGER_MQH
#include "Types.mqh"

// ---------- sizing ----------
struct TP_SizingInput
{
   double equity, riskFraction, dailyFloor, overallFloor;
   double otherOpenRisk;     // estimated risk of every other open position, including costs
   double reservedCharges;   // unbooked exit charges not already inside otherOpenRisk
   double maxOpenRiskFrac;
   double lossPerLot;        // absolute price loss, entry to S0, one lot, account currency
   double commPerLot;        // round trip
   double slipPerLot;
   double volMin, volMax, volStep;
};

struct TP_SizingResult
{
   int    reason;
   double budget, volume, totalRisk;
   TP_SizingResult() { reason = TP_R_BUDGET; budget = 0; volume = 0; totalRisk = 0; }
};

void TP_CalcSize(const TP_SizingInput &in, TP_SizingResult &r)
{
   r.volume = 0;
   r.totalRisk = 0;
   double b = in.equity * in.riskFraction;
   b = MathMin(b, in.equity - in.dailyFloor - in.otherOpenRisk - in.reservedCharges);
   b = MathMin(b, in.equity - in.overallFloor - in.otherOpenRisk - in.reservedCharges);
   double openLeft = in.equity * in.maxOpenRiskFrac - in.otherOpenRisk;
   b = MathMin(b, openLeft);
   r.budget = b;
   if(b <= 0)
   {
      r.reason = (openLeft <= 0) ? TP_R_MAX_OPEN_RISK : TP_R_BUDGET;
      return;
   }
   double perLot = in.lossPerLot + in.commPerLot + in.slipPerLot;
   if(perLot <= 0 || in.volStep <= 0) { r.reason = TP_R_COST_UNKNOWN; return; }
   double steps = MathFloor(b / perLot / in.volStep + 0.000000001);
   double v = steps * in.volStep;
   if(v > in.volMax) v = MathFloor(in.volMax / in.volStep + 0.000000001) * in.volStep;
   // Rounding may never lift the estimated loss above the budget.
   while(v > 0 && v * perLot > b + TP_EPS) v -= in.volStep;
   if(v < in.volMin - TP_EPS) { r.reason = TP_R_MIN_VOLUME; return; }
   r.volume = NormalizeDouble(v, 8);
   r.totalRisk = r.volume * perLot;
   r.reason = TP_R_OK;
}

// ---------- USD exposure ----------
// +1 long USD, -1 short USD, 0 no USD leg. Long XAUUSD counts as short USD, long USDJPY as long USD.
int TP_UsdDirection(string canon, bool isBuy)
{
   string base = StringSubstr(canon, 0, 3);
   string quote = StringSubstr(canon, 3, 3);
   if(quote == "USD") return isBuy ? -1 : 1;
   if(base == "USD") return isBuy ? 1 : -1;
   return 0;
}

// ---------- ledger ----------
double TP_DailyFloor(const TP_Config &c, const TP_Ledger &l) { return (1.0 - c.dailyLossFrac) * l.E0 + l.Fday; }
double TP_DailyProfitLevel(const TP_Config &c, const TP_Ledger &l) { return (1.0 + c.profitFrac) * l.E0 + l.Fday; }
double TP_DailyNet(const TP_Ledger &l, double equity) { return equity - l.E0 - l.Fday; }
double TP_OverallFloor(const TP_Config &c, const TP_Ledger &l) { return l.F + (1.0 - c.overallLossFrac) * l.H; }

void TP_LedgerActivate(TP_Ledger &l, double equity, i64 now)
{
   l.activated = true;
   l.activationTime = now;
   l.startEquity = equity;
   l.F = 0;
   l.H = equity;
}

// Deposits are positive, withdrawals negative. Neither is a trading gain or loss.
void TP_LedgerCashFlow(TP_Ledger &l, double amount)
{
   l.F += amount;
   l.Fday += amount;
}

// Returns true when the high-water mark moved and must be persisted.
bool TP_LedgerUpdatePeak(TP_Ledger &l, double equity)
{
   double a = equity - l.F;
   if(a > l.H) { l.H = a; return true; }
   return false;
}

void TP_LedgerNewDay(TP_Ledger &l, double equity, i64 dayKey)
{
   l.dayKey = dayKey;
   l.dayValid = true;
   l.E0 = equity;
   l.Fday = 0;
   l.consecLosses = 0;
   l.entriesToday = 0;
   l.lockDaily = false;
   l.reasonDaily = "";
}

// Positive resets the streak, zero leaves it unchanged, negative extends it.
void TP_LedgerPositionClosed(TP_Ledger &l, double net)
{
   if(net > 0) l.consecLosses = 0;
   else if(net < 0) l.consecLosses++;
}

// Latches daily and overall locks. Returns true if any lock was newly set.
bool TP_LedgerEvaluate(const TP_Config &c, TP_Ledger &l, double equity, double reservedExitCharges)
{
   bool changed = false;
   if(l.dayValid && !l.lockDaily)
   {
      if(equity <= TP_DailyFloor(c, l)) { l.lockDaily = true; l.reasonDaily = "DAILY_LOSS"; changed = true; }
      else if(l.consecLosses >= c.maxConsecLosses) { l.lockDaily = true; l.reasonDaily = "CONSECUTIVE_LOSSES"; changed = true; }
      else if(c.profitEnabled && equity - reservedExitCharges >= TP_DailyProfitLevel(c, l))
      { l.lockDaily = true; l.reasonDaily = "PROFIT_SHUTDOWN"; changed = true; }
   }
   if(!l.lockOverall && equity <= TP_OverallFloor(c, l))
   { l.lockOverall = true; l.reasonOverall = "OVERALL_DRAWDOWN"; changed = true; }
   return changed;
}

#endif
