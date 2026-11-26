// StateStore: durable state serialised as checksummed key=value text. The host writes it atomically
// with a recovery copy. An incomplete or corrupt snapshot fails to load, which blocks entries.
#ifndef TP_STATESTORE_MQH
#define TP_STATESTORE_MQH
#include "Types.mqh"

struct TP_Persist
{
   string account, configHash, revision;
   TP_Ledger led;
   TP_ManagedPos pos[TP_MAX_POS];
   TP_Intent intents[TP_MAX_INTENTS];
   string keys[TP_MAX_KEYS];
   int    keyNext;
   i64    consumed[TP_MAX_SYMBOLS];
   i64    lastExit[TP_MAX_SYMBOLS];
   i64    consumedDay[TP_MAX_SYMBOLS];
   ulong  seen[TP_MAX_SEEN_DEALS];
   int    seenNext;
   i64    lastDealScan, lastCycle;

   TP_Persist() { Clear(); }
   void Clear()
   {
      account = ""; configHash = ""; revision = TP_SOURCE_REVISION;
      TP_Ledger fresh;
      led = fresh;
      for(int i = 0; i < TP_MAX_POS; i++) pos[i].Clear();
      for(int i = 0; i < TP_MAX_INTENTS; i++) intents[i].Clear();
      for(int i = 0; i < TP_MAX_KEYS; i++) keys[i] = "";
      keyNext = 0;
      for(int i = 0; i < TP_MAX_SYMBOLS; i++) { consumed[i] = 0; lastExit[i] = 0; consumedDay[i] = 0; }
      for(int i = 0; i < TP_MAX_SEEN_DEALS; i++) seen[i] = 0;
      seenNext = 0; lastDealScan = 0; lastCycle = 0;
   }
};

string TP_Hash(string s)
{
   uint h = 2166136261;
   int n = StringLen(s);
   for(int i = 0; i < n; i++)
   {
      h ^= (uint)StringGetCharacter(s, i);
      h *= 16777619;
   }
   return IntegerToString((i64)h);
}

void TP_KvS(string &o, string k, string v) { o += k + "=" + v + "\n"; }
void TP_KvI(string &o, string k, i64 v) { o += k + "=" + TP_I(v) + "\n"; }
void TP_KvD(string &o, string k, double v) { o += k + "=" + TP_D(v, 12) + "\n"; }
void TP_KvB(string &o, string k, bool v) { o += k + "=" + TP_B(v) + "\n"; }

bool TP_KvFind(string blob, string k, string &v)
{
   string needle = "\n" + k + "=";
   int a = StringFind(blob, needle);
   if(a < 0) return false;
   a += StringLen(needle);
   int b = StringFind(blob, "\n", a);
   if(b < 0) return false;
   v = StringSubstr(blob, a, b - a);
   return true;
}

// Reader that records a failure if any expected key is absent.
struct TP_KvReader
{
   bool ok;
   TP_KvReader() { ok = true; }
};
string TP_RdS(TP_KvReader &r, string blob, string k)
{
   string v = "";
   if(!TP_KvFind(blob, k, v)) r.ok = false;
   return v;
}
i64    TP_RdI(TP_KvReader &r, string blob, string k) { return StringToInteger(TP_RdS(r, blob, k)); }
double TP_RdD(TP_KvReader &r, string blob, string k) { return StringToDouble(TP_RdS(r, blob, k)); }
bool   TP_RdB(TP_KvReader &r, string blob, string k) { return TP_RdS(r, blob, k) == "1"; }

