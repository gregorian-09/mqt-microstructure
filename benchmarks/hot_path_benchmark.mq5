#property version   "1.00"
#property description "Synthetic MQT tick collection and spread hot-path benchmark"
#property script_show_inputs

#include <Microstructure.mqh>

input int BenchmarkTicks = 1000000;
input int CollectorCapacity = 4096;

void OnStart()
{
   if (BenchmarkTicks < 1 || CollectorCapacity < 1)
   {
      Print("MQT benchmark: tick count and capacity must be positive.");
      return;
   }

   CMqtTickCollector collector(CollectorCapacity);
   collector.Init(_Symbol);
   CMqtSpreadAnalyzer spread(&collector, 1000);

   MqlTick tick;
   tick.time = TimeCurrent();
   tick.bid = 1.10000;
   tick.ask = 1.10020;
   tick.last = 1.10010;
   tick.volume = 1;
   tick.volume_real = 1.0;
   tick.flags = 0;

   MqtTick classified;
   ulong started_us = GetMicrosecondCount();
   for (int i = 0; i < BenchmarkTicks; i++)
   {
      tick.time_msc = (long)i + 1;
      if (!collector.Add(tick, classified))
      {
         Print("MQT benchmark stopped: collector rejected tick ", i);
         return;
      }
      spread.QuotedSpread();
   }
   ulong elapsed_us = GetMicrosecondCount() - started_us;

   double ticks_per_second = (elapsed_us > 0)
      ? (double)BenchmarkTicks * 1000000.0 / (double)elapsed_us
      : 0;
   PrintFormat("MQT hot path: ticks=%d capacity=%d elapsed_us=%I64u ticks_per_second=%.0f avg_spread=%.8f",
      BenchmarkTicks, CollectorCapacity, elapsed_us, ticks_per_second,
      spread.AverageQuotedSpread(1000));
}
