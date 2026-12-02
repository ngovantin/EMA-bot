#ifndef EMA_BASKET_SIGNAL_ENGINE_MQH
#define EMA_BASKET_SIGNAL_ENGINE_MQH

#include "EMA_Basket_Config.mqh"

//+------------------------------------------------------------------+
//| Signal engine: evaluates only the completed candle at shift 1.   |
//+------------------------------------------------------------------+
class CSignalEngine
  {
public:
   ESignal           Evaluate(const MqlRates &bar, const double fastEMA, const double slowEMA)
     {
      const bool crossesEMA =
         (bar.low <= fastEMA && bar.high >= fastEMA) ||
         ((bar.open < fastEMA && bar.close > fastEMA) ||
          (bar.open > fastEMA && bar.close < fastEMA)) ||
         (bar.low <= slowEMA && bar.high >= slowEMA) ||
         ((bar.open < slowEMA && bar.close > slowEMA) ||
          (bar.open > slowEMA && bar.close < slowEMA));

      if(!crossesEMA)
         return SIGNAL_NONE;
      if(bar.close > bar.open && bar.close > fastEMA && bar.close > slowEMA)
         return SIGNAL_LONG;
      if(bar.close < bar.open && bar.close < fastEMA && bar.close < slowEMA)
         return SIGNAL_SHORT;
      return SIGNAL_NONE;
     }
  };

//+------------------------------------------------------------------+

#endif // EMA_BASKET_SIGNAL_ENGINE_MQH
