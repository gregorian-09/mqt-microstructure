/** @file EventCoordinator.mqh @brief Central coordinator for the microstructure pipeline. */

#include "DataTypes.mqh"
#include "Collectors.mqh"
#include "Liquidity.mqh"
#include "OrderFlow.mqh"
#include "PriceImpact.mqh"
#include "Volatility.mqh"
#include "TradeClassification.mqh"
#include "DurationAnalysis.mqh"
#include "MarketModels.mqh"
#include "BookResiliency.mqh"
#include "VolumeProfile.mqh"
#include "InfoShare.mqh"
#include "Serialization.mqh"

#ifndef MQT_EVENT_COORDINATOR_MQH
#define MQT_EVENT_COORDINATOR_MQH

/** Callback for buffer overflow events. */
typedef void (*MqtOverflowCallback)(string symbol, int dropped_count, int module_id);

/** Central event coordinator that owns or binds the selected pipeline modules. */
class CMqtEventCoordinator
{
public:
   struct MqtModulePriority
   {
      uint module;
      int  priority;
   };

private:
   string    m_symbol;
   MqtConfig m_cfg;
   int       m_error;
   bool      m_initialized;
   bool      m_overloaded;
   long      m_last_warning_msc;
   int       m_overflow_drops;
   MqtOverflowCallback m_overflow_cb;

   CMqtTickCollector         *m_ticks;
   CMqtQuoteCollector        *m_quotes;
   CMqtTradeCollector        *m_trades;
   CMqtOrderBookCollector    *m_book;
   CMqtSpreadAnalyzer        *m_spread;
   CMqtDepthAnalyzer          *m_depth;
   CMqtCumulativeVolumeDelta  *m_cvd;
   CMqtOrderFlowImbalance     *m_flow;
   CMqtVPIN                   *m_vpin;
   CMqtFlowToxicity           *m_toxicity;
   CMqtKyleLambda             *m_kyle;
   CMqtAmihudIlliquidity      *m_amihud;
   CMqtHasbrouckImpact        *m_hasbrouck;
   CMqtRealizedVolatility     *m_vol;
   CMqtMicrostructureNoise    *m_noise;
   CMqtVolatilitySignature    *m_sig;
   CMqtTickRule               *m_tick_rule;
   CMqtLeeReady               *m_lee_ready;
   CMqtBatchClassifier        *m_classifier;
   CMqtTradeDuration          *m_duration;
   CMqtACDModel               *m_acd;
   CMqtIntensityEstimator     *m_intensity;
   CMqtRegimeDetector         *m_regime;
   CMqtMarketMakerModel       *m_mm_model;
   CMqtMicrostructureScore    *m_score;
   CMqtBookResiliency          *m_resiliency;
   CMqtVolumeProfile           *m_vol_profile;
   CMqtHasbrouckInfoShare      *m_info_share;

   CMqtTickCollector      *m_external_ticks;
   CMqtQuoteCollector     *m_external_quotes;
   CMqtTradeCollector     *m_external_trades;
   CMqtOrderBookCollector *m_external_book;

   bool   m_run_cvd;
   bool   m_run_vpin;
   bool   m_run_kyle;
   bool   m_run_duration;
   bool   m_run_vol_profile;
   bool   m_run_spread;
   int    m_tick_counter;
   int    m_cross_check_throttle;
   double m_prev_tick_price;
   double m_prev_tick_mid;
   double m_prev_trade_price;

   struct MqtAllocRecord
   {
      void   *ptr;
      string  name;
   };
   MqtAllocRecord m_alloc_log[32];
   int m_alloc_count;

   bool IsActive(uint module) const
   {
      return (m_cfg.active_modules & module) != 0;
   }

   void LogAlloc(void *ptr, string name)
   {
      if (m_alloc_count < ArraySize(m_alloc_log))
      {
         m_alloc_log[m_alloc_count].ptr = ptr;
         m_alloc_log[m_alloc_count].name = name;
         m_alloc_count++;
      }
   }

   template<typename T>
   T* SafeAlloc(T* &ptr, string name)
   {
      if (ptr != NULL)
         return ptr;
      ptr = new T();
      if (ptr == NULL)
      {
         m_error = MQT_ERR_MEMORY;
         if (m_cfg.log_errors)
            Print("MQT: allocation failed for ", name);
      }
      else
         LogAlloc(ptr, name);
      return ptr;
   }

