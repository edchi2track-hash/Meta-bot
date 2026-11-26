// NewsProvider: high-impact event table. Unknown status always blocks entry.
// The host fills the table: live from the MT5 calendar, in research from an archived fixture.
#ifndef TP_NEWSPROVIDER_MQH
#define TP_NEWSPROVIDER_MQH
#include "Types.mqh"

struct TP_NewsEvent
{
   i64 utc;
   int ccy;
};

struct TP_News
{
   TP_NewsEvent e[TP_MAX_NEWS];
   int  n;
   i64  coverFromUtc, coverToUtc;  // the table is only trusted inside this range
   i64  loadedAtUtc;
   int  maxAgeSec;                 // 0 for an archived fixture, otherwise refresh age limit
   TP_News() { n = 0; coverFromUtc = 0; coverToUtc = 0; loadedAtUtc = 0; maxAgeSec = 0; }
};

int TP_CcyCode(string c)
{
   if(c == "EUR") return 0;
   if(c == "GBP") return 1;
   if(c == "USD") return 2;
   if(c == "JPY") return 3;
   if(c == "CHF") return 4;
   if(c == "AUD") return 5;
   if(c == "CAD") return 6;
   if(c == "NZD") return 7;
   return -1;  // e.g. XAU has no calendar of its own; XAUUSD follows USD
}

void TP_NewsClear(TP_News &t) { t.n = 0; t.coverFromUtc = 0; t.coverToUtc = 0; }

void TP_NewsAdd(TP_News &t, i64 utc, string ccy)
{
   int code = TP_CcyCode(ccy);
   if(code < 0 || t.n >= TP_MAX_NEWS) return;
   t.e[t.n].utc = utc;
   t.e[t.n].ccy = code;
   t.n++;
}

// Returns TP_R_OK, TP_R_NEWS_BLOCK or TP_R_NEWS_UNKNOWN. Both window boundaries block.
int TP_NewsCheck(const TP_News &t, string canonSymbol, i64 nowUtc, int windowSec)
{
   if(t.coverToUtc <= t.coverFromUtc) return TP_R_NEWS_UNKNOWN;
   if(nowUtc - windowSec < t.coverFromUtc || nowUtc + windowSec > t.coverToUtc) return TP_R_NEWS_UNKNOWN;
   if(t.maxAgeSec > 0 && nowUtc - t.loadedAtUtc > t.maxAgeSec) return TP_R_NEWS_UNKNOWN;
   int c1 = TP_CcyCode(StringSubstr(canonSymbol, 0, 3));
   int c2 = TP_CcyCode(StringSubstr(canonSymbol, 3, 3));
   for(int i = 0; i < t.n; i++)
   {
      if(t.e[i].ccy != c1 && t.e[i].ccy != c2) continue;
      i64 d = t.e[i].utc - nowUtc;
      if(d < 0) d = -d;
      if(d <= windowSec) return TP_R_NEWS_BLOCK;
   }
   return TP_R_OK;
}

#endif
