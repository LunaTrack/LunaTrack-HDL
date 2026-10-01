# Native RTL regression

The default regression is C++20 + Verilator for the six functional benches,
with a focused Icarus suite for X propagation, reset ownership and top-level
camera Z connectivity. SystemC is not used. Actual synthesizable RTL remains
the DUT; simulation wrappers only adapt interfaces and expose named probes.

## Run

From an MSYS2 UCRT64 shell at the repository root:

```sh
scripts/regression.sh
scripts/regression.sh --seed 42
scripts/regression.sh --suite verilator --test main --main-clock-mhz 200
scripts/regression.sh --suite icarus
scripts/regression.sh --test quant --trace
scripts/regression.sh --test quant --coverage
```

The Python runner can also be invoked directly from PowerShell:

```powershell
python scripts/lib/verilator_runner.py --suite all --seed 777
```

| Option | Meaning |
| --- | --- |
| `--suite all\|verilator\|icarus` | Default `all`: native tests plus focused four-state suite |
| `--test ram\|med\|quant\|entropy\|ahb\|ag32\|main` | Native diagnostic subset; never emits the qualification marker |
| `--seed N` | Reproducible C++ MT19937 stimulus and Verilator initialization seed, nonzero uint32 |
| `--main-clock-mhz N` | Default 160; an explicit value runs only that clock, with all three phases. Repeat for multiple clocks |
| `--output-dir DIR` | Build/results root under `logic/build`; default `logic/build/sim` |
| `--alta-rv32-model-path PATH` | SDK source override; a missing explicit path is an error |
| `--trace` | Separate FST-instrumented model build and `.fst` output |
| `--coverage` | Separate coverage-instrumented model build and `.coverage.dat` output |
| `--skip-ag32` | Diagnostic only; omits SDK validation and cannot qualify a fit |
| `--jobs N` | Parallel compilation, default 4; simulation is single-threaded |

`MAIN_CLOCK_MHZ` is a shell-entrypoint fallback when no clock option is supplied.
`SKIP_AG32_COMPAT=1` remains a diagnostic skip. `PYTHON_BIN`, `UCRT64_BIN`,
`MSYS2_BASH`, `AGRV_RV32_MODEL`, `SV2V_BIN`, `IVERILOG_BIN` and `VVP_BIN`
provide explicit host overrides. The legacy spellings `-MainClockMHz`,
`-AltaRv32ModelPath` and `-OutputDir` are retained.

On Windows, tool discovery uses these overrides or the UCRT64 installation
found through `PATH`; it does not assume a particular drive or MSYS2 root.
The focused Icarus shell suite uses MSYS2 bash from that installation rather
than the Windows WSL launcher. Set `UCRT64_BIN` and `MSYS2_BASH` explicitly
when the tools cannot be discovered from `PATH`.

Only a successful complete `--suite all`, without a test filter or SDK skip,
prints `REGRESSION PASS: all active shared-pipeline gates completed.` Missing
tools/SDK, malformed fixtures, assertions, timeouts and subprocess errors exit
nonzero. Subsets print `DIAGNOSTIC PASS` instead. Consequently the existing
fit workflow cannot use an SDK-skipped or partial run as its regression gate.

## Toolchain and artifacts

CMake 3.24+, Ninja, Verilator and a coroutine-capable C++20 compiler are
required. On Windows the runner selects the configured UCRT64 `g++` and runtime
ahead of other MinGW installations. It uses native CMake/Ninja, not WSL. Only
the focused `.sh` test is launched through MSYS2 bash, with MSYS core utilities
on its process-local PATH. It does not change the user's global PATH.