void TP_StateSerialize(const TP_Persist &st, string &out)
{
   string o = "\n";
   TP_KvS(o, "account", st.account);
   TP_KvS(o, "config", st.configHash);
   TP_KvS(o, "revision", st.revision);
   TP_KvB(o, "activated", st.led.activated);
   TP_KvI(o, "activationTime", st.led.activationTime);
   TP_KvD(o, "startEquity", st.led.startEquity);
   TP_KvI(o, "dayKey", st.led.dayKey);
   TP_KvB(o, "dayValid", st.led.dayValid);
   TP_KvD(o, "E0", st.led.E0);
   TP_KvD(o, "Fday", st.led.Fday);
   TP_KvD(o, "F", st.led.F);
   TP_KvD(o, "H", st.led.H);
   TP_KvI(o, "consec", st.led.consecLosses);
   TP_KvI(o, "entries", st.led.entriesToday);
   TP_KvB(o, "lockDaily", st.led.lockDaily);
   TP_KvB(o, "lockOverall", st.led.lockOverall);
   TP_KvB(o, "lockFault", st.led.lockFault);
   TP_KvB(o, "lockEmergency", st.led.lockEmergency);
   TP_KvB(o, "lockFaultFlatten", st.led.lockFaultFlatten);
   TP_KvS(o, "reasonDaily", st.led.reasonDaily);
   TP_KvS(o, "reasonOverall", st.led.reasonOverall);
   TP_KvS(o, "reasonFault", st.led.reasonFault);
   TP_KvS(o, "reasonEmergency", st.led.reasonEmergency);
   TP_KvI(o, "sessionLockDay", st.led.sessionLockUtcDay);
   TP_KvB(o, "flattenPending", st.led.flattenPending);
   TP_KvB(o, "pause", st.led.pauseEntries);
   TP_KvS(o, "lastReview", st.led.lastReviewNote);
   TP_KvI(o, "keyNext", st.keyNext);
   for(int i = 0; i < TP_MAX_KEYS; i++) TP_KvS(o, "key" + TP_I(i), st.keys[i]);
   for(int i = 0; i < TP_MAX_SYMBOLS; i++)
   {
      TP_KvI(o, "consumed" + TP_I(i), st.consumed[i]);
      TP_KvI(o, "lastExit" + TP_I(i), st.lastExit[i]);
      TP_KvI(o, "consumedDay" + TP_I(i), st.consumedDay[i]);
   }
   TP_KvI(o, "seenNext", st.seenNext);
   for(int i = 0; i < TP_MAX_SEEN_DEALS; i++) TP_KvI(o, "seen" + TP_I(i), (i64)st.seen[i]);
   TP_KvI(o, "lastDealScan", st.lastDealScan);
   TP_KvI(o, "lastCycle", st.lastCycle);
   for(int i = 0; i < TP_MAX_INTENTS; i++)
   {
      string p = "i" + TP_I(i) + "_";
      TP_KvB(o, p + "active", st.intents[i].active);
      if(!st.intents[i].active) continue;
      TP_KvB(o, p + "unknown", st.intents[i].unknownOutcome);
      TP_KvS(o, p + "key", st.intents[i].key);
      TP_KvI(o, p + "sym", st.intents[i].sym);
      TP_KvI(o, p + "strat", st.intents[i].strat);
      TP_KvB(o, p + "buy", st.intents[i].isBuy);
      TP_KvD(o, p + "lh", st.intents[i].levelLH);
      TP_KvD(o, p + "s0", st.intents[i].S0);
      TP_KvD(o, p + "vol", st.intents[i].volume);
      TP_KvD(o, p + "budget", st.intents[i].budget);
      TP_KvI(o, p + "sent", st.intents[i].sentTime);
   }
   for(int i = 0; i < TP_MAX_POS; i++)
   {
      string p = "p" + TP_I(i) + "_";
      TP_KvB(o, p + "active", st.pos[i].active);
      if(!st.pos[i].active) continue;
      TP_KvI(o, p + "ticket", (i64)st.pos[i].ticket);
      TP_KvI(o, p + "sym", st.pos[i].sym);
      TP_KvI(o, p + "strat", st.pos[i].strat);
      TP_KvI(o, p + "mode", st.pos[i].exitMode);
      TP_KvB(o, p + "buy", st.pos[i].isBuy);
      TP_KvD(o, p + "vol", st.pos[i].volume);
      TP_KvD(o, p + "maxVol", st.pos[i].maxVolume);
      TP_KvD(o, p + "planVol", st.pos[i].plannedVolume);
      TP_KvD(o, p + "P0", st.pos[i].P0);
      TP_KvD(o, p + "S0", st.pos[i].S0);
      TP_KvD(o, p + "D0", st.pos[i].D0);
      TP_KvD(o, p + "LH", st.pos[i].levelLH);
      TP_KvD(o, p + "target", st.pos[i].target);
      TP_KvD(o, p + "curSL", st.pos[i].curSL);
      TP_KvD(o, p + "curTP", st.pos[i].curTP);
      TP_KvB(o, p + "latch", st.pos[i].protLatch);
      TP_KvI(o, p + "partial", st.pos[i].partialState);
      TP_KvD(o, p + "partialVol", st.pos[i].partialVol);
      TP_KvD(o, p + "intent", st.pos[i].stopIntent);
      TP_KvB(o, p + "modPending", st.pos[i].modPending);
      TP_KvD(o, p + "modSL", st.pos[i].modSL);
      TP_KvI(o, p + "modTime", st.pos[i].modTime);
      TP_KvI(o, p + "modFails", st.pos[i].modFails);
      TP_KvB(o, p + "closeReq", st.pos[i].closeReq);
      TP_KvI(o, p + "closeTime", st.pos[i].closeTime);
      TP_KvI(o, p + "exitReason", st.pos[i].exitReason);
      TP_KvD(o, p + "estRisk", st.pos[i].estRisk);
      TP_KvD(o, p + "budget", st.pos[i].plannedBudget);
      TP_KvD(o, p + "net", st.pos[i].netPnl);
      TP_KvD(o, p + "dealIn", st.pos[i].dealIn);
      TP_KvD(o, p + "dealOut", st.pos[i].dealOut);
      TP_KvI(o, p + "open", st.pos[i].openTime);
      TP_KvI(o, p + "lastExit", st.pos[i].lastExitTime);
      TP_KvI(o, p + "lastBar", st.pos[i].lastBar);
      TP_KvI(o, p + "lastDayBar", st.pos[i].lastDayBar);
      TP_KvI(o, p + "missing", st.pos[i].missingSince);
      TP_KvB(o, p + "verified", st.pos[i].verified);
      TP_KvS(o, p + "key", st.pos[i].key);
   }
   out = o + "crc=" + TP_Hash(o) + "\n";
}

