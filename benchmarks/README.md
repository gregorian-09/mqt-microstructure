# MQL5 hot path benchmark

`hot_path_benchmark.mq5` measures synthetic tick insertion through
`CMqtTickCollector` and `CMqtSpreadAnalyzer`, including sustained operation
after both rolling buffers reach capacity. It reports elapsed microseconds,
ticks per second, and the resulting average spread.

Compile the script in MetaEditor, then run it from the MT5 Navigator under
**Scripts**. `BenchmarkTicks` and `CollectorCapacity` are inputs; compare runs
on the same terminal, machine, and settings. The measurement is a local
synthetic throughput check, not a trading strategy or a broker feed benchmark.