Verilator 5.050 FST support requires the UCRT64 LZ4 and zlib development
libraries. The [MSYS2 LZ4 package](https://packages.msys2.org/packages/mingw-w64-ucrt-x86_64-lz4)
supplies its header/library. Install missing toolchain dependencies separately;
the runner never installs packages automatically.

Generated models/executables live under `logic/build/.../verilator/normal`,
`trace`, `normal_coverage` or `trace_coverage`. Source code stays in
`logic/sim/verilator`; nothing enters MCU `src` or production builds. Reuse the
same build/output directory across seeds, phase modes and clocks: these are
runtime parameters, not model recompilation settings.

Result JSONs preserve each suite/test/mode/seed invocation and record compiler,
runtime paths, tool versions, SDK/RTL source hashes, execution times and gate
status. `verilator_result.json` is the latest invocation. Per-test text logs,
fixtures, FST files and coverage data are under the selected build root. A new
run starts with `qualified=false`, preventing stale success on failure.

## Scheduling and observation

Time is integer picoseconds. Unit benches use a 3125 ps SYSCLK half-period.
MAIN rounds `500000 / MHz` to integer ps and uses 35714 ps PCLK half-periods,
preserving `1ns/1ps` delay rounding and phase offsets from the legacy benches.

Stimulus changes at falling edges. Before a rising edge the C++ bench evaluates
non-clock inputs, takes settled pre-edge observations, batches coincident clock
changes and evaluates sequential updates. Handshake acceptance, CDC ownership,
linebuffer accesses and context consumption use pre-edge values. Pipeline output
and completion events use post-edge values; MAIN interrupt checks retain their
100 ps post-edge offset. Same-edge retirement/acquisition order is explicit.

Only the SDK target enables `--timing`. `eventsPending()`/`nextTimeSlot()` deliver
its pending delayed events before advancing to the next external clock. SDK
delays are 1000000 ps for startup reset and 1000 ps for SRAM writes. They do not
collide with an active rising-edge handshake in this workload. See the
[coverage and timing audit](VERILATOR_COVERAGE.md) for the precise tie policy and
the generated-snapshot sensitivity workaround required by this 5.050 build.

FST dumping occurs after the last evaluation at a timestamp, immediately before
time advances (and at finalization). It records settled values, not every delta
cycle. Coverage instrumentation records RTL activity, not semantic completion of
the verification checklist.

## Models and verification boundaries

The [RAM contract](../logic/sim/verilator/RAM_CONTRACT.md) specifies the three
supported parameter sets, INIT packing, 9-bit write lanes, request/read/output
edges and fail-fast input restrictions. FIFO storage is not erased by DUT reset.
Dedicated RAM tests opt into extra compatibility controls; production models do
not silently accept unsupported controls.

The AG32 target retains the SDK AHB/SRAM RTL at latency 10. Extraction ends before
`semaphore mem_ahb_sem = new(1);`; exact boundary checks and the original hash
are recorded. The unrelated CPU/DMA host-task section is not simulated. All
32768 SRAM words are compared, including untouched lanes, rather than only
the last pair of words in each camera region.

C++ codec references use scalar MED, signed rounding/clamping, Rice and packing
arithmetic without reading DUT ROMs or deriving expected data from DUT output.
Existing Python fixture exporters and image/golden data remain authoritative
integration fixtures. C++ loaders reject missing, malformed and wrong-length
files. The normal runner always supplies entropy/MAIN image fixtures.

The focused Icarus bench deliberately does not emulate analog metastability or
invent output-enable/contention behavior: MAIN only externally receives camera
inputs. Binary ignored-payload and reset tests complement, but do not replace,
its X/Z checks. The [coverage map](VERILATOR_COVERAGE.md) lists each legacy check,
its native/four-state replacement and remaining scope limits.

## Migration revalidation

```sh
python scripts/test/test_verilator_negative.py
python scripts/test/benchmark_verilator.py --side both
scripts/test/test_four_state.sh --alta-sim-model-path PATH/alta_sim.v
```

Negative controls copy RTL/model sources under `logic/build`, require originals
to pass, mutate only those copies, and require specific monitor failures for
removed MED bypass, changed RAM latency and corrupted AHB payload. Build errors
or generic crashes are not successful negative controls.

The benchmark times already compiled historical `.vvp` and native executables,
one untimed warm-up and three measured runs per workload by default. Baseline
source and artifact hashes identify what was timed. It needs the saved baseline
artifacts (or an explicit `--baseline` from a historical checkout); it does not
recreate retired benches. Directed/image workloads match; old/new random streams
are not identical. Cold build, incremental build and runner end-to-end time are
reported separately from pure execution medians.

Simulation acceptance does not qualify new clocks or physical RAM mapping.
Synthesizable RTL, constraints and board products are unchanged by this migration.
Future RTL/clock/BRAM changes still follow `AGENTS.md` regression and fit gates.

The [migration acceptance record](verification/verilator_migration_20261001.md)
contains verified counts, negative controls, source provenance and separate
cold/incremental/execution/end-to-end measurements. On this host the complete
warm default regression median was 12.046 seconds; the first native build/run
took 101.734 seconds. These are measured host results, not performance guarantees.
