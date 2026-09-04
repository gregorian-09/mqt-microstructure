# Contributing to MQT

Thank you for contributing to MQT. This guide is written for someone who may
be new to the repository, MQL5, or market-microstructure analysis. It explains
how to understand the system before changing it, how to preserve its contracts,
how to validate changes in MetaEditor, and how to prepare a reviewable pull
request.

The repository is a header-only MQL5 library. The implementation is the
authority for behavior. The README, API reference, architecture notes, domain
guide, UML diagrams, and this guide must describe that implementation accurately,
but they must not be used to justify behavior that the source does not provide.

## The contribution standard

A good contribution is:

1. **Source-grounded.** It explains and implements behavior visible in the
   actual headers and verified with the available MQL5 compiler/runtime.
2. **Narrowly scoped.** It solves one coherent problem and avoids unrelated
   formatting, renaming, or speculative refactoring.
3. **Compatible.** It preserves existing public names, signatures, enum values,
   configuration fields, serialized meanings, and documented lifecycle rules
   unless a breaking change has been explicitly approved.
4. **Defensive.** It validates prices, volumes, timestamps, array counts,
   denominators, pointers, and external terminal resources before using them.
5. **Observable.** It returns meaningful booleans/error codes and does not
   silently turn missing or ambiguous market data into a directional signal.
6. **Documented.** It updates the relevant source comments and user-facing
   documentation in the same change.
7. **Verified.** It passes the native MetaEditor compile gate with zero errors
   and zero warnings, plus focused checks for the behavior that changed.

Do not optimize for the smallest diff if the result leaves a new public contract
unexplained. Do optimize for the smallest coherent design change.

## Start here: understand the system boundary

Before editing, establish what kind of change you are making:

| Change | Primary surface | Questions to answer first |
|---|---|---|
| New or changed observation type | <code>DataTypes.mqh</code> | What are the units, valid states, precision, defaults, and ownership rules? |
| New configuration | <code>Config.mqh</code> | What is the default, valid range, interaction with presets, and initialization behavior? |
| New collector behavior | <code>Collectors.mqh</code> | What is retained, what happens at capacity, and how are errors reported? |
| New analysis | New or existing domain header | What inputs are required, what is the minimum sample, and what does zero mean? |
| New event route | <code>EventCoordinator.mqh</code> | Which callback owns the observation, which dependencies are needed, and can the event be duplicated? |
| New serialized field | <code>Serialization.mqh</code> and data types | Is the binary format still compatible, or does a version/migration path need to change? |
| New public method/flag | Header, API docs, examples | Do existing callers still compile and receive the old behavior? |
| Documentation-only correction | README/docs | Does the new statement match the implementation and a real usage path? |

The most important runtime boundary is the coordinator:

~~~text
MqtConfig
    -> CMqtEventCoordinator::Init
        -> selected collectors and analyzers
            -> OnTick / OnBookEvent / OnTrade / OnTimer
                -> module state and rolling observations
                    -> ComputeStats / module accessors / serialization
                        -> Shutdown
~~~

The coordinator is an orchestration boundary, not the right place for a new
formula. Put domain mathematics in the relevant analyzer, then add only the
allocation, event feeding, accessor, statistics, and documentation wiring
needed to expose it.

## Before making a change

### Inspect the current state

Start with the worktree and source inventory:

~~~bash
git status --short --branch
git log -5 --oneline --decorate
rg --files | sort
rg -n "class |struct |enum |#define MQT_|OnTick|OnBookEvent|OnTrade|OnTimer|ComputeStats|Shutdown" \
  include docs README.md test_compile.mq5
~~~

Read the implementation before reading or editing the prose that describes it.
For a change touching a module, trace:

1. its data types and constants;
2. its constructor and reset state;
3. each public method and its preconditions;
4. every caller and downstream consumer;
5. allocation and cleanup paths;
6. persistence or platform calls;
7. the compile harness and any focused runtime check available.

Do not assume a class is active because it exists. <code>active_modules</code>
controls selected analysis, and the coordinator may allocate a dependency because
another selected module needs it.

### Preserve existing work

Inspect <code>git status</code> before editing and again before staging. Do not
reset, checkout, restore, or reformat unrelated changes. Stage explicit paths
rather than using <code>git add -A</code> when the worktree contains anything
you did not create.

The repository does not contain a portable unit-test framework or a general
build system. Do not add generated MetaEditor files, terminal mirrors, logs,
compiled <code>.ex5</code> files, or local IDE state to the repository.

