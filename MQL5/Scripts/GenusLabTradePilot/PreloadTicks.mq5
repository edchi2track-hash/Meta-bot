// Downloads real tick history month by month before Strategy Tester runs, so a slow or dropped
// connection cannot cancel a test half-way. Read-only: it sends no orders.
#property script_show_inputs
#property strict

input string   InpSymbols = "GBPUSD,USDJPY,XAUUSD,EURUSD";
input datetime InpFrom = D'2024.11.01';
input datetime InpTo = D'2025.11.01';

void OnStart()
{
   for(int w = 0; w < 60 && !TerminalInfoInteger(TERMINAL_CONNECTED); w++) Sleep(1000);
   string syms[];
   int ns = StringSplit(InpSymbols, ',', syms);
   for(int s = 0; s < ns; s++)
   {
      SymbolSelect(syms[s], true);
      MqlDateTime d;
      TimeToStruct(InpFrom, d);
      d.day = 1; d.hour = 0; d.min = 0; d.sec = 0;
      datetime m = StructToTime(d);
      while(m < InpTo && !IsStopped())
      {
         MqlDateTime n = d;
         n.mon++;
         if(n.mon > 12) { n.mon = 1; n.year++; }
         datetime next = StructToTime(n);
         int got = -1;
         for(int a = 0; a < 40 && got <= 0 && !IsStopped(); a++)
         {
            MqlTick t[];
            got = CopyTicksRange(syms[s], t, COPY_TICKS_ALL, (ulong)m * 1000, (ulong)next * 1000 - 1);
            if(got <= 0) Sleep(3000);
         }
         Print(syms[s], " ", TimeToString(m, TIME_DATE), " ticks=", got);
         d = n;
         m = next;
      }
   }
   Print("preload done");
}
