# MQT Market Microstructure Analysis

MQT is a header-only market-microstructure library for MetaTrader 5 and MQL5.
It turns the platform’s tick, quote, trade, and Depth of Market callbacks into
stateful measurements that an Expert Advisor, script, backtest, or research
tool can consume.

The library is designed for people who need to answer questions such as:

- How wide is the quoted spread, and how much of it is actually paid by trades?
- Which side appears to initiate the observed flow?
- How much buy or sell pressure is being retained in the current window?
- Is displayed liquidity deep enough for a requested order size?
- How much short-horizon price movement is associated with signed volume?
- Is the current market quiet, normal, stressed, or unusually dislocated?
- Can the same observations be replayed, summarized, and persisted safely?

MQT provides measurements and model inputs. It does not guarantee execution,
predict returns, identify informed traders with certainty, or remove the need
for broker-specific calibration.

## What the library provides

| Area | Main types | Purpose |
|---|---|---|
| Collection | `CMqtTickCollector`, `CMqtQuoteCollector`, `CMqtTradeCollector`, `CMqtOrderBookCollector` | Retain ordered windows of market observations in circular buffers |
| Classification | `CMqtTickRule`, `CMqtLeeReady`, `CMqtQuoteClassification`, `CMqtAggressorDetection`, `CMqtBatchClassifier` | Infer buy/sell initiation while preserving unknown or neutral cases |
| Liquidity | `CMqtSpreadAnalyzer`, `CMqtDepthAnalyzer`, `CMqtCompositeLiquidity` | Measure quoted/effective/realized spreads, depth, executable prices, and liquidity scores |
| Order flow | `CMqtCumulativeVolumeDelta`, `CMqtOrderFlowImbalance`, `CMqtVPIN`, `CMqtFlowToxicity` | Measure signed flow, imbalance, volume-synchronized toxicity, and pressure regimes |
| Price impact | `CMqtKyleLambda`, `CMqtAmihudIlliquidity`, `CMqtHasbrouckImpact`, `CMqtAlmgrenChriss` | Estimate flow/return relationships and model execution impact |
| Volatility | `CMqtRealizedVolatility`, `CMqtMicrostructureNoise`, `CMqtVolatilitySignature` | Estimate realized volatility, noise variance, signal-to-noise, and sampling effects |
| Duration | `CMqtTradeDuration`, `CMqtACDModel`, `CMqtIntensityEstimator`, `CMqtDiurnalAdjustment` | Analyze time between trades and trading intensity |
| Derived models | `CMqtMarketMakerModel`, `CMqtMicrostructureScore`, `CMqtRegimeDetector`, `CMqtLiquiditySurface` | Combine measurements into bounded proxies and classifications |
| Book behavior | `CMqtBookResiliency` | Measure displayed-depth recovery after trades |
| Volume distribution | `CMqtVolumeProfile` | Calculate price-bin volume, POC, value area, entropy, VWAP, and skew |
| Information share | `CMqtHasbrouckInfoShare` | Estimate a trade-sign, single-price permanent-impact share approximation |
| Infrastructure | `CMqtEventCoordinator`, `CMqtFileSerializer`, `CMqtHistoryPlayer`, `CMqtTickAggregator` | Wire events, persist results, replay history, and build time bars |

## Design at a glance

The public entry point is the umbrella include:

```mql5
#include <Microstructure.mqh>
```

The normal runtime path is:

1. Create and configure `MqtConfig`.
2. Initialize one `CMqtEventCoordinator`.
3. Forward `OnTick`, `OnBookEvent`, and optional external `OnTrade` events.
4. Schedule `OnTimer` when windowed maintenance is needed.
5. Read module accessors or call `ComputeStats`.
6. Kill the timer and call `Shutdown` during deinitialization.

The coordinator is the composition root. It validates configuration, creates
selected analyzers and the collectors they require, wires non-owning module
relationships, and routes platform callbacks. The individual analyzers remain
usable without the coordinator for focused research or tests.

## Quick start