   template<typename T, typename P1>
   T* SafeAlloc1(T* &ptr, string name, P1 p1)
   {
      if (ptr != NULL)
         return ptr;
      ptr = new T(p1);
      if (ptr == NULL)
      {
         m_error = MQT_ERR_MEMORY;
         if (m_cfg.log_errors)
            Print("MQT: allocation failed for ", name);
      }
      else
         LogAlloc(ptr, name);
      return ptr;
   }

   void ResetModulePointers()
   {
      m_ticks = m_external_ticks;
      m_quotes = m_external_quotes;
      m_trades = m_external_trades;
      m_book = m_external_book;
      m_spread = NULL;
      m_depth = NULL;
      m_cvd = NULL;
      m_flow = NULL;
      m_vpin = NULL;
      m_toxicity = NULL;
      m_kyle = NULL;
      m_amihud = NULL;
      m_hasbrouck = NULL;
      m_vol = NULL;
      m_noise = NULL;
      m_sig = NULL;
      m_tick_rule = NULL;
      m_lee_ready = NULL;
      m_classifier = NULL;
      m_duration = NULL;
      m_acd = NULL;
      m_intensity = NULL;
      m_regime = NULL;
      m_mm_model = NULL;
      m_score = NULL;
      m_resiliency = NULL;
      m_vol_profile = NULL;
      m_info_share = NULL;
   }

   void FreeAll()
   {
      for (int i = m_alloc_count - 1; i >= 0; i--)
      {
         if (m_alloc_log[i].ptr != NULL)
         {
            delete m_alloc_log[i].ptr;
            m_alloc_log[i].ptr = NULL;
         }
      }
      m_alloc_count = 0;
      ResetModulePointers();
      m_initialized = false;
   }

   void RecordOverflow(int module_id)
   {
      m_overflow_drops++;
      if (m_overflow_cb != NULL)
         m_overflow_cb(m_symbol, m_overflow_drops, module_id);
   }

   bool CopyMidPrices(double &prices[], int limit)
   {
      if (m_ticks == NULL || m_ticks.Count() < 2 || limit < 2)
         return false;
      int n = MathMin(limit, m_ticks.Count());
      ArrayResize(prices, n);
      for (int i = 0; i < n; i++)
      {
         MqtTick tick;
         if (!m_ticks.GetAt(m_ticks.Count() - n + i, tick))
            return false;
         prices[i] = tick.MidPrice();
      }
      return true;
   }

   void DispatchTrade(const MqtTick &tick)
   {
      if (!tick.HasTrade())
         return;

      double volume = tick.TradeVolume();
      bool known_direction = tick.direction == MQT_TICK_BUY ||
         tick.direction == MQT_TICK_SELL;

      if (known_direction)
      {
         double signed_volume = (tick.direction == MQT_TICK_BUY) ? volume : -volume;
         if (m_run_cvd)
            m_cvd.AddVolume(tick.last, volume, tick.direction);
         if (m_run_vpin)
            m_vpin.AddTradeVolume(tick.last, volume, tick.direction);
         if (m_run_kyle)
            m_kyle.Add(tick.MidPrice(), signed_volume);
         if (m_flow != NULL)
         {
            if (tick.direction == MQT_TICK_BUY)
               m_flow.AddBar(volume, 0);
            else
               m_flow.AddBar(0, volume);
         }
         if (m_toxicity != NULL)
         {
            if (tick.direction == MQT_TICK_BUY)
               m_toxicity.UpdatePressures(volume, 0);
            else
               m_toxicity.UpdatePressures(0, volume);
         }
      }
      if (m_run_duration)
      {
         m_duration.AddTrade(tick.time_msc);
         if (m_intensity != NULL)
            m_intensity.AddTrade(tick.time_msc);
         if (m_acd != NULL && m_duration.CurrentDuration() > 0)
            m_acd.Estimate(m_duration.CurrentDuration());
      }
      if (m_run_vol_profile)
         m_vol_profile.AddTrade(tick.last, tick.volume, tick.volume_real);

      if (m_amihud != NULL && m_prev_trade_price > 0)
         m_amihud.AddBar(m_prev_trade_price, tick.last, volume);
      m_prev_trade_price = tick.last;

      if (known_direction && m_prev_tick_mid > 0 && tick.MidPrice() > 0)
      {
         double change = MathLog(tick.MidPrice() / m_prev_tick_mid);
         double sign = (tick.direction == MQT_TICK_BUY) ? 1.0 : -1.0;
         if (m_hasbrouck != NULL)
            m_hasbrouck.Add(change, sign);
         if (m_info_share != NULL)
            m_info_share.Add(change, sign);
      }

      if (m_tick_rule != NULL)
         m_tick_rule.ClassifyVolume(tick.last, volume);
      if (m_lee_ready != NULL)
         m_lee_ready.ClassifyVolume(tick.last, volume, tick.bid, tick.ask);
      if (m_classifier != NULL)
         m_classifier.ConsensusVolume(tick.last, volume, tick.bid, tick.ask, tick.flags);
   }

