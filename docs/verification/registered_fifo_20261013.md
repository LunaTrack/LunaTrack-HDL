# Registered AHB FIFO verification — 2026-10-13

The inferred FIFO disabled both BRAM output registers. Camera-selector bits
launched through a 3.240 ns RAM clock-to-output arc before channel decoding and
register-enable routing. All 36 fits in `timing_batch_20261012_233645` failed
timing; the best SYSCLK Fmax was 151.953 MHz. FIFO-launched paths were worst
in 23 of those fits.

## Change

`logic/rtl/ahb.sv` now uses one explicit `alta_ram9k` in 256x36 simple-dual-port
mode with both physical output registers enabled. The 34-bit entry contains
the camera selector and 32-bit payload; unused physical bits are zero-filled.
RAM payload is not reset. Lifecycle reset clears read ownership and validity.

A two-stage pending-read chain aligns validity with the primitive's request,
memory-read and output-register edges. The read pointer advances at the actual
memory-read edge, keeping the slot owned until its contents have been sampled.
New requests cannot overwrite an occupied output or overlap an unfinished read.
AHB address/data holding, ring layout, chunk interrupts and capture lifecycle
remain unchanged.

Simulation wrappers obtain FIFO capacity from the DUT's `FIFO_DEPTH`, derived
from its pointer width. The AHB test adds single-clock reset/discard cases at
successive first-word startup positions, then checks fresh-epoch data and
addresses. Existing wrap, stalls, overflow and full SRAM checks remain active.

The mapping manifest now records the synthesis `ALTA_SYN` define. The local
MSYS2 `.autoenv.zsh` PlatformIO lookup uses the Windows profile rather than
assuming MSYS2 HOME contains the Windows PlatformIO installation.

## Verification

Complete regressions passed seeds **1, 42 and 777**, each with `qualified=true`,
including the SDK slave/SRAM and focused four-state checks. The AHB test checked
16,824 writes per run, including the added reset cases. The SDK test retained
16,800 writes and checked all 32,768 SRAM words, including untouched memory.

Prepare LOGIC and mapping passed. The mapped FIFO has `PORTA_OUTREG=1` and
`PORTB_OUTREG=1`, with no logic-loop warnings and a clean final map check.

One isolated fit used seed 2, retry 3, timing_more/highest, boosted skew and
aggressive hold settings. These match the former seed2_base profile, although
AGM placement remains stochastic even with a fixed seed.

| Check | Result |
| --- | ---: |
| SYSCLK Fmax, constrained to 160 MHz | 165.180 MHz |
| dvp0 PCLK Fmax, constrained to 14 MHz | 218.819 MHz |
| dvp1 PCLK Fmax, constrained to 14 MHz | 264.690 MHz |
| dvp2 PCLK Fmax, constrained to 14 MHz | 171.350 MHz |
| Worst setup slack | +0.196 ns |
| Worst hold slack | +0.540 ns |
| Final routing overflow / conflicts | 0 / 0 |
| Tool fatals / errors | 0 / 0 |
| FIFO clock-to-output arc | 1.006 ns |

The worst FIFO-launched SYSCLK path has +0.382 ns slack. The overall worst
setup path now runs from Rice zigzag to codeword. This is one passing physical
fit, not evidence that every profile or repeated placement will pass.

## Bitpacker investigation

`logic/rtl/bitpacker.sv` was not changed. Its earlier S0-to-S1 path failed in
3 of the 36 profiles. In the former best fit, total[0] controls the low shift
network: two LUT arcs contribute 0.808 ns, routing contributes 3.631 ns, and
clock skew contributes a -1.336 ns penalty. The report therefore does not
support attributing the failure solely to five-bit negation.

The same S0-to-S1 stage has a minimum reported slack of +2.097 ns in the new
fit, with -0.053 ns skew on that path. A bitpacker pipeline change is not
needed to pass this fit. If it recurs across the next batch, a separate stage
for shift-control calculation is a candidate; it would need throughput,
latency, resource and routed validation before adoption.

## Commands and evidence

Run from the project root in the configured MSYS2 environment:

```sh
bash scripts/regression.sh --suite all --seed 1 --output-dir logic/build/pipeline_functional_20261012 --jobs 4
bash scripts/prepare_logic.sh
bash scripts/map_logic.sh
bash scripts/fit_logic.sh --seed 2 --result-tag registered_fifo --retry 3
```

The completed regression logs, map checks and compact final results are under
`logic/build/registered_fifo_20261013`. Fit reports and the candidate bitstream
are under `logic/build/seed_2_registered_fifo`. The previous batch's frozen
inputs and reports remain under `logic/build/timing_batch_20261012_233645`.

The existing Verilator cache initially omitted a newly generated constant-pool
source. Invalidating only the three affected generated CMake class-list caches
resolved the link failure; no tool installation or reusable build configuration
was changed for that repair.

The production `logic/board.bin` hash remained unchanged. No promotion,
programming, commit, push or new 36-profile batch was performed.