The following is a complete minimal Expert Advisor skeleton. It uses all module
flags for demonstration; production EAs should select only the analyses they
need and should enable DOM only when the broker and symbol support it.

```mql5
#include <Microstructure.mqh>

CMqtEventCoordinator g_microstructure;

int OnInit()
{
   MqtConfig cfg;
   cfg.symbol = _Symbol;
   cfg.SetHighFreq(50000);
   cfg.active_modules = MQT_MODULE_ALL;

   // DOM is optional and broker/symbol dependent.
   // cfg.enable_book_depth = true;

   if (!g_microstructure.Init(cfg))
   {
      Print("MQT initialization failed: ", g_microstructure.LastError());
      return INIT_FAILED;
   }

   // OnTimer is not scheduled by the coordinator itself.
   if (!EventSetTimer(cfg.intensity_interval_sec))
   {
      g_microstructure.Shutdown();
      return INIT_FAILED;
   }

   return INIT_SUCCEEDED;
}

void OnTick()
{
   MqlTick tick;
   if (!SymbolInfoTick(_Symbol, tick))
      return;

   if (!g_microstructure.OnTick(tick))
      Print("MQT tick rejected: ", g_microstructure.LastError());
}

void OnBookEvent(const string &symbol)
{
   if (!g_microstructure.OnBookEvent(symbol))
      Print("MQT book event unavailable or rejected: ",
            g_microstructure.LastError());
}

void OnTimer()
{
   g_microstructure.OnTimer();
}

void OnDeinit(const int reason)
{
   MqtMicrostructureStats stats;
   if (g_microstructure.ComputeStats(stats))
      Print(stats.ToString());

   EventKillTimer();
   g_microstructure.Shutdown();
}
```

Important details in this example:

- `SymbolInfoTick` is used to obtain the current `MqlTick`; use the platform’s
  tick lookup API rather than relying on undocumented global state.
- `OnBookEvent` uses the platform-compatible `const string &` signature.
- `EventSetTimer` must be called by the EA if `OnTimer` maintenance is wanted.
- `EventKillTimer` must run before `Shutdown`.
- `Shutdown` is safe to call on a failed or already-shutdown coordinator.
- Every boolean returned by initialization and event methods is meaningful;
  inspect `LastError()` when an operation fails.

## Configuration

`MqtConfig` is the policy object shared by the coordinator and its modules.
Construct it first, apply a preset if useful, make explicit overrides, and let
`Init` perform final validation.

### Presets

```mql5
MqtConfig high_frequency;
high_frequency.symbol = _Symbol;
high_frequency.SetHighFreq(50000);

MqtConfig research;
research.symbol = _Symbol;
research.SetAnalysis(10000);
```

`SetHighFreq` applies its capacity argument to tick, quote, and trade
collectors, uses shorter impact/volatility windows, uses fewer Hasbrouck lags,
and tightens stress/toxicity thresholds. `SetAnalysis` uses longer statistical
windows and more lags. Neither preset changes `active_modules` or enables DOM.

### Important configuration fields