   bool ProcessExternalTrade(double price, double volume, uint flags, long time_msc)
   {
      if (!m_initialized)
      {
         m_error = MQT_ERR_NOT_INITIALIZED;
         return false;
      }
      if (price <= 0 || volume <= 0)
      {
         m_error = MQT_ERR_INVALID_PARAM;
         return false;
      }

      if (m_trades != NULL)
      {
         ulong integer_volume = (ulong)MathMax(0.0, MathFloor(volume));
         if (m_trades.IsFull() && !m_trades.IsAdaptive())
            RecordOverflow(MQT_MODULE_TRADE_COLLECTOR);
         if (!m_trades.AddTrade(price, integer_volume, flags, time_msc, volume))
         {
            m_error = MQT_ERR_MEMORY;
            return false;
         }
      }

      MqtTick tick;
      tick.last = price;
      tick.volume = (ulong)MathMax(0.0, MathFloor(volume));
      tick.volume_real = volume;
      tick.flags = flags;
      tick.time_msc = (time_msc > 0) ? time_msc : TimeCurrent() * 1000;
      tick.bid = SymbolInfoDouble(m_symbol, SYMBOL_BID);
      tick.ask = SymbolInfoDouble(m_symbol, SYMBOL_ASK);
      if (m_prev_tick_mid <= 0 && m_prev_trade_price > 0)
         m_prev_tick_mid = m_prev_trade_price;
      if (m_cfg.use_flags_classification && (flags & TICK_FLAG_BUY) == TICK_FLAG_BUY)
         tick.direction = MQT_TICK_BUY;
      else if (m_cfg.use_flags_classification && (flags & TICK_FLAG_SELL) == TICK_FLAG_SELL)
         tick.direction = MQT_TICK_SELL;
      else if (m_prev_trade_price > 0)
         tick.direction = (price > m_prev_trade_price) ? MQT_TICK_BUY :
                          (price < m_prev_trade_price) ? MQT_TICK_SELL : MQT_TICK_UNKNOWN;

      DispatchTrade(tick);
      m_prev_tick_mid = tick.MidPrice();
      if (m_resiliency != NULL)
         m_resiliency.OnTrade(tick.time_msc, price, tick.volume);
      return true;
   }

public:
   CMqtEventCoordinator()
   {
      m_symbol = "";
      m_error = MQT_ERR_OK;
      m_initialized = false;
      m_overloaded = false;
      m_last_warning_msc = 0;
      m_overflow_drops = 0;
      m_overflow_cb = NULL;
      m_external_ticks = NULL;
      m_external_quotes = NULL;
      m_external_trades = NULL;
      m_external_book = NULL;
      m_alloc_count = 0;
      m_tick_counter = 0;
      m_cross_check_throttle = 100;
      m_prev_tick_price = 0;
      m_prev_tick_mid = 0;
      m_prev_trade_price = 0;
      m_run_cvd = false;
      m_run_vpin = false;
      m_run_kyle = false;
      m_run_duration = false;
      m_run_vol_profile = false;
      m_run_spread = false;
      ResetModulePointers();
   }

   ~CMqtEventCoordinator()
   {
      Shutdown();
   }

   int LastError() const { return m_error; }
   bool IsInitialized() const { return m_initialized; }
   bool IsOverloaded() const { return m_overloaded; }
   string Symbol() const { return m_symbol; }
   MqtConfig Config() const { return m_cfg; }
   void SetOverflowCallback(MqtOverflowCallback cb) { m_overflow_cb = cb; }
   int DroppedCount() const { return m_overflow_drops; }