### Decide whether the change is public

Treat the following as public compatibility surface:

- names and signatures of classes, structs, methods, constructors, and
  callbacks;
- public fields, enum values, <code>MQT_*</code> constants, module flags, and
  error codes;
- <code>MqtConfig</code> fields, defaults, presets, and validation rules;
- the meaning, units, order, and version of serialized records;
- documented examples and the order of EA callbacks;
- return values, <code>LastError()</code> values, capacity behavior, and cleanup
  rules.

When a change is public, prefer an additive design. Preserve an old overload
as a forwarding wrapper when a more precise overload is required. Do not rename
or remove a public field, enum value, error code, or configuration key merely
because a new name is cleaner.

## MQL5 style and source conventions

Follow the established conventions in the headers:

| Item | Convention | Example |
|---|---|---|
| Class | <code>CMqt</code> followed by PascalCase | <code>CMqtKyleLambda</code> |
| Struct | <code>Mqt</code> followed by PascalCase | <code>MqtTick</code>, <code>MqtConfig</code> |
| Method | PascalCase | <code>AverageQuotedSpread()</code> |
| Private field | <code>m_</code> plus snake_case | <code>m_tick_collector</code> |
| Parameter/local | snake_case where practical | <code>lookback</code>, <code>order_size</code> |
| Enum type | <code>ENUM_MQT_</code> prefix | <code>ENUM_MQT_MARKET_REGIME</code> |
| Enum value | <code>MQT_</code> prefix | <code>MQT_REGIME_STRESSED</code> |
| Define | <code>MQT_</code> prefix | <code>MQT_MAX_BOOK_DEPTH</code> |
| Include guard | <code>MQT_&lt;NAME&gt;_MQH</code> | <code>MQT_ORDERFLOW_MQH</code> |
| Timestamp | <code>long</code> with <code>_msc</code> name | <code>time_msc</code> |
| Price/derived volume | <code>double</code> | <code>mid_price</code>, <code>volume_real</code> |
| Count/lookback/index | <code>int</code> | <code>m_count</code>, <code>lookback</code> |

Use <code>.</code> for MQL5 object descriptors in user-facing examples and
normal code. MQL5 permits other pointer syntax in some contexts, but the
repository’s idiomatic style is <code>object.Method()</code>.

Use <code>const</code> references for input structs and strings where the
platform API and existing signatures permit it. The coordinator’s
callback-facing methods are:

~~~mql5
bool OnTick(const MqlTick &tick);
bool OnBookEvent(const string &symbol);
bool OnTrade(double price, ulong volume, uint flags, long time_msc);
bool OnTrade(double price, double volume, uint flags, long time_msc);
bool OnTimer();
bool ComputeStats(MqtMicrostructureStats &stats);
void Shutdown();
~~~

MQL5 reference arguments cannot bind to temporary values or getter return
expressions. Prefer a local variable or a pass-by-value string when a caller
needs to pass a literal or a returned string.

## Domain and data contracts

### Time is milliseconds

All event timestamps in the library use <code>long</code> millisecond fields
named <code>time_msc</code>. Duration models convert differences to seconds
internally. A new module must state its units and must not mix
<code>datetime</code> seconds with millisecond values without an explicit
conversion.

### Use real volume without losing compatibility

Platform data may provide both integer volume and higher-precision real volume.
The library’s policy is:

~~~text
effective volume = volume_real when volume_real > 0
                   otherwise integer volume
~~~

Use the existing helpers whenever possible:

- <code>MqtTick::TradeVolume()</code>;
- <code>MqtTrade::TradeVolume()</code>; and
- <code>MqtOrderBookLevel::EffectiveVolume()</code>.

When adding a method that previously accepted <code>ulong</code>, preserve that
method and add a <code>double</code> path if fractional volume matters. Do not
silently truncate real volume before it reaches CVD, VPIN, impact, depth, or
volume-profile calculations.

### Unknown is a meaningful state

<code>ENUM_MQT_TICK_DIRECTION</code> and
<code>ENUM_MQT_TRADE_DIRECTION</code> are not interchangeable:

| Type | Values | Meaning |
|---|---|---|
| <code>ENUM_MQT_TICK_DIRECTION</code> | <code>MQT_TICK_BUY</code>, <code>MQT_TICK_SELL</code>, <code>MQT_TICK_UNKNOWN</code> | Direction inferred from a tick’s flags/price behavior |
| <code>ENUM_MQT_TRADE_DIRECTION</code> | <code>MQT_TRADE_BUY</code>, <code>MQT_TRADE_SELL</code>, <code>MQT_TRADE_NEUTRAL</code> | Aggressor side inferred for a trade |

