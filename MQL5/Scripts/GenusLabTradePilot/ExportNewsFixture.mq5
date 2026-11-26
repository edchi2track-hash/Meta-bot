// Archives high-impact calendar events to Common\Files\TradePilot\news_fixture.csv for research runs.
// Run once on a chart of the research broker before starting Strategy Tester stages.
// Uses clock_offsets.csv so event times are stored in UTC.
#property script_show_inputs
#property strict
#include "../../Experts/GenusLabTradePilot/Core/Types.mqh"
#include "../../Experts/GenusLabTradePilot/Core/MarketDataClock.mqh"

input datetime InpFrom = D'2014.01.01';
input datetime InpTo = D'2026.11.01';

TP_Clock g_clock;

bool LoadClock()
{
   int h = FileOpen("TradePilot\\clock_offsets.csv", FILE_READ | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(h == INVALID_HANDLE) return false;
   while(!FileIsEnding(h))
   {
      string parts[];
      if(StringSplit(FileReadString(h), ',', parts) < 2) continue;
      if(parts[0] == "valid_until") g_clock.validUntil = (i64)StringToInteger(parts[1]);
      else if(StringToInteger(parts[0]) > 0) TP_ClockAdd(g_clock, (i64)StringToInteger(parts[0]), (int)StringToInteger(parts[1]));
   }
   FileClose(h);
   return g_clock.n > 0;
}

void OnStart()
{
   if(!LoadClock()) { Print("clock_offsets.csv is required first."); return; }
   for(int w = 0; w < 60 && !TerminalInfoInteger(TERMINAL_CONNECTED); w++) Sleep(1000);
   Sleep(5000);
   string ccy[8] = { "EUR", "GBP", "USD", "JPY", "CHF", "AUD", "CAD", "NZD" };
   int h = FileOpen("TradePilot\\news_fixture.csv", FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(h == INVALID_HANDLE) { Print("Cannot create news_fixture.csv"); return; }
   FileWriteString(h, "coverage," + IntegerToString(TP_ToUtcBestEffort(g_clock, (i64)InpFrom)) + "," + IntegerToString(TP_ToUtcBestEffort(g_clock, (i64)InpTo)) + "\r\n");
   int total = 0;
   bool complete = true;
   for(int c = 0; c < 8; c++)
   {
      MqlCalendarValue vals[];
      ResetLastError();
      int n = -1;
      for(int attempt = 0; attempt < 10 && n <= 0; attempt++)
      {
         n = CalendarValueHistory(vals, InpFrom, InpTo, NULL, ccy[c]);
         if(n <= 0) Sleep(3000);
      }
      if(n < 0) { Print("Calendar query failed for ", ccy[c], " error ", GetLastError()); complete = false; continue; }
      for(int i = 0; i < n; i++)
      {
         MqlCalendarEvent ev;
         if(!CalendarEventById(vals[i].event_id, ev)) { complete = false; continue; }
         if(ev.importance != CALENDAR_IMPORTANCE_HIGH) continue;
         FileWriteString(h, IntegerToString(TP_ToUtcBestEffort(g_clock, (i64)vals[i].time)) + "," + ccy[c] + ",HIGH\r\n");
         total++;
      }
   }
   FileClose(h);
   if(!complete)
   {
      FileDelete("TradePilot\\news_fixture.csv", FILE_COMMON);
      Print("Export incomplete. Fixture removed, because a partial calendar would hide news blocks.");
      return;
   }
   Print("Exported ", total, " high-impact events from ", InpFrom, " to ", InpTo, ". Check the broker's calendar depth covers the research period.");
}
