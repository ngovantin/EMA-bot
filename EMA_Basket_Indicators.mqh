#ifndef EMA_BASKET_INDICATORS_MQH
#define EMA_BASKET_INDICATORS_MQH

#include "EMA_Basket_Config.mqh"

//+------------------------------------------------------------------+
//| Indicator manager: closed-bar data, bar timing, and swing        |
//| detection.                                                       |
//+------------------------------------------------------------------+
class CIndicatorManager
  {
private:
   int             m_fastHandle;
   int             m_slowHandle;
   ENUM_TIMEFRAMES m_timeframe;
   int             m_swingLookback;
   int             m_swingStrength;
   ESwingMethod    m_swingMethod;
   datetime        m_lastBarTime;

public:
                     CIndicatorManager(void)
     {
      m_fastHandle = INVALID_HANDLE;
      m_slowHandle = INVALID_HANDLE;
      m_timeframe = PERIOD_CURRENT;
      m_swingLookback = 0;
      m_swingStrength = 0;
      m_swingMethod = SWING_METHOD_CONFIRMED;
      m_lastBarTime = 0;
     }

   bool              Init(const SStrategyConfig &config)
     {
      m_timeframe = config.timeframe;
      m_swingLookback = config.swingLookback;
      m_swingStrength = config.swingStrength;
      m_swingMethod = config.swingMethod;

      m_fastHandle = iMA(_Symbol, m_timeframe, config.fastEMAPeriod, 0, MODE_EMA, PRICE_CLOSE);
      m_slowHandle = iMA(_Symbol, m_timeframe, config.slowEMAPeriod, 0, MODE_EMA, PRICE_CLOSE);
      if(m_fastHandle == INVALID_HANDLE || m_slowHandle == INVALID_HANDLE)
        {
         PrintFormat("Indicator initialization failed (fast=%d, slow=%d, error=%d).",
                     m_fastHandle, m_slowHandle, GetLastError());
         Release();
         return false;
        }

      m_lastBarTime = iTime(_Symbol, m_timeframe, 0);
      if(m_lastBarTime <= 0)
        {
         PrintFormat("Unable to read current bar time (error=%d).", GetLastError());
         Release();
         return false;
        }
      return true;
     }

   void              Release(void)
     {
      if(m_fastHandle != INVALID_HANDLE)
         IndicatorRelease(m_fastHandle);
      if(m_slowHandle != INVALID_HANDLE)
         IndicatorRelease(m_slowHandle);
      m_fastHandle = INVALID_HANDLE;
      m_slowHandle = INVALID_HANDLE;
     }

   bool              IsNewBar(void)
     {
      const datetime currentBarTime = iTime(_Symbol, m_timeframe, 0);
      if(currentBarTime <= 0)
         return false;
      if(currentBarTime == m_lastBarTime)
         return false;
      m_lastBarTime = currentBarTime;
      return true;
     }

   bool              GetClosedBar(MqlRates &bar, double &fastEMA, double &slowEMA)
     {
      MqlRates rates[];
      double fastValues[];
      double slowValues[];
      ArraySetAsSeries(rates, true);
      ArraySetAsSeries(fastValues, true);
      ArraySetAsSeries(slowValues, true);

      if(CopyRates(_Symbol, m_timeframe, 1, 1, rates) != 1)
        {
         PrintFormat("CopyRates failed for the last closed bar (error=%d).", GetLastError());
         return false;
        }
      if(CopyBuffer(m_fastHandle, 0, 1, 1, fastValues) != 1 ||
         CopyBuffer(m_slowHandle, 0, 1, 1, slowValues) != 1)
        {
         PrintFormat("CopyBuffer failed for EMA data (error=%d).", GetLastError());
         return false;
        }

      bar = rates[0];
      fastEMA = fastValues[0];
      slowEMA = slowValues[0];
      return true;
     }

   bool              FindLatestSwingLow(double &swingPrice)
     {
      return FindLatestSwing(false, swingPrice);
     }

   bool              FindLatestSwingHigh(double &swingPrice)
     {
      return FindLatestSwing(true, swingPrice);
     }

private:
   bool              FindLatestSwing(const bool findHigh, double &swingPrice)
     {
      if(m_swingMethod == SWING_METHOD_RECENT_COMPARISON)
         return FindLatestSwingRecentComparison(findHigh, swingPrice);

      return FindLatestConfirmedSwing(findHigh, swingPrice);
     }

   bool              FindLatestSwingRecentComparison(const bool findHigh, double &swingPrice)
     {
      const int maxShift = MathMax(2, m_swingLookback + 2);
      const int needBars = maxShift + 2;
      MqlRates rates[];
      ArraySetAsSeries(rates, true);
      const int copied = CopyRates(_Symbol, m_timeframe, 0, needBars, rates);
      if(copied < 4)
        {
         PrintFormat("Not enough bars to find swing (copied=%d, error=%d).",
                     copied, GetLastError());
         return false;
        }

      const double bar1Val = (findHigh ? rates[1].high : rates[1].low);
      const double bar2Val = (findHigh ? rates[2].high : rates[2].low);
      const bool bar1Wins = findHigh ? (bar1Val > bar2Val) : (bar1Val < bar2Val);
      if(bar1Wins)
        {
         swingPrice = bar1Val;
         return true;
        }

      const int lastMiddle = MathMin(maxShift, copied - 2);
      for(int i = 2; i <= lastMiddle; i++)
        {
         const double rightVal = (findHigh ? rates[i - 1].high : rates[i - 1].low);
         const double midVal = (findHigh ? rates[i].high : rates[i].low);
         const double leftVal = (findHigh ? rates[i + 1].high : rates[i + 1].low);
         const bool isSwing3 = findHigh
                               ? (midVal > rightVal && midVal > leftVal)
                               : (midVal < rightVal && midVal < leftVal);

         if(isSwing3)
           {
            swingPrice = midVal;
            return true;
           }
        }
      return false;
     }

   bool              FindLatestConfirmedSwing(const bool findHigh, double &swingPrice)
     {
      const int required = m_swingLookback + 2 * m_swingStrength + 2;
      MqlRates rates[];
      ArraySetAsSeries(rates, true);
      const int copied = CopyRates(_Symbol, m_timeframe, 0, required, rates);
      if(copied < m_swingStrength * 2 + 2)
        {
         PrintFormat("Not enough bars to find a confirmed swing (copied=%d, error=%d).",
                     copied, GetLastError());
         return false;
        }

      const int lastCandidate = MathMin(m_swingStrength + m_swingLookback, copied - m_swingStrength - 1);
      for(int shift = m_swingStrength + 1; shift <= lastCandidate; shift++)
        {
         bool isSwing = true;
         const double candidate = (findHigh ? rates[shift].high : rates[shift].low);
         for(int offset = 1; offset <= m_swingStrength; offset++)
           {
            if(findHigh)
              {
               if(candidate <= rates[shift - offset].high || candidate <= rates[shift + offset].high)
                 {
                  isSwing = false;
                  break;
                 }
              }
            else if(candidate >= rates[shift - offset].low || candidate >= rates[shift + offset].low)
              {
               isSwing = false;
               break;
              }
           }
         if(isSwing)
           {
            swingPrice = candidate;
            return true;
           }
        }
      return false;
     }
  };

//+------------------------------------------------------------------+

#endif // EMA_BASKET_INDICATORS_MQH