If the evidence is ambiguous, keep it unknown or neutral. Do not classify a
midpoint trade, missing-quote trade, or conflicting signal as buy/sell only to
make a downstream formula accept it.

### Quote and book validity

A usable quote has positive bid and ask with <code>ask &gt; bid</code>. A
crossed quote is a diagnostic condition, not a valid zero-spread quote. New
quote and book logic must reject or skip invalid prices, zero/negative usable
volume, and malformed level counts before calculating ratios or logarithms.

Book arrays have a fixed maximum of <code>MQT_MAX_BOOK_DEPTH</code>. Bids are
sorted from highest to lowest and asks from lowest to highest. A weighted-average
execution price must not claim an executable fill if available depth is
insufficient; the current contract returns zero in that case.

## Lifecycle and ownership rules

### Coordinator lifecycle

The safe EA order is:

1. Construct the coordinator, usually as a global object.
2. Create <code>MqtConfig</code> and set the symbol/policy.
3. Optionally bind external collectors with <code>SetExternals</code> before
   <code>Init</code>.
4. Call <code>Init</code> and stop immediately if it returns false.
5. Call event methods only after successful initialization.
6. Call <code>ComputeStats</code> before shutdown if a final report is needed.
7. Call <code>EventKillTimer</code> and then <code>Shutdown</code> in
   <code>OnDeinit</code>.

<code>Init</code> validates configuration, allocates selected
modules/dependencies, applies configured lookbacks and thresholds, and
subscribes coordinator-owned DOM collectors when requested. A repeated
<code>Init</code> first shuts down previous internal allocations. A failed
initialization cleans up the allocations created so far.

<code>Shutdown</code> is public and idempotent. It releases internally owned
modules and book subscriptions, but it never deletes collectors passed through
<code>SetExternals</code>. Accessors such as <code>Ticks()</code>,
<code>Book()</code>, <code>VPIN()</code>, and <code>Vol()</code> are borrowed
pointers. Do not delete them, and do not use them after their owning coordinator
or external collector has been destroyed.

### External collectors

<code>SetExternals</code> is for a caller-owned collector graph, shared test
fixture, or a preconfigured book subscription. It is rejected after
initialization or any internal allocation has occurred. The coordinator does
not reinitialize an external collector or resubscribe an external book
collector; prepare those objects before binding them and preserve their lifetime
through all callbacks.

### Buffer policy and backpressure

Collectors use logical <code>head</code>, <code>tail</code>, and
<code>count</code> indices. In fixed mode, a full collector evicts its oldest
entry. With <code>adaptive_buffers = true</code>, the collector doubles
capacity before inserting, subject to memory and the class’s growth limit. Both
modes can fail to append, so callers must check returns.

For fixed-mode overflow, <code>CMqtEventCoordinator</code> increments
<code>DroppedCount()</code> and calls the optional callback:

~~~mql5
typedef void (*MqtOverflowCallback)(string symbol,
                                    int dropped_count,
                                    int module_id);
~~~

The callback receives the cumulative dropped count, not a per-module count.
Keep callbacks short, non-blocking, and free of reentrant coordinator calls.

## Event contracts

### <code>OnTick</code>

<code>OnTick</code> accepts a raw <code>MqlTick</code>. When a tick collector is
available, it copies and classifies the tick in one operation. If no tick
collector is needed by the selected graph, it creates a local classification so
selected quote/trade routes can still operate.

The method may append the same event to multiple selected collectors and
analyzers:

- valid bid/ask data may update the quote collector and quoted spread;
- valid trade data may update the trade collector;
- known direction may feed CVD, VPIN, OFI, toxicity, and signed impact;
- valid trades feed duration, intensity, profile, Amihud proxy, and classifiers;
- quote/price history supports later realized volatility, noise, and signature
  calculations from <code>OnTimer</code>.

The event is not transactional. A tick can already be stored if a later
collector append fails. Do not claim rollback unless the implementation gains
an explicit transaction mechanism.

### <code>OnBookEvent</code>

The method accepts the platform symbol by <code>const string &amp;</code>. It
returns false for an uninitialized coordinator, a different symbol, disabled
DOM, missing book collector, temporary overload suppression, failed snapshot, or
rejected crossed-book data.

