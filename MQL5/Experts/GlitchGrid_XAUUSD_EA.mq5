//+------------------------------------------------------------------+
//|                                     GlitchGrid_XAUUSD_EA.mq5     |
//|  EA for XAUUSD M5 built around the "Glitch Index" custom         |
//|  indicator (mladen), with TMA Bands + StdDev filters, and a      |
//|  capped grid/averaging recovery system that can hold BUY and     |
//|  SELL baskets at the same time (requires a hedging account).     |
//+------------------------------------------------------------------+
#property copyright "2026"
#property version   "1.00"
#property strict

#include <Trade\Trade.mqh>

//================================= INPUTS ==================================

enum ENUM_GLITCH_MODE
  {
   GLITCH_ZERO_CROSS,   // buffer crosses zero
   GLITCH_LEVEL_CROSS,  // buffer crosses Up/Down level
   GLITCH_COLOR_BUFFER  // separate color/state buffer (0=down,1=up)
  };

enum ENUM_TP_MODE
  {
   TP_MONEY,      // close basket at floating profit target (account currency)
   TP_PRICE_PIPS  // close basket when price moved N pips from weighted avg
  };

input group "=== Indicators ==="
input string           InpGlitchIndicatorName = "GlitchIndex";   // Glitch Index file name in MQL5\Indicators
input int              InpGlitchBufferIndex   = 0;               // Glitch: main buffer index
input ENUM_GLITCH_MODE InpGlitchMode          = GLITCH_ZERO_CROSS;// Glitch: signal mode
input double           InpGlitchUpLevel       = 0.0;             // Glitch: up level (LEVEL_CROSS mode)
input double           InpGlitchDownLevel     = 0.0;             // Glitch: down level (LEVEL_CROSS mode)
input int              InpGlitchColorBuffer   = 1;               // Glitch: color/state buffer index (COLOR_BUFFER mode)

input string           InpTMAIndicatorName    = "TMA_Bands";     // TMA Bands file name in MQL5\Indicators
input int              InpTMAPeriod           = 20;              // TMA: period
input double           InpTMADeviations       = 2.0;             // TMA: band deviations
input bool             InpUseTMAFilter        = true;            // Require price beyond TMA band to confirm entry

input int              InpStdDevPeriod        = 20;              // StdDev period (volatility filter)
input bool             InpUseStdDevFilter     = true;            // Enable volatility filter
input double           InpMinStdDevPoints     = 0.0;             // Skip trading below this StdDev (points), 0=off
input double           InpMaxStdDevPoints     = 0.0;             // Pause NEW grid levels above this StdDev (points), 0=off - protects against runaway trend

input group "=== Trading ==="
input ulong            InpMagic               = 20260703;        // Magic number
input double           InpInitialLot          = 0.01;            // Initial lot size
input int              InpMaxSpreadPoints     = 350;             // Max allowed spread (points), 0=off

input group "=== Recovery / Grid ('แก้ไม้') ==="
input bool             InpUseRecovery         = true;            // Enable grid recovery when trade goes against you
input int              InpGridStepPips        = 300;             // Distance (pips) from last entry to add next grid level
input double           InpLotMultiplier       = 1.5;             // Lot multiplier per grid level (1.0 = flat averaging)
input int              InpMaxGridLevels       = 5;                // HARD CAP: max positions per basket (per direction)
input double           InpMaxBasketLots       = 2.0;              // HARD CAP: max total lot per basket (per direction)

input group "=== Basket Exit ==="
input ENUM_TP_MODE     InpTPMode              = TP_MONEY;         // Basket take-profit mode
input double           InpBasketTPMoney       = 5.0;              // TP target in account currency (TP_MONEY)
input int              InpBasketTPPips        = 150;              // TP target in pips from weighted avg (TP_PRICE_PIPS)

input group "=== Runaway-Trend Protection ('เมื่อโดนลากยาว') ==="
input bool             InpUseHardSLAtMaxLevel = true;             // Force-close basket if max grid level is reached AND price keeps going
input int              InpHardSLExtraPips     = 400;              // Extra pips beyond last entry before force-close at max level
input double           InpEquityStopPercent   = 20.0;             // Close ALL positions if equity drawdown vs balance exceeds this %, 0=off
input bool             InpHaltAfterEquityStop = true;             // Stop opening new trades for the rest of the session after equity stop fires

