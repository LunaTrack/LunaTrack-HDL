# Native RTL regression

The default regression is C++20 + Verilator for the active functional benches,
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
| `--test med\|quant\|entropy\|packer16_32\|ahb\|ag32\|main\|lifecycle` | Native diagnostic subset; never emits the qualification marker |
| `--seed N` | Reproducible C++ MT19937 stimulus and Verilator initialization seed, nonzero uint32 |
| `--main-clock-mhz N` | Default from `board.ve`; an explicit value runs only that clock, with all three phases. Repeat for multiple clocks |
| `--output-dir DIR` | Build/results root under `logic/build`; default `logic/build/sim` |
| `--alta-rv32-model-path PATH` | SDK source override; a missing explicit path is an error |
| `--trace` | Separate FST-instrumented model build and `.fst` output |
| `--coverage` | Separate coverage-instrumented model build and `.coverage.dat` output |
| `--skip-ag32` | Diagnostic only; omits SDK validation and cannot qualify a fit |
| `--jobs N` | Parallel compilation, default 4; simulation is single-threaded |

`MAIN_CLOCK_MHZ` is a shell-entrypoint fallback when no clock option is supplied.
`SKIP_AG32_COMPAT=1` remains a diagnostic skip. `PYTHON_BIN`, `UCRT64_BIN`,
`MSYS2_BASH`, `AGRV_RV32_MODEL`, `SV2V_BIN`, `IVERILOG_BIN` and `VVP_BIN`
provide explicit host overrides.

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

Time is integer picoseconds. SYSCLK defaults to `board.ve`; camera frequency
comes from the PCLK constraint in `logic/board.sdc`. Unit benches derive their
half-period from the selected SYSCLK. MAIN batches coincident clock events and
changes camera stimulus on falling PCLK edges. Bus acceptance/completion uses
settled pre-edge observations; codec outputs are checked after rising edges.

Only the SDK target enables `--timing`. `eventsPending()`/`nextTimeSlot()` deliver
its pending delayed events before advancing to the next external clock. SDK
delays are 1000000 ps for startup reset and 1000 ps for SRAM writes. They do not
collide with an active rising-edge handshake in this workload. See
[VERILATOR_COVERAGE.md](VERILATOR_COVERAGE.md) for the tie policy and the
generated-snapshot sensitivity workaround required by this 5.050 build.

FST dumping occurs after the last evaluation at a timestamp, immediately before
time advances (and at finalization). It records settled values, not every delta
cycle. Coverage instrumentation records RTL activity, not semantic completion of
the verification checklist.

## Models and verification boundaries

The [RAM contract](../logic/sim/verilator/RAM_CONTRACT.md) specifies the two
supported parameter sets, INIT packing, 9-bit write lanes, request/read/output
edges and fail-fast input restrictions. FIFO storage is not erased by DUT reset.
Dedicated RAM tests opt into extra compatibility controls; production models do
not silently accept unsupported controls.

The AG32 target retains the SDK AHB/SRAM RTL and its configured slave latency. Extraction ends before
`semaphore mem_ahb_sem = new(1);`; exact boundary checks and the original hash
are recorded. The unrelated CPU/DMA host-task section is not simulated. All
SRAM words are compared, including untouched words, rather than only
the last pair of words in each camera region.

C++ codec references use scalar MED, signed rounding/clamping, Rice and packing
arithmetic without reading DUT ROMs or deriving expected data from DUT output.
MAIN reads the three original image HEX files and computes expected residuals
and stream words independently using the parameters exposed by the wrapper.
For an isolated configuration whose frame dimensions differ from the images,
it uses seeded synthetic frames instead. Old padded-frame fixture exporters
were retired. Frame boundaries use the in-band Rice delimiter; partial words
and halfwords continue across frames and are discarded only by lifecycle reset.
`FRAME_SIZE`, `NEAR`, `K`, `SQ_SIZE`, quantizer latency, stream widths and AHB
ring/chunk dimensions are read from the DUT rather than duplicated in tests.

Automatic `unique case` runtime assertions are disabled because unreset payload
metadata may be invalid while its valid bit is zero. Explicit RTL assertions,
valid-gated `$fatal` guards and CASEINCOMPLETE lint remain enabled.

The focused Icarus bench deliberately does not emulate analog metastability or
invent output-enable/contention behavior: MAIN only externally receives camera
inputs. Binary ignored-payload and reset tests complement, but do not replace,
its X/Z checks. [VERILATOR_COVERAGE.md](VERILATOR_COVERAGE.md) lists each bench's
checks and blind spots; the [functional record](verification/pipeline_redesign_functional_20261012.md)
holds the latest results.

## Focused four-state suite

```sh
scripts/test/test_four_state.sh [--output-dir DIR]
```

It is also run by `scripts/regression.sh` for the `all` and `icarus` suites.

Simulation acceptance does not qualify new clocks or physical RAM mapping.
The functional harness does not map, fit, promote or program a board image.
Future RTL/clock/BRAM changes still follow `AGENTS.md` regression and fit gates.