Only call it for the symbol configured in <code>MqtConfig</code>. DOM
subscription is created during <code>Init</code> only when
<code>enable_book_depth</code> and a book-dependent module are active. A
coordinator-owned subscription failure returns
<code>MQT_ERR_MARKET_BOOK_UNAVAIL</code> and initialization fails.

### <code>OnTrade</code>

Use <code>OnTrade</code> for an explicit trade stream that is not already
represented by a trade-bearing tick. The legacy integer-volume overload must
remain compatible; the <code>double</code> overload is preferred when fractional
volume is available.

The same dispatch path should be reused for tick-derived and explicit trades
where possible. It validates price/volume, preserves real volume, derives a
side from flags or prior external-trade price, and routes applicable modules.
Do not send one execution through both <code>OnTrade</code> and
<code>OnTick</code> unless the two events genuinely represent separate
observations.

### <code>OnTimer</code>

The coordinator does not schedule the platform timer. The EA must call
<code>EventSetTimer(cfg.intensity_interval_sec)</code> after successful
initialization and <code>EventKillTimer()</code> before shutdown.
<code>OnTimer</code> finalizes intensity and, when enough midpoint history exists,
refreshes realized volatility, noise, and the configured signature. It does not
replace <code>ComputeStats</code>.

### <code>ComputeStats</code>

<code>ComputeStats</code> resets the destination
<code>MqtMicrostructureStats</code>, calculates the retained time window across
available collectors, copies counts, and reads selected module outputs using
configured lookbacks. It also refreshes selected market-maker, score, and regime
models. A caller should check its boolean return and inspect counts before
interpreting zero-valued metrics.

## Adding a new analyzer safely

Adding an analyzer is a cross-cutting change. Complete the following sequence.

### 1. Write the contract first

Before coding, record:

- the domain question the analyzer answers;
- each input and its unit;
- valid and invalid states;
- minimum observations;
- output units and interpretation;
- what zero, empty, unknown, and failure mean;
- memory/capacity behavior;
- reset and reinitialization behavior;
- whether it performs terminal I/O;
- which coordinator event feeds it;
- which public stats/accessor expose it;
- how the result will be verified.

If the answer is “the analyzer needs all history,” stop and design a bounded
window or explicit persistence strategy first. Hot callbacks must not grow
unbounded state by accident.

### 2. Choose the narrowest source boundary

Put the class in the domain header that owns its concept. Use a new
<code>Microstructure/&lt;Name&gt;.mqh</code> file only when the concept does not
belong in an existing header. Include the smallest dependency set possible and
add a unique include guard.

Do not include <code>EventCoordinator.mqh</code> from an analyzer. The
dependency direction must remain from orchestration toward domain modules, not
the reverse.

### 3. Implement state deliberately

A normal stateful analyzer should make these decisions explicit:

- constructor defaults;
- <code>Init</code> only if a symbol/resource/configuration is required;
- <code>Reset</code> behavior and whether configuration is retained;
- capacity/count/head/tail invariants if it retains a ring;
- <code>LastError()</code> only where errors need machine-readable identity;
- pointer checks before using borrowed collaborators;
- minimum-data checks before formulas;
- denominator/logarithm/overflow checks;
- behavior when input is out of order;
- behavior when a terminal API fails.

Do not return a plausible-looking metric after an invalid input. Return false,
zero, an explicit unknown enum, or an error consistent with the surrounding
module, and document the choice.

### 4. Document the public surface beside the declaration

Use Doxygen-style comments in the <code>.mqh</code> source. A public class
comment should state what the object represents, what it does not represent, its
normal lifecycle, ownership, units, capacity, reset behavior, and a safe usage
path. Each public method comment should cover parameters, defaults, units,
preconditions, mutation, return value, failure behavior, and partial effects.

Use a source comment like this as a starting point:

~~~mql5
/**
 * Computes a bounded signed-flow impact estimate.
 *
 * The input volume is in the same units used by the source trade stream.
 * Unknown direction is rejected rather than assigned a sign. The estimate is
 * available only after the configured minimum observation count is reached.
 *
 * @param mid_price Valid positive midpoint.
 * @param signed_volume Positive for buyer-initiated flow and negative for
 *                     seller-initiated flow.
 * @return true when the observation was accepted; false for invalid input.
 *         A successful append may still need more history before an estimate
 *         is available; expose that state separately when callers need it.
 */
bool Add(double mid_price, double signed_volume)
{
   if (mid_price <= 0)
      return false;
   // Keep the implementation and contract aligned.
   return true;
}
~~~

Do not copy this example into production without implementing the stated
invariants. The source comments, API reference, README examples, and tests must
agree about all units and return semantics.

