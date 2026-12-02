#ifndef EMA_BASKET_CONFIG_MQH
#define EMA_BASKET_CONFIG_MQH

enum ESwingMethod
  {
   SWING_METHOD_CONFIRMED = 0,
   SWING_METHOD_RECENT_COMPARISON = 1
  };

struct SStrategyConfig
  {
   ENUM_TIMEFRAMES timeframe;
   int             fastEMAPeriod;
   int             slowEMAPeriod;
   ESwingMethod    swingMethod;
   int             swingLookback;
   int             swingStrength;
   double          totalLots;
   bool            useRiskPercent;
   double          riskPercent;
   double          tp1VolumeRatio;
   double          tp2VolumeRatio;
   double          tp3VolumeRatio;
   double          tp1RiskReward;
   double          tp2RiskReward;
   double          tp3RiskReward;
   ulong           magicNumber;
   int             slippagePoints;
   int             slBufferPoints;
   int             beOffsetPoints;
  };

enum ESignal
  {
   SIGNAL_NONE = 0,
   SIGNAL_LONG = 1,
   SIGNAL_SHORT = -1
  };

//+------------------------------------------------------------------+

#endif // EMA_BASKET_CONFIG_MQH
