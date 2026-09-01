# Architecture

This document describes the design, data flow, and component relationships of the MQT market microstructure analysis library.

---

## Overview

MQT is an **event-driven, modular** library organised as a pipeline:

```
Market Data (ticks, quotes, DOM)
        │
        ▼
  ┌─ Collectors ──┐    Circular buffers, flag-based classification
        │
        ▼
  ┌─ Analyzers ───┐    Liquidity, Order Flow, Impact, Volatility, etc.
        │
        ▼
  ┌─ Models ──────┐    Composite scores, regime detection, spread decomposition
        │
        ▼
  ┌─ Coordinator ─┐    Event routing, lifecycle, serialization
```

Modules are selected via the `active_modules` bitmask in `MqtConfig`.  The
coordinator automatically creates collector dependencies required by selected
analyzers.  DOM collection is additionally gated by `enable_book_depth` so a
configuration cannot subscribe to MarketBook accidentally.

---

## Data Flow

```mermaid
flowchart TB
    subgraph Input["Market Data Sources"]
        TICK[MqlTick from OnTick]
        DOM[MqlBookInfo from OnBookEvent]
        RATES[MqlRates from CopyRates]
    end

    subgraph Collectors["Collectors Layer"]
        TC[CMqtTickCollector]
        QC[CMqtQuoteCollector]
        TRC[CMqtTradeCollector]
        BC[CMqtOrderBookCollector]
    end

    subgraph Analyzers["Analyzers Layer"]
        SA[CMqtSpreadAnalyzer]
        DA[CMqtDepthAnalyzer]
        CVD[CMqtCumulativeVolumeDelta]
        V[CMqtVPIN]
        OFI[CMqtOrderFlowImbalance]
        NOISE[CMqtMicrostructureNoise]
        SIG[CMqtVolatilitySignature]
        KL[CMqtKyleLambda]
        RV[CMqtRealizedVolatility]
        TD[CMqtTradeDuration]
        VP[CMqtVolumeProfile]
    end

    subgraph Models["Advanced Models"]
        MM[CMqtMarketMakerModel]
        MS[CMqtMicrostructureScore]
        RD[CMqtRegimeDetector]
        BR[CMqtBookResiliency]
        IS[CMqtHasbrouckInfoShare]
        LS[CMqtLiquiditySurface]
    end

    subgraph Infrastructure["Infrastructure"]
        EC[CMqtEventCoordinator]
        SER[CMqtFileSerializer]
        HP[CMqtHistoryPlayer]
    end

    TICK --> TC
    TICK --> TRC
    DOM --> BC

    TC --> SA
    TC --> CVD
    TC --> V
    TC --> KL

    TC --> TD
    TC --> VP
    TC --> OFI

    BC --> DA
    BC --> BR

    SA --> MM
    SA --> MS
    SA --> RD
    KL --> MS
    KL --> RD
    RV --> RD
    V --> RD
    CVD --> RD

    EC --> TC
    EC --> SA
    EC --> TRC
    EC --> CVD
    EC --> V
    EC --> OFI
    EC --> KL
    EC --> NOISE
    EC --> SIG
    EC --> MM
    EC --> MS
    EC --> RD
    EC --> SER
    EC --> HP
    EC -. OnTimer .-> RV
    EC -. OnTimer .-> NOISE
    EC -. OnTimer .-> SIG
```

---

## Event-Driven Design

The `CMqtEventCoordinator` is the central hub. It owns (or is given) pointers to all modules and routes MQL5 events:

```mermaid
sequenceDiagram
    participant EA as Expert Advisor
    participant EC as CMqtEventCoordinator
    participant TC as CMqtTickCollector
    participant SA as CMqtSpreadAnalyzer
    participant KL as CMqtKyleLambda
    participant CVD as CMqtCumulativeVolumeDelta
    participant V as CMqtVPIN
    participant TD as CMqtTradeDuration
    participant MS as CMqtMicrostructureScore

    EA->>EC: OnInit(config)
    EC->>TC: Init(symbol)
    EC->>SA: SetCollector(TC)
    EC->>KL: SetWindow(50)
    EC-->>EA: true

    loop Every Tick
        EA->>EC: OnTick(mqlTick)
        EC->>TC: Add(mqlTick)
        EC->>SA: Quoted/Effective/Realized spread
        EC->>KL: AddFromTick(mqtTick)
        EC->>CVD: AddVolume(...)
        EC->>V: AddTradeVolume(...)
        EC->>TD: AddTrade(time_msc)
    end

    loop On Demand
        EA->>EC: ComputeStats(stats)
        EC->>SA: AverageQuotedSpread()
        EC->>KL: AverageLambda()
        EC->>MS: Compute(...)
        MS->>MS: TotalScore()
        EC-->>EA: stats
    end
```