### 5. Add the module flag only when selection is meaningful

If the analyzer is selected independently, add a new
<code>ENUM_MQT_MODULE_FLAG</code> value in <code>Constants.mqh</code>. Never
renumber existing flags. If it is always an internal dependency of another
module, do not add a public flag solely to expose an allocation detail.

Update <code>MqtConfig</code> only when callers need policy control. Give new
fields safe constructor defaults, include them in <code>Validate()</code>,
explain preset precedence, and apply them in
<code>EventCoordinator::Init</code>.

### 6. Wire the coordinator completely

For a selected analyzer, review every relevant part of
<code>EventCoordinator.mqh</code>:

- private pointer declaration;
- external/dependency requirement calculation;
- allocation and allocation-failure cleanup;
- configuration application;
- ownership/reset pointer handling;
- event route(s);
- overflow handling if a collector is involved;
- timer route if the computation is windowed;
- <code>ComputeStats</code> output if it belongs in the flattened report;
- public accessor;
- <code>Shutdown</code> behavior;
- <code>SetExternals</code> interaction if it borrows a collector.

After wiring, trace one observation from the EA callback through every changed
module and state mutation. Confirm that no event is silently fed twice and that
the required collector exists for every selected route.

### 7. Update all relevant documentation

At minimum, review:

- <code>README.md</code> for first-use behavior and limitations;
- <code>docs/API.md</code> for public signatures and fields;
- <code>docs/ARCHITECTURE.md</code> for ownership/data-flow diagrams;
- <code>docs/MICROSTRUCTURE.md</code> for domain meaning and assumptions;
- <code>docs/UML.md</code> for public relationships and callbacks;
- this file when the contributor workflow changes.

Remove contradictory prose. Stale documentation is a maintenance bug, not a
cosmetic issue.

## Modifying existing modules

### Collectors

When changing a collector, preserve these invariants:

~~~text
0 <= head < capacity
0 <= tail < capacity
0 <= count <= capacity
GetAt(0) = oldest retained logical item
GetLast() = newest retained logical item
~~~

Test the following cases:

- empty read;
- first insertion;
- insertion exactly to capacity;
- insertion beyond capacity in fixed mode;
- insertion beyond capacity in adaptive mode;
- wraparound after several evictions;
- failed allocation during growth;
- <code>Clear</code> followed by insertion;
- invalid price/volume/timestamp input;
- <code>GetAt(-1)</code> and <code>GetAt(count)</code>;
- classification state after reset.

Do not make adaptive growth the silent default. It changes memory behavior and
can be dangerous in a high-rate EA. Any change to overflow semantics must be
documented and tested with <code>DroppedCount()</code>/callback behavior.

### Analytical formulas

For every changed formula, write down:

- the mathematical definition;
- the source of each input;
- the unit of each term;
- the minimum sample size;
- every denominator and logarithm guard;
- whether the estimator uses a rolling or lifetime window;
- how missing/unknown observations are treated;
- how the result is normalized or bounded;
- one hand-calculated test case;
- one invalid/degenerate test case.

Do not label a proxy as a full academic estimator. The current information-share
module is explicitly a single-price, trade-sign approximation. The coordinator’s
Amihud path is tick-to-tick, while the standalone Amihud class is bar-oriented.
Keep those distinctions in names and docs.

### Configuration and defaults

Changing a default can alter every consumer without a compile error. Before
changing one, inspect:

- constructor defaults;
- <code>SetHighFreq</code> and <code>SetAnalysis</code>;
- <code>Validate</code> bounds;
- coordinator initialization;
- API/README examples;
- serialized or logged output if the field affects it.

Presets should set related fields consistently. A capacity preset that changes
only tick capacity while quote/trade paths use the old capacity is a structural
bug.

### Persistence

Treat <code>CMqtFileSerializer</code> as a wire-format boundary. Preserve:

- magic and version meaning;
- field order;
- integer widths;
- double widths;
- count bounds;
- exact payload sizes;
- close/error behavior.

If a field is added to a persisted record, choose one explicitly:

1. introduce a new file version and a deliberate migration/read path; or
2. preserve the old record and add a separate version-compatible record type.

Do not append a field and continue to advertise the old version. Test valid round
trips, bad magic, unsupported version, truncated headers, truncated payloads,
negative counts, oversized counts, and repeated open/close calls.

## Documentation requirements

### Root README

