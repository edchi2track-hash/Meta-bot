// Reports how far back D1 and M1 history goes for each symbol, plus typical spread, to
// Common\Files\TradePilot\history_depth.txt. Used to decide instrument eligibility before research.
// Read-only: it sends no orders.
#property script_show_inputs
#property strict

input string InpSymbols = "EURUSD,GBPUSD,USDJPY,USDCHF,AUDUSD,USDCAD,NZDUSD,XAUUSD";

void OnStart()
{
   for(int w = 0; w < 60 && !TerminalInfoInteger(TERMINAL_CONNECTED); w++) Sleep(1000);
   int out = FileOpen("TradePilot\\history_depth.txt", FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(out == INVALID_HANDLE) return;
   string s[];
   int n = StringSplit(InpSymbols, ',', s);
   for(int i = 0; i < n; i++)
   {
      if(!SymbolSelect(s[i], true)) { FileWriteString(out, s[i] + ": not available\r\n"); continue; }
      MqlRates d1[], m1[];
      int gd = -1, gm = -1;
      for(int a = 0; a < 20 && gd <= 0; a++) { gd = CopyRates(s[i], PERIOD_D1, D'2005.01.01', TimeCurrent(), d1); if(gd <= 0) Sleep(2000); }
      for(int a = 0; a < 20 && gm <= 0; a++) { gm = CopyRates(s[i], PERIOD_M1, D'2005.01.01', D'2005.01.01' + 86400 * 365 * 12, m1); if(gm <= 0) Sleep(3000); }
      long spreadSum = 0;
      int k = 0;
      for(int j = (gd > 250 ? gd - 250 : 0); j < gd; j++) { spreadSum += d1[j].spread; k++; }
      string line = s[i] + ": D1 bars=" + IntegerToString(gd) + (gd > 0 ? " from " + TimeToString(d1[0].time, TIME_DATE) : "")
                    + "  M1 from " + (gm > 0 ? TimeToString(m1[0].time, TIME_DATE) : "none")
                    + "  M1 server first=" + TimeToString((datetime)SeriesInfoInteger(s[i], PERIOD_M1, SERIES_SERVER_FIRSTDATE), TIME_DATE)
                    + "  avg D1 spread pts (last year)=" + (k > 0 ? DoubleToString((double)spreadSum / k, 1) : "?")
                    + "  swapL=" + DoubleToString(SymbolInfoDouble(s[i], SYMBOL_SWAP_LONG), 2) + " swapS=" + DoubleToString(SymbolInfoDouble(s[i], SYMBOL_SWAP_SHORT), 2);
      FileWriteString(out, line + "\r\n");
      Print(line);
   }
   FileClose(out);
   Print("history depth done");
}
