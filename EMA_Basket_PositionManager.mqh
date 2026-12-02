#ifndef EMA_BASKET_POSITION_MANAGER_MQH
#define EMA_BASKET_POSITION_MANAGER_MQH

#include <Trade\Trade.mqh>
#include "EMA_Basket_Config.mqh"
#include "EMA_Basket_LotUtils.mqh"
#include "EMA_Basket_Indicators.mqh"

//+------------------------------------------------------------------+
//| Basket manager: on hedging accounts each leg is a separate       |
//| position; persisted milestones survive EA/terminal restarts.     |
//+------------------------------------------------------------------+
class CBasketPositionManager
  {
private:
   CTrade         m_trade;
   SStrategyConfig m_config;
   bool           m_tp1Hit;
   bool           m_tp2Hit;
   double         m_entryPrice;
   double         m_initialSL;
   double         m_oneR;
   double         m_tp1Price;
   double         m_tp2Price;
   double         m_tp3Price;
   datetime       m_basketStart;
   string         m_statePrefix;

public:
                     CBasketPositionManager(void)
     {
      m_tp1Hit = false;
      m_tp2Hit = false;
      m_entryPrice = 0.0;
      m_initialSL = 0.0;
      m_oneR = 0.0;
      m_tp1Price = 0.0;
      m_tp2Price = 0.0;
      m_tp3Price = 0.0;
      m_basketStart = 0;
     }

   bool              Init(const SStrategyConfig &config)
     {
      m_config = config;
      m_trade.SetExpertMagicNumber(m_config.magicNumber);
      m_trade.SetDeviationInPoints((ulong)m_config.slippagePoints);
      if(!m_trade.SetTypeFillingBySymbol(_Symbol))
        {
         PrintFormat("Unable to set symbol filling mode (error=%d).", GetLastError());
         return false;
        }

      m_statePrefix = "EMABasket." + _Symbol + "." + IntegerToString((long)m_config.magicNumber) + ".";
      if(HasOpenPositions())
         LoadState();
      else
         ClearState();
      return true;
     }

   bool              HasOpenPositions(void)
     {
      for(int i = PositionsTotal() - 1; i >= 0; i--)
        {
         const ulong ticket = PositionGetTicket(i);
         if(ticket == 0 || !PositionSelectByTicket(ticket))
            continue;
         if(PositionGetString(POSITION_SYMBOL) == _Symbol &&
            (ulong)PositionGetInteger(POSITION_MAGIC) == m_config.magicNumber)
            return true;
        }
      return false;
     }

   ESignal           CurrentDirection(void)
     {
      bool foundBuy = false;
      bool foundSell = false;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
        {
         const ulong ticket = PositionGetTicket(i);
         if(ticket == 0 || !PositionSelectByTicket(ticket))
            continue;
         if(PositionGetString(POSITION_SYMBOL) != _Symbol ||
            (ulong)PositionGetInteger(POSITION_MAGIC) != m_config.magicNumber)
            continue;
         if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY)
            foundBuy = true;
         else
            foundSell = true;
        }
      if(foundBuy && !foundSell)
         return SIGNAL_LONG;
      if(foundSell && !foundBuy)
         return SIGNAL_SHORT;
      return SIGNAL_NONE;
     }

   bool              OpenBasket(const ESignal signal, const double signalClose,
                                CIndicatorManager &indicators)
     {
      if(signal != SIGNAL_LONG && signal != SIGNAL_SHORT)
         return false;

      double swing = 0.0;
      if(signal == SIGNAL_LONG)
        {
         if(!indicators.FindLatestSwingLow(swing))
           {
            Print("Long signal skipped: no confirmed swing low was found.");
            return false;
           }
        }
      else if(!indicators.FindLatestSwingHigh(swing))
        {
         Print("Short signal skipped: no confirmed swing high was found.");
         return false;
        }

      MqlTick tick;
      if(!SymbolInfoTick(_Symbol, tick))
        {
         PrintFormat("Unable to read current tick (error=%d).", GetLastError());
         return false;
        }

      const double entry = (signal == SIGNAL_LONG ? tick.ask : tick.bid);
      const double buffer = (double)m_config.slBufferPoints * _Point;
      const double rawSL = (signal == SIGNAL_LONG ? swing - buffer : swing + buffer);
      const double sl = NormalizePrice(rawSL);
      if((signal == SIGNAL_LONG && sl >= entry) || (signal == SIGNAL_SHORT && sl <= entry))
        {
         PrintFormat("Signal skipped: swing-based SL %.8f is not beyond entry %.8f (closed bar %.8f).",
                     sl, entry, signalClose);
         return false;
        }

      const double oneR = MathAbs(entry - sl);
      if(oneR <= 0.0)
        {
         Print("Signal skipped: calculated risk distance is zero.");
         return false;
        }

      const double tp1 = NormalizePrice(entry + (double)signal * oneR * m_config.tp1RiskReward);
      const double tp2 = NormalizePrice(entry + (double)signal * oneR * m_config.tp2RiskReward);
      const double tp3 = NormalizePrice(entry + (double)signal * oneR * m_config.tp3RiskReward);
      if(!ValidateStops(signal, tick, sl, tp1, tp2, tp3))
         return false;

      const double totalLots = CalculateTotalLots(signal, entry, sl);
      if(totalLots <= 0.0)
         return false;

      double lots1 = 0.0;
      double lots2 = 0.0;
      double lots3 = 0.0;
      if(!SplitLotsByRatio(totalLots, m_config.tp1VolumeRatio, m_config.tp2VolumeRatio,
                           m_config.tp3VolumeRatio, lots1, lots2, lots3))
         return false;

      ResetBasketState();
      m_entryPrice = entry;
      m_initialSL = sl;
      m_oneR = oneR;
      m_tp1Price = tp1;
      m_tp2Price = tp2;
      m_tp3Price = tp3;
      m_basketStart = TimeCurrent();
      SaveState();

      if(!OpenLeg(signal, lots1, sl, tp1, "EMA_TP1") ||
         !OpenLeg(signal, lots2, sl, tp2, "EMA_TP2") ||
         !OpenLeg(signal, lots3, sl, tp3, "EMA_TP3"))
        {
         Print("Basket entry was incomplete; attempting to close every position opened for this symbol and magic.");
         if(!CloseBasket() && HasOpenPositions())
           {
            Print("Rollback was incomplete; retaining basket state so remaining positions can still be managed.");
            ManageOpenBasket();
           }
         else
            ClearState();
         return false;
        }

      PrintFormat("Opened %s basket: lots %.8f/%.8f/%.8f, entry %.8f, SL %.8f, TP %.8f/%.8f/%.8f.",
                  (signal == SIGNAL_LONG ? "LONG" : "SHORT"),
                  lots1, lots2, lots3, entry, sl, tp1, tp2, tp3);
      return true;
     }

   bool              CloseBasket(void)
     {
      bool allClosed = true;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
        {
         const ulong ticket = PositionGetTicket(i);
         if(ticket == 0 || !PositionSelectByTicket(ticket))
            continue;
         if(PositionGetString(POSITION_SYMBOL) != _Symbol ||
            (ulong)PositionGetInteger(POSITION_MAGIC) != m_config.magicNumber)
            continue;

         ResetLastError();
         const bool requestAccepted = m_trade.PositionClose(ticket, (ulong)m_config.slippagePoints);
         if(!requestAccepted || !IsSuccessfulTradeRetcode())
           {
            LogTradeFailure("PositionClose", ticket);
            allClosed = false;
           }
        }
      if(allClosed && !HasOpenPositions())
         ClearState();
      else if(HasOpenPositions())
         allClosed = false;
      return allClosed;
     }

   void              ManageOpenBasket(void)
     {
      if(!HasOpenPositions())
        {
         ClearState();
         return;
        }
      RefreshTakeProfitMilestones();
      ApplyTrailingStops();
     }

   void              OnTradeTransaction(const MqlTradeTransaction &transaction)
     {
      if(transaction.type != TRADE_TRANSACTION_DEAL_ADD || transaction.deal == 0 ||
         !HasOpenPositions())
         return;
      ManageOpenBasket();
     }