The root README is for a new user evaluating or adopting MQT. Keep it focused
on purpose, capabilities, first use, configuration, event lifecycle, data
semantics, limitations, verification, and links to deeper documentation. Do
not turn it into a directory tree or a duplicate API manual.

Examples must be copyable and must show:

- configuration before initialization;
- <code>Init</code> failure handling;
- <code>SymbolInfoTick</code> rather than invented platform globals;
- correct <code>OnBookEvent</code> signature;
- explicit timer setup/teardown;
- <code>ComputeStats</code> and <code>Shutdown</code> ordering.

### API and architecture docs

Update <code>docs/API.md</code> for public types, methods, parameters, defaults,
return values, errors, units, ownership, and compatibility notes. Update
<code>docs/ARCHITECTURE.md</code> and <code>docs/UML.md</code> when a dependency,
callback, lifecycle, or ownership relationship changes. Mermaid diagrams must
show real edges and must not imply a route that the coordinator does not execute.

### Domain guide

Update <code>docs/MICROSTRUCTURE.md</code> when a formula, estimator
interpretation, minimum sample, bucket policy, unit, or limitation changes.
Clearly distinguish the general academic concept from the project’s
implementation.

### Source comments

Comments attached to public declarations are part of the API. They should
explain why a caller uses the declaration, what it guarantees, what can fail,
and what cleanup or ordering is required. Do not add comments that only repeat
the method name.

## Packaging and release artifacts

MQT is distributed as source headers. Keep the repository’s development layout
and the installed layout deliberately separate:

~~~text
repository/include/Microstructure.mqh
repository/include/Microstructure/*.mqh
                    |
                    v
MQL5/Include/Microstructure.mqh
MQL5/Include/Microstructure/*.mqh
~~~

The quoted includes inside the library depend on this relative tree. Do not
flatten the `Microstructure` subdirectory, rename the public entry point, or
package the repository’s lowercase `include` directory as a literal folder
under `MQL5/Include`.

Build a release archive from the repository root with the package script:

~~~powershell
pwsh -NoProfile -File .\tools\package_mql5.ps1 `
  -Version 1.2.3 `
  -OutputDirectory .\dist
~~~

The version may also be passed with a leading `v`. The script validates the
include tree, copies every `.mqh` header into `MQL5/Include`, creates a
versioned ZIP, and writes a SHA-256 checksum beside it. The archive contains:

~~~text
MQL5/Include/Microstructure.mqh
MQL5/Include/Microstructure/*.mqh
install_mql5.ps1
README.md
docs/*.md
~~~

It must not contain `.mq5` test harnesses, `.ex5` binaries, terminal logs,
repository metadata, or a second `include` directory. The package script does
not compile MQL5; run the native MetaEditor gate before publishing a release.

The included installer is intentionally conservative. It accepts an explicit
terminal data folder, or auto-selects the only MetaTrader data folder it can
find. It copies only `.mqh` files and never removes unrelated terminal files:

~~~powershell
.\install_mql5.ps1 `
  -TerminalDataPath "C:\Users\<user>\AppData\Roaming\MetaQuotes\Terminal\<terminal-id>"
~~~

When several terminal instances exist, require an explicit path obtained from
MetaTrader’s **File → Open Data Folder** command. A release should be usable
without the installer as well: extracting only its `MQL5` directory into the
same data folder must produce the exact installed paths shown above.

For a tagged release, use a clean worktree, run the compile and focused
behavior checks, build the archive, inspect its file list, and verify the
checksum file. Keep `dist/` untracked. The release name and archive version
must match, and the archive must be rebuilt whenever an include header changes.

## Verification workflow

### Fast repository checks

Run these from the repository root after every meaningful edit:

~~~bash
git diff --check
git status --short --branch
rg -n "_LastTick|OnBookEvent\\(string|MqtConfig\\(\\)\\.SetHighFreq" \
  README.md docs/API.md docs/ARCHITECTURE.md docs/MICROSTRUCTURE.md \
  docs/UML.md include test_compile.mq5
~~~

The final search should not find invalid examples. Review any intentional match
before treating the command as a failure.

Check that every README/documentation link points to a file that exists and that
examples use symbols present in the current headers.

### Native MetaEditor compile

MQL5 source is compiled by MetaEditor, not by a Linux C++ compiler. The strict
compile gate is:

~~~text
Result: 0 errors, 0 warnings
~~~

The repository’s compile harness is <code>test_compile.mq5</code>. On a Windows
terminal, make the repository headers available under the terminal’s
<code>MQL5/Include/Microstructure</code> location and make the harness available
under the appropriate <code>MQL5/Experts</code> location. Then compile the
harness in MetaEditor.

A command-line invocation has this shape on Windows:

~~~text
"C:\\Program Files\\MetaTrader 5\\metaeditor64.exe" \
  /compile:"C:\\Users\\<user>\\AppData\\Roaming\\MetaQuotes\\Terminal\\<terminal-id>\\MQL5\\Experts\\MicrostructureAnalysis\\test_compile.mq5" \
  /log
~~~

When compiling from WSL, invoke the native Windows executable through the
mounted <code>/mnt/c</code> path. Do not introduce Wine or a separate Linux
compiler workflow for MQL5 syntax.

The verification procedure must:

1. inspect the terminal mirror before copying anything;
2. synchronize every required <code>.mqh</code> source and the harness;
3. compile the requested Expert Advisor target;
4. inspect the generated log, including warnings;
5. fix and rerun until the result is exactly zero errors and zero warnings;
6. remove temporary copied source, <code>.ex5</code>, and log files;
7. restore any files that existed before synchronization;
8. run repository checks and inspect <code>git diff --check</code> again.

Never report a successful compile from a missing or partial log. Never delete
unrelated terminal files during cleanup.

### Focused behavioral checks

There is no portable unit-test framework, so add or run focused checks through
small bounded harnesses, a demo account, or the MT5 Strategy Tester. At minimum,
test the surface affected by your change:

| Area | Required cases |
|---|---|
| Configuration | default config, each preset, invalid capacity, invalid lookback, invalid threshold, disabled module mask |
| Lifecycle | successful init, failed init cleanup, repeated init, repeated shutdown, timer teardown |
| Ownership | internal collectors, external collectors, external book, accessor lifetime |
| Tick routing | first tick, flag buy/sell, fallback price movement, equal price/volume, unknown direction, invalid quote |
| Trade routing | integer volume, fractional volume, zero/negative volume, explicit trade vs tick-bearing trade |
| Buffers | empty, exact capacity, fixed eviction, adaptive growth, failed growth, logical indexing |
| DOM | subscription failure, empty book, invalid levels, sorted levels, crossed best prices, insufficient WAP depth |
| Spreads | separate quote/effective/realized histories, hold horizon, repeated same timestamp, no future observation |
| Flow/VPIN | fractional volume, unknown 50/50 split, exact boundary, multi-boundary trade, rolling eviction |
| Statistics | earliest/latest timestamps, counts, real-volume total, no-data zeros, configured lookbacks |
| Persistence | valid round trip, bad magic/version, short file, bad count, exact stats/snapshot sizes |
| Replay/aggregation | range validation, insertion failure, out-of-order ticks, finalization of current bar, real volume |

For each failed operation, verify both the boolean and the expected error or state.
If a test cannot run because the broker lacks DOM or history, record the
environment limitation rather than treating it as a passing runtime result.

## Troubleshooting

### <code>MQT_ERR_NOT_INITIALIZED</code>

The callback was called before successful <code>Init</code> or after
<code>Shutdown</code>. Check the EA lifecycle and ensure a failed <code>Init</code>
returns <code>INIT_FAILED</code> immediately.

### <code>MQT_ERR_INVALID_PARAM</code>

Inspect symbol, capacities, lookbacks, thresholds, prices, volumes, timestamps,
and module combinations. <code>MqtConfig::Validate()</code> runs before
allocation.

### <code>MQT_ERR_MARKET_BOOK_UNAVAIL</code>

The selected configuration requested coordinator-owned DOM, but
<code>MarketBookAdd</code> failed. Confirm broker/symbol support,
<code>enable_book_depth</code>, and that the symbol is the configured symbol. Do
not replace the failure with fake depth data in production.

### A metric is zero

Check whether zero means:

- no observations have arrived;
- minimum sample size has not been reached;
- the input was invalid or crossed;
- direction was unknown/neutral;
- the requested book notional cannot be filled;
- the terminal did not provide history/DOM;
- a real zero was measured.

Inspect <code>Count()</code>, <code>HasData()</code>, <code>IsComputed()</code>,
and <code>LastError()</code> where available before changing the formula.

### Warnings appear despite a successful-looking compile

Warnings fail the project gate. Inspect the complete MetaEditor log. Common
causes are signature mismatches, implicit conversions around
<code>ulong</code>/<code>double</code>, uninitialized local structs, and
reference parameters. Fix the source and rerun; do not suppress a warning by
hiding the affected code.

### Statistics appear stale

Confirm that the relevant event callback is being forwarded, that
<code>OnTimer</code> is scheduled for windowed estimators, that lookbacks are
large enough, and that <code>ComputeStats</code> is called after data has arrived.
Remember that module accessors expose live state while
<code>MqtMicrostructureStats</code> is a snapshot.

## Pull requests and review

### Before opening a pull request

Review the change as a maintainer:

- Is the problem stated in one sentence?
- Does the diff contain one coherent change?
- Did you inspect the old and new public surface?
- Are old overloads, flags, fields, enum values, and file versions preserved?
- Are units, precision, minimum data, and unknown-data behavior explicit?
- Are pointer ownership and cleanup safe on success and failure?
- Are all selected routes wired, including timer/book/external paths?
- Are partial effects documented when an operation can fail after mutation?
- Are numeric denominators and logarithms guarded?
- Are collector head/tail/count invariants preserved?
- Are serialization field order/version/count checks deliberate?
- Are docs, examples, API tables, and diagrams synchronized?
- Did native MetaEditor report zero errors and zero warnings?
- Did focused runtime or bounded harness checks cover changed behavior?
- Did cleanup remove only temporary terminal artifacts?
- Is the worktree free of unrelated staged files?

### Commit messages

Use a concise Conventional Commit subject:

~~~text
type(scope): imperative summary
~~~

Examples:

~~~text
fix(order-flow): preserve fractional trade volume
feat(liquidity): add side-aware depth cost
docs(microstructure): clarify VPIN bucket semantics
test(verification): add malformed snapshot cases
~~~

Keep one atomic commit for one coherent change. Do not mix a behavioral repair,
an unrelated refactor, and broad formatting. Add a short body only when it
clarifies compatibility, risk, or verification. Report the exact compile/test
commands that actually ran.

### Review checklist for maintainers

Review in this order:

1. Read the tests or verification evidence and determine what behavior is
   actually proven.
2. Read the public contract and compare it with the implementation.
3. Trace ownership and failure paths before judging the happy path.
4. Trace one observation through collectors, analyzers, coordinator, and stats.
5. Check units and precision at every boundary.
6. Check rolling-window and capacity invariants.
7. Check all platform calls and cleanup.
8. Read documentation examples as if copying them into an EA.
9. Confirm the staged scope and commit message.

## A practical contributor workflow

For a normal analyzer or correctness fix, this sequence is a reliable default:

~~~text
1. Reproduce or describe the defect.
2. Inspect status and identify the public contract.
3. Read the relevant source and all callers.
4. Write down units, invariants, failure paths, and expected behavior.
5. Make the smallest source change that restores the contract.
6. Add/update source comments and user-facing docs.
7. Run focused checks and native MetaEditor compilation.
8. Inspect the complete diff and cleanup artifacts.
9. Stage only the requested files.
10. Create one clear Conventional Commit.
11. Open the pull request with verification evidence and residual risks.
~~~

When you are unsure, ask for clarification rather than silently changing a
public contract. When the behavior is clear but the code is unfamiliar, trace
the event and ownership path first; MQT is small enough that a careful source
walk usually exposes the correct extension point.

## Final contributor checklist

Before considering work complete, confirm all applicable items:

- [ ] The implementation was read before the docs were changed.
- [ ] The change has one clearly stated purpose.
- [ ] Existing public APIs remain source-compatible, or a deliberate migration
      plan was approved.
- [ ] New public fields/methods/flags/errors have source comments.
- [ ] Configuration defaults and validation are updated.
- [ ] Millisecond time and real-volume semantics are preserved.
- [ ] Unknown/neutral direction is not forced into a signal.
- [ ] Quote/book validity and all mathematical denominators are guarded.
- [ ] Collector head/tail/count invariants remain valid.
- [ ] Internal and external ownership paths are distinct and safe.
- [ ] <code>Shutdown</code> and platform resource cleanup work on success and
      failure.
- [ ] Event routes do not double-count the same observation.
- [ ] Serialization field order/version/count checks remain deliberate.
- [ ] README, API, architecture, domain, UML, and contributor docs are not
      contradictory.
- [ ] <code>git diff --check</code> passes.
- [ ] MetaEditor reports <code>0 errors, 0 warnings</code>.
- [ ] Focused behavior checks cover changed paths.
- [ ] Temporary terminal artifacts are removed and pre-existing files restored.
- [ ] Only intended files are staged.
- [ ] The commit subject is Conventional Commit format and under 72 characters
      where practical.