| Field | Meaning and maintenance rule |
|---|---|
| `symbol` | Symbol used for terminal history, quotes, and DOM. It must be nonempty and should match the EA’s event source. |
| `tick_buffer_size` | Retained tick capacity. |
| `quote_buffer_size` | Retained quote capacity. |
| `trade_buffer_size` | Retained explicit/trade-bearing trade capacity. |
| `book_snapshot_count` | Retained DOM snapshot capacity. |
| `kyle_regression_window` | Signed-volume/return OLS window; must be at least 3 in configuration and is clamped to at least 10 by the Kyle model. |
| `vpin_bucket_count` | Number of completed volume buckets used by VPIN; valid configuration values are at least 2. |
| `volatility_lookback` | Number of realized-volatility estimates used in summary statistics. |
| `spread_lookback` | Lookback for spread, depth, and related summary values. |
| `depth_levels` | Number of sorted book levels used by depth calculations; maximum is `MQT_MAX_BOOK_DEPTH`. |
| `duration_lookback` | Duration/intensity summary window. |
| `cvd_lookback` | Signed-flow and total-volume summary window. |
| `noise_lookback` | Tick midpoint window used by noise maintenance; it must provide enough observations for the estimator. |
| `hasbrouck_lags` | Lag count for the trade-sign impact approximation; valid values are 2 through 50. |
| `signature_max_lag` | Maximum volatility-signature lag; it cannot exceed `MQT_SIGNATURE_LAGS`. |
| `intensity_interval_sec` | Timer interval used to finalize intensity measurements; it must be positive. |
| `regime_lookback` | Lookback used by spread/volatility/flow regime tests. |
| `volume_profile_bins` | Number of price bins; it must be at least 2. |
| `bucket_volume_multiplier` | Positive scale applied to the active VPIN bucket volume. |
| `use_flags_classification` | Whether exchange/platform buy/sell flags take precedence in tick classification. |
| `enable_book_depth` | Whether coordinator-owned DOM subscription and book routing are enabled. |
| `adaptive_buffers` | Whether collectors grow when full instead of immediately evicting their oldest item. |
| `log_errors` | Whether selected failures and crossed-market diagnostics are printed. |
| `active_modules` | Bitmask of `MQT_MODULE_*` values selecting analyses and dependencies. |

`MqtConfig::Validate()` rejects empty symbols, disabled module masks, invalid
capacities, invalid lookbacks, unsupported depth/lag limits, nonpositive scale
values, and negative thresholds. Treat a failed `Init` as a configuration or resource
failure; do not start forwarding events to a partially initialized object.

## Selecting modules

Module flags are combined with bitwise OR:

```mql5
cfg.active_modules = MQT_MODULE_TICK_COLLECTOR |
                     MQT_MODULE_SPREAD_ANALYZER |
                     MQT_MODULE_CVD |
                     MQT_MODULE_VOLATILITY;
```

The coordinator creates required collector dependencies automatically. For
example, spread, CVD, volatility, impact, duration, profile, and information
share analyses require tick observations and therefore receive a tick
collector even when `MQT_MODULE_TICK_COLLECTOR` was not explicitly listed.
DOM-dependent modules require both their module flag and
`cfg.enable_book_depth = true`.

Available module flags are:

| Flag | Selects |
|---|---|
| `MQT_MODULE_TICK_COLLECTOR` | Tick retention |
| `MQT_MODULE_QUOTE_COLLECTOR` | Quote retention |
| `MQT_MODULE_TRADE_COLLECTOR` | Explicit trade retention |
| `MQT_MODULE_BOOK_COLLECTOR` | DOM snapshot retention |
| `MQT_MODULE_SPREAD_ANALYZER` | Quoted/effective/realized spread analysis |
| `MQT_MODULE_DEPTH_ANALYZER` | DOM depth and executable-price analysis |
| `MQT_MODULE_CVD` | Cumulative volume delta |
| `MQT_MODULE_VPIN` | Volume-synchronized flow toxicity |
| `MQT_MODULE_KYLE` | Kyle-style signed-flow impact |
| `MQT_MODULE_AMIHUD` | Amihud illiquidity observations |
| `MQT_MODULE_HASBROUCK` | Lagged sign-impact approximation |
| `MQT_MODULE_VOLATILITY` | Realized-volatility estimates |
| `MQT_MODULE_NOISE` | Microstructure-noise estimates |
| `MQT_MODULE_DURATION` | Trade-duration and intensity analysis |
| `MQT_MODULE_BOOK_RESILIENCY` | Post-trade book recovery |
| `MQT_MODULE_VOLUME_PROFILE` | Price/volume distribution |
| `MQT_MODULE_INFO_SHARE` | Trade-sign information-share approximation |
| `MQT_MODULE_ALL` | All defined module bits |

Use the smallest useful selection in a latency-sensitive EA. Selecting a
module may also allocate supporting classifiers, flow accumulators, regime
logic, or score logic because those are dependencies of the selected path.

## Data semantics that must not be changed casually

### Time

Event and record timestamps use milliseconds in `long` fields named
`time_msc`. Duration analysis converts millisecond gaps to seconds. Do not
silently replace these fields with `datetime` seconds or mix units in a new
module.