   /** Initialise selected modules and their collector dependencies. */
   bool Init(const MqtConfig &cfg)
   {
      if (m_initialized || m_alloc_count > 0)
         Shutdown();

      m_cfg = cfg;
      m_symbol = cfg.symbol;
      m_error = MQT_ERR_OK;
      m_overflow_drops = 0;
      m_overloaded = false;
      m_prev_tick_price = 0;
      m_prev_tick_mid = 0;
      m_prev_trade_price = 0;

      if (!m_cfg.Validate())
      {
         m_error = MQT_ERR_INVALID_PARAM;
         return false;
      }

      bool needs_ticks = IsActive(MQT_MODULE_TICK_COLLECTOR) ||
         IsActive(MQT_MODULE_SPREAD_ANALYZER) || IsActive(MQT_MODULE_CVD) ||
         IsActive(MQT_MODULE_VPIN) || IsActive(MQT_MODULE_KYLE) ||
         IsActive(MQT_MODULE_AMIHUD) || IsActive(MQT_MODULE_HASBROUCK) ||
         IsActive(MQT_MODULE_VOLATILITY) || IsActive(MQT_MODULE_NOISE) ||
         IsActive(MQT_MODULE_DURATION) || IsActive(MQT_MODULE_VOLUME_PROFILE) ||
         IsActive(MQT_MODULE_INFO_SHARE);
      bool needs_book = m_cfg.enable_book_depth &&
         (IsActive(MQT_MODULE_BOOK_COLLECTOR) || IsActive(MQT_MODULE_DEPTH_ANALYZER) ||
          IsActive(MQT_MODULE_BOOK_RESILIENCY));

      if (needs_ticks && SafeAlloc1(m_ticks, "TickCollector", m_cfg.tick_buffer_size) == NULL)
         { Shutdown(); return false; }
      if (m_ticks != NULL)
      {
         if (m_external_ticks == NULL)
            m_ticks.Init(m_symbol);
         m_ticks.SetUseFlagsClassification(m_cfg.use_flags_classification);
         m_ticks.SetAdaptive(m_cfg.adaptive_buffers);
      }
      if (IsActive(MQT_MODULE_QUOTE_COLLECTOR) || IsActive(MQT_MODULE_NOISE))
      {
         if (SafeAlloc1(m_quotes, "QuoteCollector", m_cfg.quote_buffer_size) == NULL)
            { Shutdown(); return false; }
         if (m_external_quotes == NULL)
            m_quotes.Init(m_symbol);
         m_quotes.SetAdaptive(m_cfg.adaptive_buffers);
      }
      if (IsActive(MQT_MODULE_TRADE_COLLECTOR))
      {
         if (SafeAlloc1(m_trades, "TradeCollector", m_cfg.trade_buffer_size) == NULL)
            { Shutdown(); return false; }
         if (m_external_trades == NULL)
            m_trades.Init(m_symbol);
         m_trades.SetAdaptive(m_cfg.adaptive_buffers);
      }
      if (needs_book)
      {
         if (m_book == NULL && SafeAlloc1(m_book, "BookCollector", m_cfg.book_snapshot_count) == NULL)
            { Shutdown(); return false; }
         m_book.SetAdaptive(m_cfg.adaptive_buffers);
         if (m_external_book == NULL && !m_book.Init(m_symbol))
         {
            m_error = MQT_ERR_MARKET_BOOK_UNAVAIL;
            if (m_cfg.log_errors)
               Print("MQT: MarketBookAdd failed for ", m_symbol, " error=", GetLastError());
            Shutdown();
            return false;
         }
      }

      if (IsActive(MQT_MODULE_SPREAD_ANALYZER))
      {
         if (SafeAlloc(m_spread, "SpreadAnalyzer") == NULL)
            { Shutdown(); return false; }
         m_spread.SetCollector(m_ticks);
      }
      if (IsActive(MQT_MODULE_DEPTH_ANALYZER))
      {
         if (SafeAlloc(m_depth, "DepthAnalyzer") == NULL)
            { Shutdown(); return false; }
         m_depth.SetCollector(m_book);
         m_depth.SetDepthLevels(m_cfg.depth_levels);
      }
      if (IsActive(MQT_MODULE_CVD) && SafeAlloc1(m_cvd, "CVD", m_cfg.cvd_lookback) == NULL)
         { Shutdown(); return false; }
      if (IsActive(MQT_MODULE_VPIN))
      {
         if (SafeAlloc(m_vpin, "VPIN") == NULL)
            { Shutdown(); return false; }
         m_vpin.SetBucketCount(m_cfg.vpin_bucket_count);
         m_vpin.InitAdaptive(m_symbol);
         m_vpin.ScaleBucketVolume(m_cfg.bucket_volume_multiplier);
      }
      if (IsActive(MQT_MODULE_KYLE))
      {
         if (SafeAlloc(m_kyle, "KyleLambda") == NULL)
            { Shutdown(); return false; }
         m_kyle.SetWindow(m_cfg.kyle_regression_window);
         m_kyle.SetThrottle(5);
      }
      if (IsActive(MQT_MODULE_AMIHUD) && SafeAlloc(m_amihud, "Amihud") == NULL)
         { Shutdown(); return false; }
      if (IsActive(MQT_MODULE_HASBROUCK))
      {
         if (SafeAlloc(m_hasbrouck, "Hasbrouck") == NULL)
            { Shutdown(); return false; }
         m_hasbrouck.SetThrottle(3);
      }
      if (IsActive(MQT_MODULE_VOLATILITY))
      {
         if (SafeAlloc(m_vol, "Volatility") == NULL)
            { Shutdown(); return false; }
         m_vol.SetSamplingFrequency(1);
      }
      if (IsActive(MQT_MODULE_NOISE) && SafeAlloc(m_noise, "Noise") == NULL)
         { Shutdown(); return false; }
      if (IsActive(MQT_MODULE_VOLATILITY) || IsActive(MQT_MODULE_NOISE))
      {
         if (SafeAlloc(m_sig, "VolSignature") == NULL)
            { Shutdown(); return false; }
         m_sig.SetMaxLag(m_cfg.signature_max_lag);
      }
      if (needs_ticks)
      {
         if (SafeAlloc(m_tick_rule, "TickRule") == NULL ||
             SafeAlloc(m_lee_ready, "LeeReady") == NULL ||
             SafeAlloc(m_classifier, "Classifier") == NULL)
            { Shutdown(); return false; }
      }
      if (IsActive(MQT_MODULE_DURATION))
      {
         if (SafeAlloc(m_duration, "Duration") == NULL ||
             SafeAlloc(m_acd, "ACD") == NULL || SafeAlloc(m_intensity, "Intensity") == NULL)
            { Shutdown(); return false; }
      }
      if (IsActive(MQT_MODULE_BOOK_RESILIENCY))
      {
         if (SafeAlloc(m_resiliency, "Resiliency") == NULL)
            { Shutdown(); return false; }
         m_resiliency.SetBookCollector(m_book);
      }
      if (IsActive(MQT_MODULE_VOLUME_PROFILE))
      {
         if (SafeAlloc(m_vol_profile, "VolProfile") == NULL)
            { Shutdown(); return false; }
         if (!m_vol_profile.InitAuto(m_symbol, m_cfg.volume_profile_bins))
         {
            m_error = MQT_ERR_INIT_FAILED;
            Shutdown();
            return false;
         }
      }
      if (IsActive(MQT_MODULE_INFO_SHARE))
      {
         if (SafeAlloc(m_info_share, "InfoShare") == NULL)
            { Shutdown(); return false; }
         m_info_share.SetLags(m_cfg.hasbrouck_lags);
      }

      bool needs_flow = IsActive(MQT_MODULE_CVD) || IsActive(MQT_MODULE_VPIN) ||
         IsActive(MQT_MODULE_SPREAD_ANALYZER) || IsActive(MQT_MODULE_VOLATILITY);
      if (needs_flow && SafeAlloc(m_flow, "FlowImbalance") == NULL)
         { Shutdown(); return false; }
      if (IsActive(MQT_MODULE_VPIN))
      {
         if (SafeAlloc(m_toxicity, "FlowToxicity") == NULL)
            { Shutdown(); return false; }
         m_toxicity.SetVPIN(m_vpin);
      }
      bool needs_models = needs_flow || IsActive(MQT_MODULE_KYLE) ||
         IsActive(MQT_MODULE_DEPTH_ANALYZER);
      if (needs_models && SafeAlloc(m_regime, "RegimeDetector") == NULL)
         { Shutdown(); return false; }
      if (m_regime != NULL)
      {
         m_regime.SetLookback(m_cfg.regime_lookback);
         m_regime.SetThresholds(m_cfg.impact_spread_threshold,
            m_cfg.impact_spread_threshold * 0.1,
            m_cfg.impact_vol_threshold, m_cfg.impact_vol_threshold * 0.25,
            m_cfg.toxicity_threshold, 0.8);
      }
      if (IsActive(MQT_MODULE_SPREAD_ANALYZER) && IsActive(MQT_MODULE_KYLE))
      {
         if (SafeAlloc(m_mm_model, "MMModel") == NULL)
            { Shutdown(); return false; }
      }
      if (needs_models && SafeAlloc(m_score, "MicroScore") == NULL)
         { Shutdown(); return false; }

      m_run_cvd = (m_cvd != NULL);
      m_run_vpin = (m_vpin != NULL);
      m_run_kyle = (m_kyle != NULL);
      m_run_duration = (m_duration != NULL);
      m_run_vol_profile = (m_vol_profile != NULL);
      m_run_spread = (m_spread != NULL);
      m_tick_counter = 0;
      m_cross_check_throttle = 100;
      m_initialized = true;
      return true;
   }

