#property strict
#property version   "1.00"
#property description "EMA pullback EA using a three-position trade basket (hedging accounts only)."

// Shared config, lot helpers, indicators, signal rules, and basket execution.
#include "EMA_Basket_Config.mqh"
#include "EMA_Basket_LotUtils.mqh"
#include "EMA_Basket_Indicators.mqh"
#include "EMA_Basket_SignalEngine.mqh"
#include "EMA_Basket_PositionManager.mqh"

//+------------------------------------------------------------------+
//| Configuration                                                    |
//+------------------------------------------------------------------+
input ENUM_TIMEFRAMES InpTimeframe          = PERIOD_CURRENT;
input int             InpFastEMAPeriod      = 20;
input int             InpSlowEMAPeriod      = 50;
input ESwingMethod    InpSwingMethod        = SWING_METHOD_CONFIRMED;
input int             InpSwingLookback      = 100;
input int             InpSwingStrength      = 3;
input double          InpTotalLots          = 0.10;
input bool            InpUseRiskPercent     = false;
input double          InpRiskPercent        = 1.0;
input double          InpTP1VolumeRatio     = 40.0;
input double          InpTP2VolumeRatio     = 30.0;
input double          InpTP3VolumeRatio     = 30.0;
input double          InpTP1RiskReward      = 1.0;
input double          InpTP2RiskReward      = 2.0;
input double          InpTP3RiskReward      = 3.0;
input long            InpMagicNumber        = 20251125;
input int             InpSlippagePoints     = 10;
input int             InpSLBufferPoints     = 10;
input int             InpBEOffsetPoints     = 0;

//+------------------------------------------------------------------+
//| EA lifecycle                                                     |
//+------------------------------------------------------------------+
SStrategyConfig       g_config;
CIndicatorManager     g_indicators;
CSignalEngine         g_signalEngine;
CBasketPositionManager g_basketManager;

int OnInit(void)
  {
   if(InpMagicNumber < 0 ||
      InpFastEMAPeriod <= 0 || InpSlowEMAPeriod <= 0 ||
      (InpSwingMethod != SWING_METHOD_CONFIRMED &&
       InpSwingMethod != SWING_METHOD_RECENT_COMPARISON) ||
      InpSwingLookback <= 0 || InpSwingStrength <= 0 ||
      InpTP1RiskReward <= 0.0 || InpTP2RiskReward <= 0.0 || InpTP3RiskReward <= 0.0 ||
      InpTP1VolumeRatio <= 0.0 || InpTP2VolumeRatio <= 0.0 || InpTP3VolumeRatio <= 0.0 ||
      InpSlippagePoints < 0 || InpSLBufferPoints < 0 || InpBEOffsetPoints < 0)
     {
      Print("Invalid EA inputs: periods, swing settings, TP ratios, volume ratios, and point settings must be positive.");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(MathAbs(InpTP1VolumeRatio + InpTP2VolumeRatio + InpTP3VolumeRatio - 100.0) > 0.0001)
     {
      Print("TP volume ratios must add up to 100.");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(!InpUseRiskPercent && InpTotalLots <= 0.0)
     {
      Print("TotalLots must be greater than zero when risk-based sizing is disabled.");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(InpUseRiskPercent && InpRiskPercent <= 0.0)
     {
      Print("RiskPercent must be greater than zero when risk-based sizing is enabled.");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING)
     {
      Print("This EA requires an MT5 hedging account so its three legs remain separate positions.");
      return INIT_FAILED;
     }

   g_config.timeframe = (InpTimeframe == PERIOD_CURRENT ? (ENUM_TIMEFRAMES)_Period : InpTimeframe);
   g_config.fastEMAPeriod = InpFastEMAPeriod;
   g_config.slowEMAPeriod = InpSlowEMAPeriod;
   g_config.swingMethod = InpSwingMethod;
   g_config.swingLookback = InpSwingLookback;
   g_config.swingStrength = InpSwingStrength;
   g_config.totalLots = InpTotalLots;
   g_config.useRiskPercent = InpUseRiskPercent;
   g_config.riskPercent = InpRiskPercent;
   g_config.tp1VolumeRatio = InpTP1VolumeRatio;
   g_config.tp2VolumeRatio = InpTP2VolumeRatio;
   g_config.tp3VolumeRatio = InpTP3VolumeRatio;
   g_config.tp1RiskReward = InpTP1RiskReward;
   g_config.tp2RiskReward = InpTP2RiskReward;
   g_config.tp3RiskReward = InpTP3RiskReward;
   g_config.magicNumber = (ulong)InpMagicNumber;
   g_config.slippagePoints = InpSlippagePoints;
   g_config.slBufferPoints = InpSLBufferPoints;
   g_config.beOffsetPoints = InpBEOffsetPoints;

   if(!g_indicators.Init(g_config))
      return INIT_FAILED;
   if(!g_basketManager.Init(g_config))
     {
      g_indicators.Release();
      return INIT_FAILED;
     }
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   g_indicators.Release();
  }

void OnTick(void)
  {
   g_basketManager.ManageOpenBasket();
   if(!g_indicators.IsNewBar())
      return;

   MqlRates closedBar;
   double fastEMA = 0.0;
   double slowEMA = 0.0;
   if(!g_indicators.GetClosedBar(closedBar, fastEMA, slowEMA))
      return;

   const ESignal signal = g_signalEngine.Evaluate(closedBar, fastEMA, slowEMA);
   if(signal == SIGNAL_NONE)
      return;

   if(g_basketManager.HasOpenPositions())
     {
      const ESignal currentDirection = g_basketManager.CurrentDirection();
      if(currentDirection == signal)
         return;
      if(!g_basketManager.CloseBasket())
        {
         Print("Opposite signal ignored: the existing basket could not be fully closed.");
         return;
        }
     }

   g_basketManager.OpenBasket(signal, closedBar.close, g_indicators);
  }

void OnTradeTransaction(const MqlTradeTransaction &transaction,
                        const MqlTradeRequest &request,
                        const MqlTradeResult &result)
  {
   g_basketManager.OnTradeTransaction(transaction);
  }
