# Verilator migration acceptance — 2026-10-01

Baseline: Git `80b0a821cccfd6ef16d4fbbaf1b46cc38ede59eb`. The original
full SV/Icarus regression passed in this environment in 693.944 seconds.
Saved baseline sources, compiled programs, fixtures and their hashes are under
`logic/build/verilator_migration/`; generated evidence is intentionally ignored.
The six original benches remain recoverable from that commit.

## Functional acceptance

- Seven native executables: six functional benches plus the supported RAM model.
  Complete suites passed with seeds 1, 42 and 777, each including all three MAIN
  phase modes and the focused Icarus suite.
- MED: exactly 458752 exhaustive directed vectors. Quantizer: exactly 65536
  pixel/predictor pairs, including signed residual and reconstruction checks.
- MAIN: 160 MHz SYSCLK, equal 14 MHz PCLK, two frames per camera. Each phase
  checked 100352 residuals per camera and 20146/19814/19886 halfwords, complete
  drain, CDC/live/context ownership and linebuffer latency/dependency monitors.
- Direct AHB: 11000 halfwords per camera, ring wrapping, grouped/halfword writes,
  random/800-cycle/boundary stalls, bus-control stability, reset/restart and
  unstalled 3–4-clock drain cadence.
- SDK: original slave/SRAM prefix at latency 10, 6303 input halfwords, all 32768
  final SRAM words compared, including actual touched addresses and untouched
  lanes. The recorded generated-snapshot sensitivity workaround is necessary
  for Verilator 5.050; the SDK source itself was not edited.
- Native RAM: 39109 samples. Focused vendor-derived Icarus comparison: 15383
  samples. Additional original SDK primitive comparison passed 15377 samples;
  its initial unowned outputs are excluded, and it does not claim full vendor
  reset/stall/collision equivalence.
- Negative controls, seed 777: unmodified controls passed; copied sources failed
  specifically for removed predictor/context bypass, changed RAM output latency
  and bit-0 AHB payload corruption. Build failure/timeout was not counted as a
  successful negative control. Canonical generated report:
  `negative_final/run_ea4pyp_k/result.json` under the migration evidence root.
- FST, coverage and combined-instrumentation quantizer smoke tests passed.
  Missing/malformed/truncated fixtures, invalid numeric options, missing explicit
  SDK and subprocess timeout checks failed closed. SDK skip was diagnostic only.

See the [coverage map](../VERILATOR_COVERAGE.md) for check-by-check mappings and
limitations; successful instrumentation is not a semantic coverage percentage.

## Build and timing methodology

Host: Windows, Verilator 5.050, UCRT64 GCC 16.2, C++20, Ninja Release, single-thread
simulation, trace/coverage disabled for performance measurements. UCRT64 LZ4
1.10.0-1 was installed for FST support; zlib was already present. No global PATH
change was made. The compiler/runtime paths and SDK/source/artifact hashes are
recorded in generated JSON reports.

The native cold complete invocation took 101.734 seconds: 23.715 seconds CMake
configuration/model generation, 68.495 seconds compilation/linking, 1.453 seconds
fixture generation, with execution and focused Icarus accounted separately in
`cold_final/result_all_all_normal_seed1.json`. This initial build is not a claim
that native compilation alone is faster than the legacy compiler.

Legacy build-only measurements took 5.721 and 6.220 seconds, including SDK
extraction, fixtures, sv2v and Icarus compilation. They used an exported no-op
`vvp` function and **did not execute tests**; any PASS text in those build-only
logs is not qualification evidence. Legacy scripts rebuild on both invocations,
so the second measurement is not a cached incremental build. These jobs briefly
overlapped the long baseline execution measurement on the same host.

Execution comparison uses already compiled programs, one untimed warm-up and
three measured runs per workload. MAIN uses the same images, two frames/camera
and phase settings. Directed grids and fixture work match; unit benches include
additional native reset/grid checks and old/new random streams differ. The
paired aggregate excludes native-only RAM validation and focused Icarus; full
runner timing includes both. The aggregate median is the median of the three
summed run-index totals, not merely a sum of individual medians.

The baseline process was interrupted when its worker was closed. Completed
measurements and hashes were retained; the remaining phases resumed under the
coordinator using `--resume`, with settings/artifact identity checks.

## Scope

Three-run execution medians:

| Paired workload | Legacy Icarus | Native Verilator | Speedup |
| --- | ---: | ---: | ---: |
| MAIN, all three phases | 550.86 s | 3.50 s | 157.56x |
| Six functional workloads, including all MAIN phases | 637.46 s | 4.41 s | 144.69x |

The performance gate passed for both MAIN and the paired aggregate. Detailed
per-workload times, outputs and compiled-artifact hashes are in `benchmark.json`.
The default entrypoint was then switched and the six large SV benches/four
dedicated legacy runners removed; the vendor-derived RAM reference, exporters,
image/golden data and focused four-state suite remain.

After the switch and retirement, the default shell entrypoint passed complete
runs with seeds 1, 42 and 777. Three additional seed-1 complete warm invocations
took 12.046, 12.231 and 11.589 seconds (median **12.046 seconds**), including RAM,
all MAIN phases and the focused Icarus build/run. Median configuration cost was
0.660 seconds, incremental Ninja build 0.131 seconds (no work), fixture generation
1.359 seconds and focused Icarus 2.829 seconds. These per-stage medians are not
additive because individual runs experienced different scheduling delays.
The legacy complete baseline's 693.944 seconds is a single measured run, not a
three-run end-to-end median. Full native warm-run JSONs and provenance are in
`new/final_warm_median.json`. Shell syntax/help, retired-reference scan and
`git diff --check` also passed. All generated measurements are local evidence,
not portable source-controlled logs.

This is a simulation-infrastructure migration. Synthesizable RTL, clock
constraints, physical BRAM layout, MCU production sources and board binaries
were unchanged. No mapping, fit, promotion, flashing or hardware qualification
was performed. The normal project physical-acceptance gates remain required for
future RTL/clock/mapping changes.