   /** Release internally-owned modules and reset the coordinator. */
   void Shutdown()
   {
      FreeAll();
      m_run_cvd = false;
      m_run_vpin = false;
      m_run_kyle = false;
      m_run_duration = false;
      m_run_vol_profile = false;
      m_run_spread = false;
   }

   /** Bind collectors before Init; the coordinator never deletes these objects. */
   void SetExternals(CMqtTickCollector *t, CMqtQuoteCollector *q,
                     CMqtTradeCollector *tr, CMqtOrderBookCollector *b)
   {
      if (m_initialized || m_alloc_count > 0)
      {
         m_error = MQT_ERR_INVALID_PARAM;
         return;
      }
      m_external_ticks = t;
      m_external_quotes = q;
      m_external_trades = tr;
      m_external_book = b;
      m_ticks = t;
      m_quotes = q;
      m_trades = tr;
      m_book = b;
   }

   /** Process one terminal tick and dispatch it to all relevant analyzers. */
   bool OnTick(const MqlTick &tick)
   {
      if (!m_initialized)
      {
         m_error = MQT_ERR_NOT_INITIALIZED;
         return false;
      }

      MqtTick classified;
      bool stored = true;
      if (m_ticks != NULL)
      {
         if (m_ticks.IsFull() && !m_ticks.IsAdaptive())
            RecordOverflow(MQT_MODULE_TICK_COLLECTOR);
         stored = m_ticks.Add(tick, classified);
      }
      else
      {
         classified.FromMqlTick(tick);
         if (m_cfg.use_flags_classification && classified.IsBuy())
            classified.direction = MQT_TICK_BUY;
         else if (m_cfg.use_flags_classification && classified.IsSell())
            classified.direction = MQT_TICK_SELL;
         else if (classified.last > m_prev_tick_price)
            classified.direction = MQT_TICK_BUY;
         else if (classified.last < m_prev_tick_price)
            classified.direction = MQT_TICK_SELL;
      }
      if (!stored)
      {
         m_error = MQT_ERR_MEMORY;
         return false;
      }

      if (m_quotes != NULL && classified.HasBidAsk())
      {
         if (m_quotes.IsFull() && !m_quotes.IsAdaptive())
            RecordOverflow(MQT_MODULE_QUOTE_COLLECTOR);
         if (!m_quotes.Add(classified.bid, classified.ask, 0, 0, 0, 0, classified.time_msc))
         {
            m_error = MQT_ERR_MEMORY;
            return false;
         }
      }
      if (m_trades != NULL && classified.HasTrade())
      {
         if (m_trades.IsFull() && !m_trades.IsAdaptive())
            RecordOverflow(MQT_MODULE_TRADE_COLLECTOR);
         if (!m_trades.AddTrade(classified.last, classified.volume, classified.flags,
                                classified.time_msc, classified.volume_real))
         {
            m_error = MQT_ERR_MEMORY;
            return false;
         }
      }

      m_tick_counter++;
      if (m_tick_counter >= m_cross_check_throttle)
      {
         m_tick_counter = 0;
         if (classified.IsCrossed() && m_cfg.log_errors)
            Print("MQT: crossed market on ", m_symbol);
      }

      DispatchTrade(classified);
      if (m_run_spread)
      {
         m_spread.QuotedSpread();
         if (classified.HasTrade())
         {
            m_spread.EffectiveSpread();
            m_spread.RealizedSpread(5);
         }
      }

      m_prev_tick_price = classified.last;
      m_prev_tick_mid = classified.MidPrice();
      return true;
   }