---

## Circular Buffer Design

Every collector uses a circular buffer.  Fixed-capacity eviction is the
default; setting `adaptive_buffers = true` grows a collector when it fills.
Growth copies the logical oldest-to-newest sequence into the expanded buffer.

```mermaid
flowchart LR
    subgraph Buffer["Circular Buffer (capacity N)"]
        H[head → oldest]
        T[tail → next write]
        E1[...]
        E2[...]
        E3[...]
    end

    H --> E1
    T --> E2
```

Key properties:

| Property | Behaviour |
|----------|-----------|
| **Push** `Add()` | Writes at `tail`, advances `tail = (tail+1) % N`. If `count == N`, advances `head` (drops oldest). |
| **Read** `GetAt(i)` | Returns element at `(head + i) % N` for `0 <= i < count`. |
| **Eviction** | With adaptive mode off, the oldest item is evicted and the coordinator increments `DroppedCount()` and invokes `MqtOverflowCallback` if configured. Direct collector use has no coordinator callback. |
| **Count** | `Count()` returns the number of valid elements (`0..Capacity()`). |
| **Capacity** | `Capacity()` reports the configured capacity or the current grown capacity. |

## Lifecycle and ownership

`Init()` validates the complete configuration before allocating modules.  A
second `Init()` safely shuts down internally-owned modules first.  Call
`SetExternals()` before `Init()` when supplying collectors owned by the caller;
their buffered data is preserved and their objects are never deleted by the
coordinator.  An externally supplied book collector is also expected to own
its existing `MarketBookAdd()` subscription.  `Shutdown()` deletes only
internally-created modules and releases internally-created DOM subscriptions.

---

## Module Dependency Graph

```mermaid
flowchart LR
    TC[CMqtTickCollector]
    SA[CMqtSpreadAnalyzer]
    DA[CMqtDepthAnalyzer]
    CVD[CMqtCumulativeVolumeDelta]
    V[CMqtVPIN]
    KL[CMqtKyleLambda]
    RV[CMqtRealizedVolatility]
    TD[CMqtTradeDuration]
    MM[CMqtMarketMakerModel]
    RD[CMqtRegimeDetector]
    MS[CMqtMicrostructureScore]
    BR[CMqtBookResiliency]
    VP[CMqtVolumeProfile]
    IS[CMqtHasbrouckInfoShare]

    SA --> MM
    SA --> MS
    SA --> RD
    DA --> MS
    CVD --> MS
    V --> RD
    V --> MS
    KL --> MM
    KL --> MS
    RV --> RD
    RV --> MS
    TD --> MS
    BR --> MS
    IS --> MS
    VP --> MS
```

Dependencies flow **upward**: Collectors have no dependencies on analyzers. Analyzers depend only on collector data (or on other analyzers for composite models). The `CMqtEventCoordinator` wires everything together and has visibility of all modules.

---

## Configuration System

`MqtConfig` uses a flat struct with safe defaults. Two preset methods override groups of fields:

```mermaid
flowchart TB
    MC[MqtConfig]
    MC --> D[Default: medium-frequency analysis]
    MC --> HF[SetHighFreq: large buffer, short windows]
    MC --> AN[SetAnalysis: small buffer, long windows]

    D --> DB[tick_buffer: 10K, kyle_window: 50, vol_lookback: 100]
    HF --> HB[tick_buffer: 50K, kyle_window: 20, vol_lookback: 50]
    AN --> AB[tick_buffer: 10K, kyle_window: 100, vol_lookback: 200]
```

Module selection:
```mermaid
flowchart LR
    CFG[MqtConfig.active_modules]
    CFG --> FLAGS["MQT_MODULE_TICK_COLLECTOR | MQT_MODULE_KYLE | ..."]

    FLAGS --> AND{bitwise AND}
    AND -->|nonzero| INIT[Module initialised]
    AND -->|zero| SKIP[Module skipped]
```

---

## Serialization Format

Binary files use a simple header + payload format:

```
┌──────────────────────────────┐
│  Magic: 0x4D535400 (4 bytes) │
│  Version: 1 (4 bytes)        │
├──────────────────────────────┤
│  Stats or Snapshot payload   │
│  (variable length)           │
└──────────────────────────────┘
```

All `time_msc` fields use 8-byte writes (`FileWriteLong`/`FileReadLong`).
Floating-point volume and analytical values use `FileWriteDouble`; the
serializer validates the fixed 148-byte stats payload and the declared book
level counts before reading or writing.