private:
   double            NormalizePrice(const double price)
     {
      double tickSize = 0.0;
      if(!SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE, tickSize) || tickSize <= 0.0)
         tickSize = _Point;
      return NormalizeDouble(MathRound(price / tickSize) * tickSize, _Digits);
     }

   bool              ValidateStops(const ESignal signal, const MqlTick &tick,
                                   const double sl, const double tp1,
                                   const double tp2, const double tp3)
     {
      const double minDistance = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
      if(signal == SIGNAL_LONG)
        {
         if(sl >= tick.bid - minDistance ||
            tp1 <= tick.ask + minDistance ||
            tp2 <= tick.ask + minDistance ||
            tp3 <= tick.ask + minDistance)
           {
            PrintFormat("Long basket skipped: SL/TP violates SYMBOL_TRADE_STOPS_LEVEL (%d points).",
                        (int)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL));
            return false;
           }
        }
      else if(sl <= tick.ask + minDistance ||
              tp1 >= tick.bid - minDistance ||
              tp2 >= tick.bid - minDistance ||
              tp3 >= tick.bid - minDistance)
        {
         PrintFormat("Short basket skipped: SL/TP violates SYMBOL_TRADE_STOPS_LEVEL (%d points).",
                     (int)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL));
         return false;
        }
      return true;
     }

   double            CalculateTotalLots(const ESignal signal, const double entry, const double sl)
     {
      if(!m_config.useRiskPercent)
         return m_config.totalLots;
      if(m_config.riskPercent <= 0.0)
        {
         Print("Risk-based sizing skipped: RiskPercent must be greater than zero.");
         return 0.0;
        }

      const double riskMoney = AccountInfoDouble(ACCOUNT_BALANCE) * m_config.riskPercent / 100.0;
      double lossForOneLot = 0.0;
      const ENUM_ORDER_TYPE orderType = (signal == SIGNAL_LONG ? ORDER_TYPE_BUY : ORDER_TYPE_SELL);
      if(!OrderCalcProfit(orderType, _Symbol, 1.0, entry, sl, lossForOneLot) ||
         lossForOneLot >= 0.0)
        {
         PrintFormat("Risk-based sizing failed to calculate a loss for one lot (error=%d).", GetLastError());
         return 0.0;
        }
      return riskMoney / MathAbs(lossForOneLot);
     }

   bool              OpenLeg(const ESignal signal, const double lots, const double sl,
                             const double tp, const string comment)
     {
      ResetLastError();
      bool requestAccepted = false;
      if(signal == SIGNAL_LONG)
         requestAccepted = m_trade.Buy(lots, _Symbol, 0.0, NormalizePrice(sl), NormalizePrice(tp), comment);
      else
         requestAccepted = m_trade.Sell(lots, _Symbol, 0.0, NormalizePrice(sl), NormalizePrice(tp), comment);

      if(!requestAccepted || !IsSuccessfulTradeRetcode())
        {
         LogTradeFailure("Open " + comment, 0);
         return false;
        }
      if(m_trade.ResultRetcode() == TRADE_RETCODE_DONE_PARTIAL)
        {
         PrintFormat("Open %s was only partially filled (requested %.8f, filled %.8f); rolling back the basket.",
                     comment, lots, m_trade.ResultVolume());
         return false;
        }
      return true;
     }

   bool              IsSuccessfulTradeRetcode(void)
     {
      const uint retcode = m_trade.ResultRetcode();
      return (retcode == TRADE_RETCODE_DONE ||
              retcode == TRADE_RETCODE_DONE_PARTIAL ||
              retcode == TRADE_RETCODE_PLACED);
     }

   void              LogTradeFailure(const string operation, const ulong ticket)
     {
      PrintFormat("%s failed (ticket=%I64u, retcode=%u: %s, error=%d).",
                  operation, ticket, m_trade.ResultRetcode(),
                  m_trade.ResultRetcodeDescription(), GetLastError());
     }

   string            StateKey(const string suffix)
     {
      return m_statePrefix + suffix;
     }

   void              SaveState(void)
     {
      GlobalVariableSet(StateKey("Entry"), m_entryPrice);
      GlobalVariableSet(StateKey("SL"), m_initialSL);
      GlobalVariableSet(StateKey("R"), m_oneR);
      GlobalVariableSet(StateKey("TP1"), m_tp1Price);
      GlobalVariableSet(StateKey("TP2"), m_tp2Price);
      GlobalVariableSet(StateKey("TP3"), m_tp3Price);
      GlobalVariableSet(StateKey("Start"), (double)m_basketStart);
      GlobalVariableSet(StateKey("TP1Hit"), (m_tp1Hit ? 1.0 : 0.0));
      GlobalVariableSet(StateKey("TP2Hit"), (m_tp2Hit ? 1.0 : 0.0));
      GlobalVariablesFlush();
     }

   void              ClearState(void)
     {
      GlobalVariableDel(StateKey("Entry"));
      GlobalVariableDel(StateKey("SL"));
      GlobalVariableDel(StateKey("R"));
      GlobalVariableDel(StateKey("TP1"));
      GlobalVariableDel(StateKey("TP2"));
      GlobalVariableDel(StateKey("TP3"));
      GlobalVariableDel(StateKey("Start"));
      GlobalVariableDel(StateKey("TP1Hit"));
      GlobalVariableDel(StateKey("TP2Hit"));
      ResetBasketState();
     }

   void              ResetBasketState(void)
     {
      m_tp1Hit = false;
      m_tp2Hit = false;
      m_entryPrice = 0.0;
      m_initialSL = 0.0;
      m_oneR = 0.0;
      m_tp1Price = 0.0;
      m_tp2Price = 0.0;
      m_tp3Price = 0.0;
      m_basketStart = 0;
     }

   void              LoadState(void)
     {
      if(GlobalVariableCheck(StateKey("Entry")) &&
         GlobalVariableCheck(StateKey("R")) &&
         GlobalVariableCheck(StateKey("TP1")) &&
         GlobalVariableCheck(StateKey("Start")))
        {
         m_entryPrice = GlobalVariableGet(StateKey("Entry"));
         m_initialSL = (GlobalVariableCheck(StateKey("SL")) ? GlobalVariableGet(StateKey("SL")) : 0.0);
         m_oneR = GlobalVariableGet(StateKey("R"));
         m_tp1Price = GlobalVariableGet(StateKey("TP1"));
         m_tp2Price = (GlobalVariableCheck(StateKey("TP2")) ? GlobalVariableGet(StateKey("TP2")) : 0.0);
         m_tp3Price = (GlobalVariableCheck(StateKey("TP3")) ? GlobalVariableGet(StateKey("TP3")) : 0.0);
         m_basketStart = (datetime)GlobalVariableGet(StateKey("Start"));
         m_tp1Hit = (GlobalVariableCheck(StateKey("TP1Hit")) && GlobalVariableGet(StateKey("TP1Hit")) > 0.5);
         m_tp2Hit = (GlobalVariableCheck(StateKey("TP2Hit")) && GlobalVariableGet(StateKey("TP2Hit")) > 0.5);
        }
      else
         RebuildStateFromPositions();

      RefreshTakeProfitMilestones();
     }

   void              RebuildStateFromPositions(void)
     {
      datetime earliestTime = 0;
      double referenceEntry = 0.0;
      double referenceTP = 0.0;
      string referenceComment = "";
      for(int i = PositionsTotal() - 1; i >= 0; i--)
        {
         const ulong ticket = PositionGetTicket(i);
         if(ticket == 0 || !PositionSelectByTicket(ticket))
            continue;
         if(PositionGetString(POSITION_SYMBOL) != _Symbol ||
            (ulong)PositionGetInteger(POSITION_MAGIC) != m_config.magicNumber)
            continue;
         const datetime positionTime = (datetime)PositionGetInteger(POSITION_TIME);
         if(earliestTime == 0 || positionTime < earliestTime)
            earliestTime = positionTime;
         if(referenceComment == "" || PositionGetString(POSITION_COMMENT) == "EMA_TP3")
           {
            referenceEntry = PositionGetDouble(POSITION_PRICE_OPEN);
            referenceTP = PositionGetDouble(POSITION_TP);
            referenceComment = PositionGetString(POSITION_COMMENT);
           }
        }

      m_basketStart = earliestTime;
      m_entryPrice = referenceEntry;
      if(referenceTP > 0.0 && referenceEntry > 0.0)
        {
         double rewardMultiple = 0.0;
         if(referenceComment == "EMA_TP1")
            rewardMultiple = m_config.tp1RiskReward;
         else if(referenceComment == "EMA_TP2")
            rewardMultiple = m_config.tp2RiskReward;
         else
            rewardMultiple = m_config.tp3RiskReward;
         m_oneR = MathAbs(referenceTP - referenceEntry) / rewardMultiple;
         const ESignal direction = CurrentDirection();
         m_tp1Price = NormalizePrice(referenceEntry + (double)direction * m_oneR * m_config.tp1RiskReward);
         m_tp2Price = NormalizePrice(referenceEntry + (double)direction * m_oneR * m_config.tp2RiskReward);
         m_tp3Price = NormalizePrice(referenceEntry + (double)direction * m_oneR * m_config.tp3RiskReward);
        }
      SaveState();
     }

   string            EntryCommentForPosition(const ulong positionId)
     {
      if(!HistorySelectByPosition(positionId))
         return "";
      for(int i = 0; i < HistoryDealsTotal(); i++)
        {
         const ulong deal = HistoryDealGetTicket(i);
         if(deal == 0 || (ENUM_DEAL_ENTRY)HistoryDealGetInteger(deal, DEAL_ENTRY) != DEAL_ENTRY_IN)
            continue;
         const string comment = HistoryDealGetString(deal, DEAL_COMMENT);
         if(comment == "EMA_TP1" || comment == "EMA_TP2" || comment == "EMA_TP3")
            return comment;
        }
      return "";
     }

   void              RefreshTakeProfitMilestones(void)
     {
      if(m_basketStart <= 0)
         return;
      if(!HistorySelect(m_basketStart, TimeCurrent()))
        {
         PrintFormat("HistorySelect failed while restoring TP milestones (error=%d).", GetLastError());
         return;
        }

      ulong positionIds[];
      int count = 0;
      const int totalDeals = HistoryDealsTotal();
      for(int i = 0; i < totalDeals; i++)
        {
         const ulong deal = HistoryDealGetTicket(i);
         if(deal == 0)
            continue;
         if(HistoryDealGetString(deal, DEAL_SYMBOL) != _Symbol ||
            (ulong)HistoryDealGetInteger(deal, DEAL_MAGIC) != m_config.magicNumber ||
            (ENUM_DEAL_REASON)HistoryDealGetInteger(deal, DEAL_REASON) != DEAL_REASON_TP)
            continue;
         const ENUM_DEAL_ENTRY entry = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(deal, DEAL_ENTRY);
         if(entry != DEAL_ENTRY_OUT && entry != DEAL_ENTRY_OUT_BY)
            continue;

         const ulong positionId = (ulong)HistoryDealGetInteger(deal, DEAL_POSITION_ID);
         bool exists = false;
         for(int j = 0; j < count; j++)
           {
            if(positionIds[j] == positionId)
              {
               exists = true;
               break;
              }
           }
         if(!exists)
           {
            ArrayResize(positionIds, count + 1);
            positionIds[count] = positionId;
            count++;
           }
        }

      bool changed = false;
      for(int i = 0; i < count; i++)
        {
         const string legComment = EntryCommentForPosition(positionIds[i]);
         if(legComment == "EMA_TP1" && !m_tp1Hit)
           {
            m_tp1Hit = true;
            changed = true;
           }
         else if(legComment == "EMA_TP2" && !m_tp2Hit)
           {
            m_tp2Hit = true;
            changed = true;
           }
        }
      if(changed)
         SaveState();
     }

   void              ApplyTrailingStops(void)
     {
      if(!m_tp1Hit)
         return;
      MqlTick tick;
      if(!SymbolInfoTick(_Symbol, tick))
        {
         PrintFormat("Unable to read tick while managing basket stops (error=%d).", GetLastError());
         return;
        }

      const double minDistance = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
        {
         const ulong ticket = PositionGetTicket(i);
         if(ticket == 0 || !PositionSelectByTicket(ticket))
            continue;
         if(PositionGetString(POSITION_SYMBOL) != _Symbol ||
            (ulong)PositionGetInteger(POSITION_MAGIC) != m_config.magicNumber)
            continue;

         const string comment = PositionGetString(POSITION_COMMENT);
         double targetSL = 0.0;
         if(m_tp2Hit && comment == "EMA_TP3")
            targetSL = m_tp1Price;
         else if(!m_tp2Hit && (comment == "EMA_TP2" || comment == "EMA_TP3"))
           {
            const double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
            const double offset = (double)m_config.beOffsetPoints * _Point;
            targetSL = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY
                       ? openPrice + offset
                       : openPrice - offset;
           }
         else
            continue;

         targetSL = NormalizePrice(targetSL);
         const ENUM_POSITION_TYPE type = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
         if(type == POSITION_TYPE_BUY && targetSL >= tick.bid - minDistance)
           {
            PrintFormat("Deferred SL move for ticket %I64u: target %.8f is inside the current stop distance.",
                        ticket, targetSL);
            continue;
           }
         if(type == POSITION_TYPE_SELL && targetSL <= tick.ask + minDistance)
           {
            PrintFormat("Deferred SL move for ticket %I64u: target %.8f is inside the current stop distance.",
                        ticket, targetSL);
            continue;
           }

         const double currentSL = PositionGetDouble(POSITION_SL);
         const bool improvesSL = (type == POSITION_TYPE_BUY
                                  ? (currentSL == 0.0 || targetSL > currentSL + _Point * 0.1)
                                  : (currentSL == 0.0 || targetSL < currentSL - _Point * 0.1));
         if(!improvesSL)
            continue;

         const double currentTP = PositionGetDouble(POSITION_TP);
         ResetLastError();
         const bool requestAccepted = m_trade.PositionModify(ticket, targetSL, NormalizePrice(currentTP));
         if(!requestAccepted || !IsSuccessfulTradeRetcode())
            LogTradeFailure("PositionModify", ticket);
        }
     }
  };

//+------------------------------------------------------------------+

#endif // EMA_BASKET_POSITION_MANAGER_MQH