   /** Process a depth-book change notification. */
   bool OnBookEvent(const string &symbol)
   {
      if (!m_initialized || symbol != m_symbol || !m_cfg.enable_book_depth || m_book == NULL)
         return false;
      if (m_overloaded)
      {
         long now_msc = TimeCurrent() * 1000;
         if (now_msc - m_last_warning_msc > 10000)
         {
            m_overloaded = false;
            m_last_warning_msc = now_msc;
         }
         return false;
      }
      if (m_book.IsFull() && !m_book.IsAdaptive())
         RecordOverflow(MQT_MODULE_BOOK_COLLECTOR);
      if (!m_book.Snapshot())
         return false;

      MqtOrderBookSnapshot snap;
      if (!m_book.GetLast(snap))
         return false;
      if (snap.bid_count > 0 && snap.ask_count > 0 && snap.bids[0].price >= snap.asks[0].price)
      {
         if (m_cfg.log_errors)
            Print("MQT: crossed book on ", m_symbol);
         return false;
      }
      if (m_depth != NULL)
         m_depth.DepthImbalance();
      if (m_resiliency != NULL)
         m_resiliency.OnBookSnapshot(snap);
      if (m_quotes != NULL && snap.bid_count > 0 && snap.ask_count > 0)
      {
         if (m_quotes.IsFull() && !m_quotes.IsAdaptive())
            RecordOverflow(MQT_MODULE_QUOTE_COLLECTOR);
         if (!m_quotes.Add(snap.bids[0].price, snap.asks[0].price, 0, 0,
                           snap.bid_depth_total, snap.ask_depth_total, snap.time_msc))
         {
            m_error = MQT_ERR_MEMORY;
            return false;
         }
      }
      return true;
   }