bool TP_StateDeserialize(string blob, TP_Persist &st)
{
   int c = StringFind(blob, "crc=");
   // Find the final crc marker; values never contain the literal key at a line start.
   int last = -1;
   while(c >= 0) { last = c; c = StringFind(blob, "crc=", c + 1); }
   if(last < 0) return false;
   string body = StringSubstr(blob, 0, last);
   string stored = StringSubstr(blob, last + 4);
   int nl = StringFind(stored, "\n");
   if(nl < 0) return false;
   stored = StringSubstr(stored, 0, nl);
   if(TP_Hash(body) != stored) return false;

   TP_KvReader r;
   st.Clear();
   st.account = TP_RdS(r, body, "account");
   st.configHash = TP_RdS(r, body, "config");
   st.revision = TP_RdS(r, body, "revision");
   st.led.activated = TP_RdB(r, body, "activated");
   st.led.activationTime = TP_RdI(r, body, "activationTime");
   st.led.startEquity = TP_RdD(r, body, "startEquity");
   st.led.dayKey = TP_RdI(r, body, "dayKey");
   st.led.dayValid = TP_RdB(r, body, "dayValid");
   st.led.E0 = TP_RdD(r, body, "E0");
   st.led.Fday = TP_RdD(r, body, "Fday");
   st.led.F = TP_RdD(r, body, "F");
   st.led.H = TP_RdD(r, body, "H");
   st.led.consecLosses = (int)TP_RdI(r, body, "consec");
   st.led.entriesToday = (int)TP_RdI(r, body, "entries");
   st.led.lockDaily = TP_RdB(r, body, "lockDaily");
   st.led.lockOverall = TP_RdB(r, body, "lockOverall");
   st.led.lockFault = TP_RdB(r, body, "lockFault");
   st.led.lockEmergency = TP_RdB(r, body, "lockEmergency");
   st.led.lockFaultFlatten = TP_RdB(r, body, "lockFaultFlatten");
   st.led.reasonDaily = TP_RdS(r, body, "reasonDaily");
   st.led.reasonOverall = TP_RdS(r, body, "reasonOverall");
   st.led.reasonFault = TP_RdS(r, body, "reasonFault");
   st.led.reasonEmergency = TP_RdS(r, body, "reasonEmergency");
   st.led.sessionLockUtcDay = TP_RdI(r, body, "sessionLockDay");
   st.led.flattenPending = TP_RdB(r, body, "flattenPending");
   st.led.pauseEntries = TP_RdB(r, body, "pause");
   st.led.lastReviewNote = TP_RdS(r, body, "lastReview");
   st.keyNext = (int)TP_RdI(r, body, "keyNext");
   for(int i = 0; i < TP_MAX_KEYS; i++) st.keys[i] = TP_RdS(r, body, "key" + TP_I(i));
   for(int i = 0; i < TP_MAX_SYMBOLS; i++)
   {
      st.consumed[i] = TP_RdI(r, body, "consumed" + TP_I(i));
      st.lastExit[i] = TP_RdI(r, body, "lastExit" + TP_I(i));
      st.consumedDay[i] = TP_RdI(r, body, "consumedDay" + TP_I(i));
   }
   st.seenNext = (int)TP_RdI(r, body, "seenNext");
   for(int i = 0; i < TP_MAX_SEEN_DEALS; i++) st.seen[i] = (ulong)TP_RdI(r, body, "seen" + TP_I(i));
   st.lastDealScan = TP_RdI(r, body, "lastDealScan");
   st.lastCycle = TP_RdI(r, body, "lastCycle");
   for(int i = 0; i < TP_MAX_INTENTS; i++)
   {
      string p = "i" + TP_I(i) + "_";
      st.intents[i].active = TP_RdB(r, body, p + "active");
      if(!st.intents[i].active) continue;
      st.intents[i].unknownOutcome = TP_RdB(r, body, p + "unknown");
      st.intents[i].key = TP_RdS(r, body, p + "key");
      st.intents[i].sym = (int)TP_RdI(r, body, p + "sym");
      st.intents[i].strat = (int)TP_RdI(r, body, p + "strat");
      st.intents[i].isBuy = TP_RdB(r, body, p + "buy");
      st.intents[i].levelLH = TP_RdD(r, body, p + "lh");
      st.intents[i].S0 = TP_RdD(r, body, p + "s0");
      st.intents[i].volume = TP_RdD(r, body, p + "vol");
      st.intents[i].budget = TP_RdD(r, body, p + "budget");
      st.intents[i].sentTime = TP_RdI(r, body, p + "sent");
   }
   for(int i = 0; i < TP_MAX_POS; i++)
   {
      string p = "p" + TP_I(i) + "_";
      st.pos[i].active = TP_RdB(r, body, p + "active");
      if(!st.pos[i].active) continue;
      st.pos[i].ticket = (ulong)TP_RdI(r, body, p + "ticket");
      st.pos[i].sym = (int)TP_RdI(r, body, p + "sym");
      st.pos[i].strat = (int)TP_RdI(r, body, p + "strat");
      st.pos[i].exitMode = (int)TP_RdI(r, body, p + "mode");
      st.pos[i].isBuy = TP_RdB(r, body, p + "buy");
      st.pos[i].volume = TP_RdD(r, body, p + "vol");
      st.pos[i].maxVolume = TP_RdD(r, body, p + "maxVol");
      st.pos[i].plannedVolume = TP_RdD(r, body, p + "planVol");
      st.pos[i].P0 = TP_RdD(r, body, p + "P0");
      st.pos[i].S0 = TP_RdD(r, body, p + "S0");
      st.pos[i].D0 = TP_RdD(r, body, p + "D0");
      st.pos[i].levelLH = TP_RdD(r, body, p + "LH");
      st.pos[i].target = TP_RdD(r, body, p + "target");
      st.pos[i].curSL = TP_RdD(r, body, p + "curSL");
      st.pos[i].curTP = TP_RdD(r, body, p + "curTP");
      st.pos[i].protLatch = TP_RdB(r, body, p + "latch");
      st.pos[i].partialState = (int)TP_RdI(r, body, p + "partial");
      st.pos[i].partialVol = TP_RdD(r, body, p + "partialVol");
      st.pos[i].stopIntent = TP_RdD(r, body, p + "intent");
      st.pos[i].modPending = TP_RdB(r, body, p + "modPending");
      st.pos[i].modSL = TP_RdD(r, body, p + "modSL");
      st.pos[i].modTime = TP_RdI(r, body, p + "modTime");
      st.pos[i].modFails = (int)TP_RdI(r, body, p + "modFails");
      st.pos[i].closeReq = TP_RdB(r, body, p + "closeReq");
      st.pos[i].closeTime = TP_RdI(r, body, p + "closeTime");
      st.pos[i].exitReason = (int)TP_RdI(r, body, p + "exitReason");
      st.pos[i].estRisk = TP_RdD(r, body, p + "estRisk");
      st.pos[i].plannedBudget = TP_RdD(r, body, p + "budget");
      st.pos[i].netPnl = TP_RdD(r, body, p + "net");
      st.pos[i].dealIn = TP_RdD(r, body, p + "dealIn");
      st.pos[i].dealOut = TP_RdD(r, body, p + "dealOut");
      st.pos[i].openTime = TP_RdI(r, body, p + "open");
      st.pos[i].lastExitTime = TP_RdI(r, body, p + "lastExit");
      st.pos[i].lastBar = TP_RdI(r, body, p + "lastBar");
      st.pos[i].lastDayBar = TP_RdI(r, body, p + "lastDayBar");
      st.pos[i].missingSince = TP_RdI(r, body, p + "missing");
      st.pos[i].verified = TP_RdB(r, body, p + "verified");
      st.pos[i].key = TP_RdS(r, body, p + "key");
   }
   return r.ok;
}

#endif