CTrade trade;
int    hGlitch = INVALID_HANDLE;
int    hTMA    = INVALID_HANDLE;
int    hStdDev = INVALID_HANDLE;
datetime lastBarTime = 0;
bool     tradingHalted = false;

//+------------------------------------------------------------------+
int OnInit()
  {
   trade.SetExpertMagicNumber(InpMagic);
   trade.SetDeviationInPoints(50);

   hGlitch = iCustom(_Symbol, _Period, InpGlitchIndicatorName);
   hTMA    = iCustom(_Symbol, _Period, InpTMAIndicatorName, InpTMAPeriod, InpTMADeviations);
   hStdDev = iStdDev(_Symbol, _Period, InpStdDevPeriod, 0, MODE_SMA, PRICE_CLOSE);

   if(hGlitch == INVALID_HANDLE)
     {
      PrintFormat("Failed to load indicator '%s' from MQL5\\Indicators. Make sure GlitchIndex.ex5 is installed.", InpGlitchIndicatorName);
      return(INIT_FAILED);
     }
   if(hTMA == INVALID_HANDLE)
     {
      PrintFormat("Failed to load indicator '%s'. Make sure TMA_Bands.ex5/mq5 is compiled and installed.", InpTMAIndicatorName);
      return(INIT_FAILED);
     }
   if(hStdDev == INVALID_HANDLE)
     {
      Print("Failed to create StdDev handle.");
      return(INIT_FAILED);
     }

   if(InpUseRecovery)
     {
      long marginMode = AccountInfoInteger(ACCOUNT_MARGIN_MODE);
      if(marginMode != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING)
         Print("WARNING: account is not in Hedging mode. Simultaneous BUY+SELL baskets require a Hedging account; on Netting accounts opposite orders will net against each other instead of holding both sides.");
     }

   return(INIT_SUCCEEDED);
  }
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
   if(hGlitch != INVALID_HANDLE) IndicatorRelease(hGlitch);
   if(hTMA    != INVALID_HANDLE) IndicatorRelease(hTMA);
   if(hStdDev != INVALID_HANDLE) IndicatorRelease(hStdDev);
  }
//+------------------------------------------------------------------+
double PipSize()
  {
   int digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   return (digits == 3 || digits == 5) ? point * 10.0 : point;
  }
//+------------------------------------------------------------------+
bool CheckEquityStop()
  {
   if(InpEquityStopPercent <= 0.0) return(false);
   double balance = AccountInfoDouble(ACCOUNT_BALANCE);
   double equity  = AccountInfoDouble(ACCOUNT_EQUITY);
   if(balance <= 0.0) return(false);
   double ddPercent = (balance - equity) / balance * 100.0;
   if(ddPercent >= InpEquityStopPercent)
     {
      PrintFormat("EQUITY STOP triggered: drawdown %.2f%% >= limit %.2f%%. Closing all positions.", ddPercent, InpEquityStopPercent);
      CloseAllPositions();
      if(InpHaltAfterEquityStop)
         tradingHalted = true;
      return(true);
     }
   return(false);
  }
//+------------------------------------------------------------------+
void CloseAllPositions()
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(!PositionSelectByTicket(ticket)) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      trade.PositionClose(ticket);
     }
  }
//+------------------------------------------------------------------+
void CloseBasket(ENUM_POSITION_TYPE type)
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(!PositionSelectByTicket(ticket)) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) != type) continue;
      trade.PositionClose(ticket);
     }
  }
//+------------------------------------------------------------------+
void GetBasketStats(ENUM_POSITION_TYPE type, int &count, double &totalLots,
                     double &weightedAvgPrice, double &lastLot,
                     double &lastOpenPrice, double &floatingProfit)
  {
   count = 0; totalLots = 0.0; weightedAvgPrice = 0.0;
   lastLot = 0.0; lastOpenPrice = 0.0; floatingProfit = 0.0;
   double sumPriceVol = 0.0;
   datetime latestTime = 0;

   for(int i = 0; i < PositionsTotal(); i++)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(!PositionSelectByTicket(ticket)) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) != type) continue;

      double vol   = PositionGetDouble(POSITION_VOLUME);
      double price = PositionGetDouble(POSITION_PRICE_OPEN);
      datetime t   = (datetime)PositionGetInteger(POSITION_TIME);

      count++;
      totalLots += vol;
      sumPriceVol += price * vol;
      floatingProfit += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);

      if(t >= latestTime)
        {
         latestTime = t;
         lastLot = vol;
         lastOpenPrice = price;
        }
     }
   if(totalLots > 0.0)
      weightedAvgPrice = sumPriceVol / totalLots;
  }
