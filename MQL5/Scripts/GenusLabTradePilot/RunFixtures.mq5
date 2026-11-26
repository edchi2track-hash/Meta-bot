// Runs the same acceptance fixtures inside MT5 against the simulated broker. It sends no orders.
// Results are printed to the Experts log. Needs a large stack because of the fixture buffers.
#property strict
#property stacksize 8388608
#include "../../Experts/GenusLabTradePilot/Core/Types.mqh"
#include "../../Experts/GenusLabTradePilot/Core/MarketDataClock.mqh"
#include "../../Experts/GenusLabTradePilot/Core/NewsProvider.mqh"
#include "../../Experts/GenusLabTradePilot/Core/SignalEngine.mqh"
#include "../../Experts/GenusLabTradePilot/Core/StateStore.mqh"
#include "../../Experts/GenusLabTradePilot/Tests/FakeHost.mqh"
#include "../../Experts/GenusLabTradePilot/Core/ExecutionEngine.mqh"
#include "../../Experts/GenusLabTradePilot/Tests/Fixtures.mqh"

void OnStart()
{
   int failures = TP_RunAllFixtures();
   Print(failures == 0 ? "ALL FIXTURES PASSED" : "FIXTURE FAILURES: " + IntegerToString(failures));
}