### Volume

The library uses `volume_real` whenever it is positive and falls back to the
integer `volume` field otherwise. This policy is centralized in:

- `MqtTick::TradeVolume()`;
- `MqtTrade::TradeVolume()`; and
- `MqtOrderBookLevel::EffectiveVolume()`.

Preserve the real-volume value when moving data between collectors or models.
Use integer overloads only when the source genuinely has integer volume or
when preserving an existing compatibility API.

### Direction

`ENUM_MQT_TICK_DIRECTION` describes a tick-implied buy, sell, or unknown side.
`ENUM_MQT_TRADE_DIRECTION` describes an aggressor buy, sell, or neutral trade.
Unknown/neutral is valid information. Do not convert an ambiguous observation
to buy or sell merely to avoid a missing value.

### Quotes and books

Valid quotes require positive bid/ask values with `ask > bid`. Crossed or
invalid quotes are not usable for spread calculations. A book snapshot is
sorted so bids descend and asks ascend; index zero is the best level. Depth
uses effective volume, and a requested weighted-average execution price is
zero when the available levels cannot fully satisfy the requested notional.

Depth of Market is an external terminal resource. Coordinator-owned book
collectors subscribe during `Init` and release the subscription during
`Shutdown`; a broker or symbol that does not provide DOM can make initialization
fail with `MQT_ERR_MARKET_BOOK_UNAVAIL`.

## Understanding the main measurements

The library intentionally exposes both raw observations and derived values.
The following distinctions matter when interpreting output:

- Quoted spread is the displayed bid/ask distance normalized by midpoint.
- Effective spread estimates the distance paid by a known-direction trade.
- Realized spread compares the observed execution with a later retained
  midpoint. The coordinator currently uses a five-tick hold; the standalone
  spread analyzer accepts an explicit hold value.
- CVD is signed volume over the retained window, not necessarily lifetime flow;
  old entries are removed when its ring is full.
- OFI observations are normalized buy/sell imbalances. The coordinator feeds
  one observation for each known-direction trade unless a caller uses the
  class directly with actual bars.
- VPIN is a volume-time imbalance proxy. Unknown direction is split 50/50, and
  a trade crossing a bucket boundary is proportionally divided.
- Kyle and Hasbrouck-style values are fitted relationships, not causal proof.
- The coordinator’s Amihud path is a tick-to-tick proxy; the standalone
  `CMqtAmihudIlliquidity` class remains bar-oriented.
- `CMqtHasbrouckInfoShare` is a single-price trade-sign approximation, not a
  full multi-price vector error-correction information-share implementation.
- Regime and composite-score outputs use fixed heuristic scales and should be
  calibrated for the symbol, venue, and volume convention.

Before using a zero-valued result, check the relevant `Count()`, `HasData()`,
or `IsComputed()` method. In this library, zero can mean a genuine zero, an
empty window, invalid input, unavailable terminal data, or an estimator that
has not reached its minimum sample size.

## Collector ownership and lifecycle

The coordinator owns modules it allocates internally. `SetExternals` binds
caller-owned tick, quote, trade, and book collectors before `Init`; those
objects remain the caller’s responsibility and are never deleted by the
coordinator. Accessors such as `Ticks()`, `VPIN()`, and `Vol()` return borrowed
pointers. Keep the underlying coordinator and external collectors alive for
the entire period in which those pointers are used.

Fixed-mode collectors overwrite their oldest entry when full. Set
`cfg.adaptive_buffers = true` to enable capacity growth. In fixed mode, the
coordinator increments `DroppedCount()` and invokes the optional
`MqtOverflowCallback` when a full collector is about to evict. Adaptive growth
can still fail because of memory or its hard growth limit; always check event
returns.

## External trades

Use `OnTrade` when a data source supplies a trade independently of a tick:

```mql5
// The double overload preserves fractional volume.
if (!g_microstructure.OnTrade(price, volume_real, flags, time_msc))
   Print("MQT external trade rejected: ", g_microstructure.LastError());
```

