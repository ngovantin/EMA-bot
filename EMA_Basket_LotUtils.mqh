#ifndef EMA_BASKET_LOT_UTILS_MQH
#define EMA_BASKET_LOT_UTILS_MQH

//+------------------------------------------------------------------+
//| Normalize a requested total into three valid symbol volumes.     |
//| The third leg receives rounding remainder so the sum is exact.   |
//+------------------------------------------------------------------+
int VolumeDigits(const double step)
  {
   for(int digits = 0; digits <= 8; digits++)
     {
      if(NormalizeDouble(step, digits) == step)
         return digits;
     }
   return 8;
  }

bool SplitLotsByRatio(const double totalLots, const double ratio1, const double ratio2,
                      const double ratio3, double &lot1, double &lot2, double &lot3)
  {
   lot1 = 0.0;
   lot2 = 0.0;
   lot3 = 0.0;

   double minVolume = 0.0;
   double maxVolume = 0.0;
   double step      = 0.0;
   if(!SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN, minVolume) ||
      !SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX, maxVolume) ||
      !SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP, step) ||
      step <= 0.0 || minVolume <= 0.0 || maxVolume < minVolume)
     {
      Print("SplitLots: unable to read valid symbol volume constraints.");
      return false;
     }

   const long minUnits = (long)MathCeil(minVolume / step - 1.0e-8);
   const long maxUnits = (long)MathFloor(maxVolume / step + 1.0e-8);
   const long totalUnits = (long)MathFloor(totalLots / step + 1.0e-8);
   if(totalUnits < 3 * minUnits)
     {
      PrintFormat("SplitLots: %.8f lots is below the minimum needed for three positions (%.8f).",
                  totalLots, 3.0 * minUnits * step);
      return false;
     }
   if(totalUnits > 3 * maxUnits)
     {
      PrintFormat("SplitLots: %.8f lots exceeds the combined maximum of three positions (%.8f).",
                  totalLots, 3.0 * maxUnits * step);
      return false;
     }

   const double ratioTotal = ratio1 + ratio2 + ratio3;
   if(ratio1 <= 0.0 || ratio2 <= 0.0 || ratio3 <= 0.0 || ratioTotal <= 0.0)
     {
      Print("SplitLots: all three volume ratios must be greater than zero.");
      return false;
     }

   long units[3];
   units[0] = (long)MathRound((double)totalUnits * ratio1 / ratioTotal);
   units[1] = (long)MathRound((double)totalUnits * ratio2 / ratioTotal);
   units[2] = totalUnits - units[0] - units[1];

   // Borrow missing minimum units from the largest leg without reducing it below min.
   for(int i = 0; i < 3; i++)
     {
      if(units[i] >= minUnits)
         continue;

      long deficit = minUnits - units[i];
      units[i] = minUnits;
      while(deficit > 0)
        {
         int donor = -1;
         for(int j = 0; j < 3; j++)
           {
            if(j == i || units[j] <= minUnits)
               continue;
            if(donor < 0 || units[j] > units[donor])
               donor = j;
           }
         if(donor < 0)
           {
            Print("SplitLots: unable to distribute minimum volume across the three legs.");
            return false;
           }
         const long available = units[donor] - minUnits;
         const long transfer = (available < deficit ? available : deficit);
         units[donor] -= transfer;
         deficit -= transfer;
        }
     }

   // If a leg exceeds the per-position maximum, redistribute its excess.
   for(int i = 0; i < 3; i++)
     {
      if(units[i] <= maxUnits)
         continue;

      long excess = units[i] - maxUnits;
      units[i] = maxUnits;
      for(int j = 0; j < 3 && excess > 0; j++)
        {
         if(j == i)
            continue;
         const long capacity = maxUnits - units[j];
         const long transfer = (capacity < excess ? capacity : excess);
         if(transfer > 0)
           {
            units[j] += transfer;
            excess -= transfer;
           }
        }
      if(excess > 0)
        {
         Print("SplitLots: unable to fit the requested total within per-position volume limits.");
         return false;
        }
     }

   const int digits = VolumeDigits(step);
   lot1 = NormalizeDouble((double)units[0] * step, digits);
   lot2 = NormalizeDouble((double)units[1] * step, digits);
   lot3 = NormalizeDouble((double)units[2] * step, digits);
   return (lot1 >= minVolume && lot2 >= minVolume && lot3 >= minVolume);
  }

bool SplitLots(const double totalLots, double &lot1, double &lot2, double &lot3)
  {
   return SplitLotsByRatio(totalLots, 40.0, 30.0, 30.0, lot1, lot2, lot3);
  }

//+------------------------------------------------------------------+

#endif // EMA_BASKET_LOT_UTILS_MQH