   /** Process an external trade event with integer volume. */
   bool OnTrade(double price, ulong volume, uint flags, long time_msc)
   {
      return ProcessExternalTrade(price, (double)volume, flags, time_msc);
   }

   /** Process an external trade event without truncating fractional volume. */
   bool OnTrade(double price, double volume, uint flags, long time_msc)
   {
      return ProcessExternalTrade(price, volume, flags, time_msc);
   }

   /** Periodic maintenance for estimators that operate on windows. */
   bool OnTimer()
   {
      if (!m_initialized)
         return false;

      if (m_intensity != NULL)
         m_intensity.EstimateIntensity(m_cfg.intensity_interval_sec);
      double prices[];
      if (CopyMidPrices(prices, MathMax(m_cfg.noise_lookback,
                                        m_cfg.signature_max_lag * 2 + 2)))
      {
         if (m_vol != NULL)
            m_vol.ComputeFromPrices(prices, ArraySize(prices));
         if (m_noise != NULL)
            m_noise.EstimateFromPrices(prices, ArraySize(prices));
         if (m_sig != NULL)
            m_sig.Compute(prices, ArraySize(prices));
      }
      return true;
   }

   void SetOverloaded(bool val)
   {
      m_overloaded = val;
      if (val)
         m_last_warning_msc = TimeCurrent() * 1000;
   }

   /** Populate a summary using the current logical window of each collector. */
   bool ComputeStats(MqtMicrostructureStats &stats)
   {
      if (!m_initialized)
      {
         m_error = MQT_ERR_NOT_INITIALIZED;
         return false;
      }

      stats = MqtMicrostructureStats();
      long start = 0;
      long end = 0;
      MqtTick first_tick, last_tick;
      if (m_ticks != NULL && m_ticks.Count() > 0 && m_ticks.GetAt(0, first_tick) && m_ticks.GetLast(last_tick))
      {
         start = first_tick.time_msc;
         end = last_tick.time_msc;
      }
      if (m_quotes != NULL && m_quotes.Count() > 0)
      {
         MqtQuote first_quote, last_quote;
         if (m_quotes.GetAt(0, first_quote) && (start == 0 || first_quote.time_msc < start))
            start = first_quote.time_msc;
         if (m_quotes.GetLast(last_quote) && last_quote.time_msc > end)
            end = last_quote.time_msc;
      }
      if (m_trades != NULL && m_trades.Count() > 0)
      {
         MqtTrade first_trade, last_trade;
         if (m_trades.GetAt(0, first_trade) && (start == 0 || first_trade.time_msc < start))
            start = first_trade.time_msc;
         if (m_trades.GetLast(last_trade) && last_trade.time_msc > end)
            end = last_trade.time_msc;
      }
      if (m_book != NULL && m_book.Count() > 0)
      {
         MqtOrderBookSnapshot first_book, last_book;
         if (m_book.GetAt(0, first_book) && (start == 0 || first_book.time_msc < start))
            start = first_book.time_msc;
         if (m_book.GetLast(last_book) && last_book.time_msc > end)
            end = last_book.time_msc;
      }
      if (end == 0)
         end = TimeCurrent() * 1000;
      stats.time_start_msc = start;
      stats.time_end_msc = end;
      if (m_ticks != NULL) stats.tick_count = m_ticks.Count();
      if (m_trades != NULL) stats.trade_count = m_trades.Count();
      if (m_quotes != NULL) stats.quote_count = m_quotes.Count();

      if (m_spread != NULL)
      {
         stats.avg_spread = m_spread.AverageQuotedSpread(m_cfg.spread_lookback);
         stats.avg_effective_spread = m_spread.AverageEffectiveSpread(m_cfg.spread_lookback);
         stats.avg_realized_spread = m_spread.AverageRealizedSpread(m_cfg.spread_lookback);
      }
      if (m_cvd != NULL)
      {
         stats.net_order_flow = m_cvd.Delta(m_cfg.cvd_lookback);
      }
      if (m_trades != NULL && m_trades.Count() > 0)
      {
         int n = MathMin(m_cfg.cvd_lookback, m_trades.Count());
         for (int i = 0; i < n; i++)
         {
            MqtTrade trade;
            if (m_trades.GetAt(m_trades.Count() - n + i, trade))
               stats.total_volume += trade.TradeVolume();
         }
      }
      else if (m_ticks != NULL && m_ticks.Count() > 0)
      {
         int n = MathMin(m_cfg.cvd_lookback, m_ticks.Count());
         for (int i = 0; i < n; i++)
         {
            MqtTick tick;
            if (m_ticks.GetAt(m_ticks.Count() - n + i, tick) && tick.HasTrade())
               stats.total_volume += tick.TradeVolume();
         }
      }
      if (m_vol != NULL)
         stats.realized_volatility = m_vol.Average(m_cfg.volatility_lookback);
      if (m_kyle != NULL)
         stats.kyle_lambda = m_kyle.AverageLambda(m_cfg.kyle_regression_window);
      if (m_amihud != NULL)
         stats.amihud_illiquidity = m_amihud.AverageIlliquidity(m_cfg.spread_lookback);
      if (m_depth != NULL)
      {
         m_depth.AverageDepth(m_cfg.spread_lookback);
         stats.avg_bid_depth = m_depth.AverageBidDepth();
         stats.avg_ask_depth = m_depth.AverageAskDepth();
      }
      if (m_vpin != NULL)
         stats.vpin = m_vpin.CurrentVPIN();
      if (m_duration != NULL)
         stats.trade_intensity = m_duration.TradeIntensity(m_cfg.duration_lookback);
      if (m_resiliency != NULL)
         stats.book_resiliency = m_resiliency.AverageResiliency(20);
      if (m_info_share != NULL)
         stats.info_share = m_info_share.InformationShare();
      if (m_vol_profile != NULL)
         stats.volume_profile_entropy = m_vol_profile.Entropy();

      if (m_mm_model != NULL)
         m_mm_model.DecomposeSpread(m_spread, m_kyle, m_cfg.spread_lookback);
      if (m_score != NULL)
         m_score.Compute(m_spread, m_depth, m_flow, m_kyle, m_vol, m_duration);
      if (m_regime != NULL)
         m_regime.Detect(m_spread, m_vol, m_vpin, m_cvd, m_flow);
      return true;
   }