The legacy `ulong` overload remains available. Do not feed the same execution
once through `OnTrade` and again as a trade-bearing `OnTick`, or it will be
counted twice by downstream modules.

## Persistence and replay

`CMqtFileSerializer` writes a versioned binary header containing
`MQT_FILE_MAGIC` and `MQT_FILE_VERSION`. A stats record is 148 bytes after
the header. A snapshot record has a 32-byte header plus 24 bytes for each
serialized bid or ask level. Reads validate the header, counts, and remaining
file bytes before populating fixed arrays.

Typical usage is:

```mql5
CMqtFileSerializer serializer;
MqtMicrostructureStats stats;

if (g_microstructure.ComputeStats(stats) &&
    serializer.OpenWrite("mqt_stats.bin"))
{
   if (!serializer.WriteStats(stats))
      Print("MQT write failed: ", serializer.LastError());
   serializer.Close();
}
```

For history, `CMqtHistoryPlayer::LoadRange` or `LoadCount` loads terminal
ticks, `NextTick` advances in order, and `FeedCollector`/`FeedTradeCollector`
stop or report when collector insertion fails. A common research loop is:

```mql5
CMqtHistoryPlayer history;
CMqtEventCoordinator replay;

MqtConfig cfg;
cfg.symbol = _Symbol;
cfg.SetAnalysis(10000);
if (replay.Init(cfg) && history.LoadRange(_Symbol, from, to))
{
   MqlTick tick;
   while (history.NextTick(tick))
      replay.OnTick(tick);

   MqtMicrostructureStats result;
   replay.ComputeStats(result);
   replay.Shutdown();
}
```

`CMqtTickAggregator` is for bar-oriented studies. It uses a minimum interval
of 1,000 milliseconds, rejects out-of-order ticks, retains real volume when
available, and exposes finalized bars; an in-progress bar becomes visible only
after a later tick crosses its interval.

## Requirements and platform behavior

- MetaTrader 5 with an MQL5 compiler. The source has been checked with native
  MetaEditor and is intended for current MT5 builds; verify the exact build
  used by your deployment.
- Tick history for `CopyTicksRange`/`CopyTicks` when using replay or adaptive
  calibration.
- Broker/symbol support for Depth of Market when `enable_book_depth` is true.
- A timer configured by the EA when `OnTimer` maintenance is required.

Terminal history, real-volume availability, DOM behavior, quote conventions,
and tester event ordering vary by symbol and broker. Validate these assumptions
on the actual deployment environment before using model output in execution or
risk decisions.

## Verification

The repository includes `test_compile.mq5`, a native MetaEditor compilation
harness. It includes the umbrella header, enables all modules, initializes the
coordinator, installs the timer, forwards current ticks, computes a final
stats record, kills the timer, and shuts down.

The compile gate is strict: MetaEditor must report:

```text
Result: 0 errors, 0 warnings
```

Compilation verifies source inclusion and API compatibility. It does not prove
that a broker provides DOM, that history is available, or that numerical
outputs are calibrated. Runtime validation should cover fixed/adaptive buffer
behavior, unknown directions, fractional volumes, crossed quotes/books,
serialization round trips and truncation, failed DOM subscription, replay
ordering, and repeated initialization/shutdown.

## Documentation and contribution

- [API reference](docs/API.md) — public types, methods, fields, and error codes.
- [Architecture notes](docs/ARCHITECTURE.md) — ownership, data flow, lifecycle,
  persistence, and Mermaid diagrams.
- [Microstructure concepts](docs/MICROSTRUCTURE.md) — domain definitions and
  interpretation guidance.
- [UML and sequence diagrams](docs/UML.md) — structural and callback views.
- [Contributing guide](docs/CONTRIBUTING.md) — exhaustive implementation,
  compatibility, testing, review, and documentation guidance.

Please read the contributing guide before changing public headers. In
particular, preserve units, unknown-data semantics, ownership boundaries,
serialization compatibility, and the coordinator’s callback lifecycle.

## License

MIT. See [LICENSE](LICENSE).