//+------------------------------------------------------------------+
double NormalizeLot(double lot)
  {
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double minLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   lot = MathRound(lot / step) * step;
   if(lot < minLot) lot = minLot;
   if(lot > maxLot) lot = maxLot;
   return(lot);
  }
//+------------------------------------------------------------------+
void OpenOrder(ENUM_POSITION_TYPE type, double lot, string cmt)
  {
   lot = NormalizeLot(lot);
   if(type == POSITION_TYPE_BUY)
      trade.Buy(lot, _Symbol, 0, 0, 0, cmt);
   else
      trade.Sell(lot, _Symbol, 0, 0, 0, cmt);
  }
//+------------------------------------------------------------------+
bool SpreadOK()
  {
   if(InpMaxSpreadPoints <= 0) return(true);
   long spread = SymbolInfoInteger(_Symbol, SYMBOL_SPREAD);
   return(spread <= InpMaxSpreadPoints);
  }
//+------------------------------------------------------------------+
//| Read Glitch Index signal from the last CLOSED bar (shift = 1)    |
//+------------------------------------------------------------------+
bool GetGlitchSignal(bool &bullish, bool &bearish)
  {
   bullish = false; bearish = false;
   double main0[], main1[], main2[];
   ArraySetAsSeries(main0, true);

   switch(InpGlitchMode)
     {
      case GLITCH_ZERO_CROSS:
        {
         if(CopyBuffer(hGlitch, InpGlitchBufferIndex, 1, 2, main0) < 2) return(false);
         bullish = (main0[1] <= 0.0 && main0[0] > 0.0);
         bearish = (main0[1] >= 0.0 && main0[0] < 0.0);
         return(true);
        }
      case GLITCH_LEVEL_CROSS:
        {
         if(CopyBuffer(hGlitch, InpGlitchBufferIndex, 1, 2, main0) < 2) return(false);
         bullish = (main0[1] <= InpGlitchUpLevel && main0[0] > InpGlitchUpLevel);
         bearish = (main0[1] >= InpGlitchDownLevel && main0[0] < InpGlitchDownLevel);
         return(true);
        }
      case GLITCH_COLOR_BUFFER:
        {
         double col0[];
         ArraySetAsSeries(col0, true);
         if(CopyBuffer(hGlitch, InpGlitchColorBuffer, 1, 2, col0) < 2) return(false);
         bullish = (col0[1] != 1.0 && col0[0] == 1.0);
         bearish = (col0[1] != 0.0 && col0[0] == 0.0);
         return(true);
        }
     }
   return(false);
  }
