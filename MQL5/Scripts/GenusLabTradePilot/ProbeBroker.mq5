// Records what the research needs to know about a broker, to Common\Files\TradePilot\broker_probe.txt:
// account currency, contract data, current UTC offset, history depth, and whether each week's first
// candle fits the assumed New York close clock. Read-only: it sends no orders.
#property script_show_inputs
#property strict

input string InpSymbol = "EURUSD";
input int    InpFromYear = 2013;
input bool   InpSampleTicks = false;

int g_h = INVALID_HANDLE;
void Out(string s) { FileWriteString(g_h, s + "\r\n"); Print(s); }

void OnStart()
{
   for(int w = 0; w < 60 && !TerminalInfoInteger(TERMINAL_CONNECTED); w++) Sleep(1000);
   Sleep(3000);
   g_h = FileOpen("TradePilot\\broker_probe.txt", FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(g_h == INVALID_HANDLE) { Print("cannot open output"); return; }
   SymbolSelect(InpSymbol, true);
   Out("connected=" + (TerminalInfoInteger(TERMINAL_CONNECTED) ? "yes" : "no"));
   Out("server=" + AccountInfoString(ACCOUNT_SERVER) + " company=" + AccountInfoString(ACCOUNT_COMPANY));
   Out("currency=" + AccountInfoString(ACCOUNT_CURRENCY) + " demo=" + (AccountInfoInteger(ACCOUNT_TRADE_MODE) == ACCOUNT_TRADE_MODE_DEMO ? "yes" : "no")
       + " hedging=" + (AccountInfoInteger(ACCOUNT_MARGIN_MODE) == ACCOUNT_MARGIN_MODE_RETAIL_HEDGING ? "yes" : "no")
       + " leverage=" + IntegerToString(AccountInfoInteger(ACCOUNT_LEVERAGE)));
   Out("utc_offset_now_sec=" + IntegerToString((long)TimeTradeServer() - (long)TimeGMT()));
   Out(InpSymbol + " digits=" + IntegerToString(SymbolInfoInteger(InpSymbol, SYMBOL_DIGITS))
       + " tick=" + DoubleToString(SymbolInfoDouble(InpSymbol, SYMBOL_TRADE_TICK_SIZE), 8)
       + " contract=" + DoubleToString(SymbolInfoDouble(InpSymbol, SYMBOL_TRADE_CONTRACT_SIZE), 2)
       + " volMin=" + DoubleToString(SymbolInfoDouble(InpSymbol, SYMBOL_VOLUME_MIN), 2)
       + " volStep=" + DoubleToString(SymbolInfoDouble(InpSymbol, SYMBOL_VOLUME_STEP), 2)
       + " stopsLevel=" + IntegerToString(SymbolInfoInteger(InpSymbol, SYMBOL_TRADE_STOPS_LEVEL))
       + " freezeLevel=" + IntegerToString(SymbolInfoInteger(InpSymbol, SYMBOL_TRADE_FREEZE_LEVEL))
       + " spreadNowPts=" + IntegerToString(SymbolInfoInteger(InpSymbol, SYMBOL_SPREAD)));
   long om = SymbolInfoInteger(InpSymbol, SYMBOL_ORDER_MODE);
   Out("sl_with_entry=" + (((om & SYMBOL_ORDER_SL) != 0) ? "yes" : "no") + " tp_with_entry=" + (((om & SYMBOL_ORDER_TP) != 0) ? "yes" : "no")
       + " exemode=" + IntegerToString(SymbolInfoInteger(InpSymbol, SYMBOL_TRADE_EXEMODE)));
   Out("swap_long=" + DoubleToString(SymbolInfoDouble(InpSymbol, SYMBOL_SWAP_LONG), 2) + " swap_short=" + DoubleToString(SymbolInfoDouble(InpSymbol, SYMBOL_SWAP_SHORT), 2));

   // History requests may need several attempts while the server sends data.
   MqlRates r[];
   int got = 0;
   for(int a = 0; a < 20 && got <= 0; a++)
   {
      got = CopyRates(InpSymbol, PERIOD_H1, StringToTime(IntegerToString(InpFromYear) + ".01.01"), TimeCurrent(), r);
      if(got <= 0) Sleep(3000);
   }
   Out("h1_bars=" + IntegerToString(got) + (got > 0 ? " first=" + TimeToString(r[0].time) + " last=" + TimeToString(r[got - 1].time) : ""));
   Out("server_first_date=" + TimeToString((datetime)SeriesInfoInteger(InpSymbol, PERIOD_M1, SERIES_SERVER_FIRSTDATE)));

   // First candle of each week, by half-year. On a New York close clock it opens at 00:00 Monday (server)
   // in both summer and winter, because the market opens at 17:00 New York time on Sunday.
   int total[30], onMidnight[30];
   ArrayInitialize(total, 0);
   ArrayInitialize(onMidnight, 0);
   for(int i = 1; i < got; i++)
   {
      if(r[i].time - r[i - 1].time < 24 * 3600) continue;
      MqlDateTime d;
      TimeToStruct(r[i].time, d);
      int idx = (d.year - InpFromYear) * 2 + ((d.mon >= 4 && d.mon <= 9) ? 1 : 0);
      if(idx < 0 || idx >= 30) continue;
      total[idx]++;
      if(d.day_of_week == 1 && d.hour == 0) onMidnight[idx]++;
   }
   for(int k = 0; k < 30; k++)
      if(total[k] > 0)
         Out("week_open " + IntegerToString(InpFromYear + k / 2) + ((k % 2) == 1 ? " summer" : " winter") + ": " + IntegerToString(onMidnight[k]) + " of " + IntegerToString(total[k]) + " gaps end at Mon 00:00 server");

   // Real tick availability, one day per year.
   for(int y = 2019; InpSampleTicks && y <= 2026; y++)
   {
      datetime from = StringToTime(IntegerToString(y) + ".03.03 10:00");
      MqlTick ticks[];
      int n = -1;
      for(int a = 0; a < 5 && n <= 0; a++)
      {
         n = CopyTicksRange(InpSymbol, ticks, COPY_TICKS_ALL, (ulong)from * 1000, (ulong)(from + 6 * 3600) * 1000);
         if(n <= 0) Sleep(3000);
      }
      string sp = "";
      if(n > 0)
      {
         double sum = 0;
         for(int i = 0; i < n; i++) sum += ticks[i].ask - ticks[i].bid;
         sp = " avg_spread=" + DoubleToString(sum / n, 6);
      }
      Out("ticks " + IntegerToString(y) + " sample 6h: " + IntegerToString(n) + sp);
   }
   FileClose(g_h);
   Print("probe done");
}
