// For each trade in the listed ledgers (Common\Files\TradePilot\<tag>_trades.csv), replays real ticks and writes
// Common\Files\TradePilot\excursions.csv: favourable and adverse excursion in R before the exit, time to each,
// and where price went in the hours after the exit. Read-only: it sends no orders.
#property script_show_inputs
#property strict

input string InpTags = "stageA_pullback,valid_pullback";
input int    InpAfterHours = 8;

double ParseD(string s) { return StringToDouble(s); }

void OnStart()
{
   for(int w = 0; w < 60 && !TerminalInfoInteger(TERMINAL_CONNECTED); w++) Sleep(1000);
   int out = FileOpen("TradePilot\\excursions.csv", FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(out == INVALID_HANDLE) { Print("cannot open output"); return; }
   FileWriteString(out, "tag,key,symbol,direction,open_time,close_time,P0,D0,net_r,exit_reason,mfe_r,mae_r,sec_to_mfe,sec_to_mae,"
                        "hit_1r,hit_1p5r,after_best_r,after_worst_r,after_hit_target,ticks\r\n");
   string tags[];
   int nt = StringSplit(InpTags, ',', tags);
   int done = 0;
   for(int k = 0; k < nt; k++)
   {
      int h = FileOpen("TradePilot\\" + tags[k] + "_trades.csv", FILE_READ | FILE_TXT | FILE_ANSI | FILE_COMMON | FILE_SHARE_READ);
      if(h == INVALID_HANDLE) { Print("missing ", tags[k]); continue; }
      FileReadString(h);  // header
      while(!FileIsEnding(h) && !IsStopped())
      {
         string f[];
         if(StringSplit(FileReadString(h), ',', f) < 23) continue;
         string symbol = f[1];
         bool buy = (f[4] == "BUY");
         datetime t0 = (datetime)StringToInteger(f[7]);
         datetime t1 = (datetime)StringToInteger(f[0]);
         double P0 = ParseD(f[9]), D0 = ParseD(f[11]), target = ParseD(f[13]);
         if(D0 <= 0) continue;
         MqlTick tk[];
         int n = -1;
         for(int a = 0; a < 10 && n <= 0; a++)
         {
            n = CopyTicksRange(symbol, tk, COPY_TICKS_ALL, (ulong)t0 * 1000, (ulong)(t1 + InpAfterHours * 3600) * 1000);
            if(n <= 0) Sleep(2000);
         }
         if(n <= 0) { Print("no ticks for ", f[5]); continue; }
         double mfe = 0, mae = 0, aBest = -1e9, aWorst = 1e9;
         long sMfe = 0, sMae = 0;
         bool hit1 = false, hit15 = false, afterTarget = false;
         for(int i = 0; i < n; i++)
         {
            // Executable closing side: Bid for buys, Ask for sells.
            double px = buy ? tk[i].bid : tk[i].ask;
            if(px <= 0) continue;
            double r = (buy ? px - P0 : P0 - px) / D0;
            if((datetime)(tk[i].time) <= t1)
            {
               if(r > mfe) { mfe = r; sMfe = (long)tk[i].time - (long)t0; }
               if(-r > mae) { mae = -r; sMae = (long)tk[i].time - (long)t0; }
               if(r >= 1.0) hit1 = true;
               if(r >= 1.5) hit15 = true;
            }
            else
            {
               if(r > aBest) aBest = r;
               if(r < aWorst) aWorst = r;
               if(buy ? px >= target : px <= target) afterTarget = true;
            }
         }
         FileWriteString(out, tags[k] + "," + f[5] + "," + symbol + "," + f[4] + "," + f[7] + "," + f[0] + "," + f[9] + "," + f[11] + "," + f[17] + "," + f[18] + ","
                         + DoubleToString(mfe, 3) + "," + DoubleToString(mae, 3) + "," + IntegerToString(sMfe) + "," + IntegerToString(sMae) + ","
                         + (hit1 ? "1" : "0") + "," + (hit15 ? "1" : "0") + "," + DoubleToString(aBest, 3) + "," + DoubleToString(aWorst, 3) + ","
                         + (afterTarget ? "1" : "0") + "," + IntegerToString(n) + "\r\n");
         done++;
      }
      FileClose(h);
   }
   FileClose(out);
   Print("excursions done: ", done, " trades");
}