//+------------------------------------------------------------------+
void OnTick()
  {
   if(CheckEquityStop()) return;
   if(tradingHalted) return;

   // update basket-level exits every tick (TP / hard SL at max level)
   ManageBasketExit(POSITION_TYPE_BUY);
   ManageBasketExit(POSITION_TYPE_SELL);

   // signals + new grid entries only evaluated once per new bar
   datetime curBarTime = iTime(_Symbol, _Period, 0);
   if(curBarTime == lastBarTime) return;
   lastBarTime = curBarTime;

   if(!SpreadOK()) return;

   double stdDevBuf[];
   ArraySetAsSeries(stdDevBuf, true);
   double stdDevPoints = 0.0;
   if(InpUseStdDevFilter || InpMaxStdDevPoints > 0.0)
     {
      if(CopyBuffer(hStdDev, 0, 1, 1, stdDevBuf) < 1) return;
      stdDevPoints = stdDevBuf[0] / SymbolInfoDouble(_Symbol, SYMBOL_POINT);
     }
   if(InpUseStdDevFilter && InpMinStdDevPoints > 0.0 && stdDevPoints < InpMinStdDevPoints)
      return; // volatility too low, skip

   bool glitchBull, glitchBear;
   if(!GetGlitchSignal(glitchBull, glitchBear)) return;

   double tmaMid[], tmaUp[], tmaDn[];
   ArraySetAsSeries(tmaMid, true); ArraySetAsSeries(tmaUp, true); ArraySetAsSeries(tmaDn, true);
   bool haveTMA = (CopyBuffer(hTMA, 0, 1, 1, tmaMid) > 0 &&
                   CopyBuffer(hTMA, 1, 1, 1, tmaUp)  > 0 &&
                   CopyBuffer(hTMA, 2, 1, 1, tmaDn)  > 0);

   double closePrice1 = iClose(_Symbol, _Period, 1);

   bool buySignal  = glitchBull;
   bool sellSignal = glitchBear;

   if(InpUseTMAFilter && haveTMA)
     {
      buySignal  = buySignal  && (closePrice1 <= tmaDn[0]);  // price stretched below lower band
      sellSignal = sellSignal && (closePrice1 >= tmaUp[0]);  // price stretched above upper band
     }

   bool pauseNewGrid = (InpMaxStdDevPoints > 0.0 && stdDevPoints > InpMaxStdDevPoints);

   if(buySignal)  TryEnterOrAddGrid(POSITION_TYPE_BUY,  pauseNewGrid);
   if(sellSignal) TryEnterOrAddGrid(POSITION_TYPE_SELL, pauseNewGrid);
  }
//+------------------------------------------------------------------+
void TryEnterOrAddGrid(ENUM_POSITION_TYPE type, bool pauseNewGrid)
  {
   int count; double totalLots, avgPrice, lastLot, lastPrice, floatPL;
   GetBasketStats(type, count, totalLots, avgPrice, lastLot, lastPrice, floatPL);

   if(count == 0)
     {
      OpenOrder(type, InpInitialLot, "GlitchGrid init");
      return;
     }

   if(!InpUseRecovery) return;      // no averaging, one shot per direction
   if(pauseNewGrid) return;         // runaway-trend guard: do not average into extreme volatility
   if(count >= InpMaxGridLevels) return;

   double nextLot = NormalizeLot(lastLot * InpLotMultiplier);
   if(totalLots + nextLot > InpMaxBasketLots) return;

   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double stepPrice = InpGridStepPips * PipSize();

   bool dueForNextLevel = false;
   if(type == POSITION_TYPE_BUY)
      dueForNextLevel = (lastPrice - bid) >= stepPrice;
   else
      dueForNextLevel = (ask - lastPrice) >= stepPrice;

   if(dueForNextLevel)
      OpenOrder(type, nextLot, StringFormat("GlitchGrid level %d", count + 1));
  }
//+------------------------------------------------------------------+
void ManageBasketExit(ENUM_POSITION_TYPE type)
  {
   int count; double totalLots, avgPrice, lastLot, lastPrice, floatPL;
   GetBasketStats(type, count, totalLots, avgPrice, lastLot, lastPrice, floatPL);
   if(count == 0) return;

   // --- Take profit ---
   if(InpTPMode == TP_MONEY)
     {
      if(floatPL >= InpBasketTPMoney)
        {
         CloseBasket(type);
         return;
        }
     }
   else // TP_PRICE_PIPS
     {
      double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
      double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
      double targetPrice = InpBasketTPPips * PipSize();
      bool hit = (type == POSITION_TYPE_BUY) ? (bid - avgPrice >= targetPrice)
                                              : (avgPrice - ask >= targetPrice);
      if(hit)
        {
         CloseBasket(type);
         return;
        }
     }

   // --- Runaway-trend protection: force-close once max grid level reached and price keeps running ---
   if(InpUseHardSLAtMaxLevel && count >= InpMaxGridLevels)
     {
      double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
      double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
      double extraPrice = InpHardSLExtraPips * PipSize();
      bool hardHit = (type == POSITION_TYPE_BUY) ? (lastPrice - bid >= extraPrice)
                                                  : (ask - lastPrice >= extraPrice);
      if(hardHit)
        {
         PrintFormat("Hard SL at max grid level hit for %s basket. Force-closing to cap loss.",
                     (type == POSITION_TYPE_BUY ? "BUY" : "SELL"));
         CloseBasket(type);
        }
     }
  }
//+------------------------------------------------------------------+