   CMqtTickCollector         *Ticks() { return m_ticks; }
   CMqtQuoteCollector        *Quotes() { return m_quotes; }
   CMqtTradeCollector        *Trades() { return m_trades; }
   CMqtOrderBookCollector    *Book() { return m_book; }
   CMqtSpreadAnalyzer        *Spread() { return m_spread; }
   CMqtDepthAnalyzer          *Depth() { return m_depth; }
   CMqtCumulativeVolumeDelta  *CVD() { return m_cvd; }
   CMqtOrderFlowImbalance     *Flow() { return m_flow; }
   CMqtVPIN                   *VPIN() { return m_vpin; }
   CMqtFlowToxicity           *Toxicity() { return m_toxicity; }
   CMqtKyleLambda             *Kyle() { return m_kyle; }
   CMqtAmihudIlliquidity      *Amihud() { return m_amihud; }
   CMqtHasbrouckImpact        *Hasbrouck() { return m_hasbrouck; }
   CMqtRealizedVolatility     *Vol() { return m_vol; }
   CMqtMicrostructureNoise    *Noise() { return m_noise; }
   CMqtVolatilitySignature    *Signature() { return m_sig; }
   CMqtTickRule               *TickRule() { return m_tick_rule; }
   CMqtLeeReady               *LeeReady() { return m_lee_ready; }
   CMqtBatchClassifier        *Classifier() { return m_classifier; }
   CMqtTradeDuration          *Duration() { return m_duration; }
   CMqtACDModel               *ACD() { return m_acd; }
   CMqtIntensityEstimator     *Intensity() { return m_intensity; }
   CMqtRegimeDetector         *Regime() { return m_regime; }
   CMqtMarketMakerModel       *MMModel() { return m_mm_model; }
   CMqtMicrostructureScore    *Score() { return m_score; }
   CMqtBookResiliency          *Resiliency() { return m_resiliency; }
   CMqtVolumeProfile           *VolProfile() { return m_vol_profile; }
   CMqtHasbrouckInfoShare      *InfoShare() { return m_info_share; }
};

#endif
