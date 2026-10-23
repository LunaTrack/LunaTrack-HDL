# Verilator regression coverage and limits

This document lists what each native bench in `logic/sim/verilator` and the
focused Icarus suite check, how they observe the DUT, and what they do not
establish. Commands and options are in [VERILATOR_SIMULATION.md](VERILATOR_SIMULATION.md);
the latest results are in
[pipeline functional verification](verification/pipeline_redesign_functional_20261012.md).
The wrappers instantiate the actual project RTL; C++ owns stimulus, clocks,
reference models and assertions. The RAM primitive is the simulation model
described in [RAM_CONTRACT.md](../logic/sim/verilator/RAM_CONTRACT.md).

## Benches

| Bench | Wrapper top | What it checks | Observation boundary |
| --- | --- | --- | --- |
| [test_med.cpp](../logic/sim/verilator/test_med.cpp) | `med_wrapper` | Every A/B pair with C at 0, 255, A, B, midpoint and out-of-range values (458,752 directed vectors), border predictors, against `codec::med()` | Predictor output after rising evaluation |
| [test_quant.cpp](../logic/sim/verilator/test_quant.cpp) | `quant_wrapper` | All 65,536 pixel/predictor pairs: quantized residual, clamped reconstruction, validity and camera tag, against an arithmetic reference that does not read the DUT ROM | Outputs after rising evaluation |
| [test_entropy.cpp](../logic/sim/verilator/test_entropy.cpp) | `entropy_wrapper` | Rice codewords and the MSB-first bitpacker against an independent serial oracle: all representable residuals, code lengths, bit placement, back-to-back and interleaved cameras, continuous frames, in-band delimiters, reset | Rice and packed output after rising evaluation |
| [test_packer16_32.cpp](../logic/sim/verilator/test_packer16_32.cpp) | `packer16_32_wrapper` | Halfword pairing as `{second, first}`, camera interleaving, bubbles, orphan-halfword reset | Packed output after rising evaluation |
| [test_ahb.cpp](../logic/sim/verilator/test_ahb.cpp) | `ahb_wrapper` | Per-camera address/data order, ring wraps, 32-bit aligned writes, chunk toggles at completion, stability of controls through stalls, discard/reset/restart at successive FIFO positions, FIFO wrap, sticky overflow | AHB acceptance before rising evaluation; toggles afterward |
| [test_ag32.cpp](../logic/sim/verilator/test_ag32.cpp) | `ag32_wrapper` | The AHB writer against the AG32 SDK slave/SRAM prefix: legal controls and lanes, completion events, and a comparison of every SRAM word (touched and untouched) with a mask-aware expected memory | Ready/latency from the SDK instance before rising evaluation; SRAM after falling evaluation |
| [test_lifecycle.cpp](../logic/sim/verilator/test_lifecycle.cpp) | `lifecycle_wrapper` | `LIFECYCLE` with real DVP capture modules: staggered camera arming/stopping, status sequencing, zero request baseline, repeated restart, asynchronous system reset | Status and gate outputs after rising evaluation |
| [test_main.cpp](../logic/sim/verilator/test_main.cpp) | `main_wrapper` | Full `MAIN`: three image fixtures, two frames per camera plus a discarded partial epoch, three clock phases, independent MED/quantization/stream oracle, bus stalls, dirty restart; checks MED context ownership, live CDC slots, line-buffer read/write latency and dependencies, residuals, AHB data and the chunk toggles | Monitors before SYSCLK rising evaluation; interrupt monitor at rising time + 100 ps |
| [tb_four_state.sv](../logic/sim/tb_four_state.sv) | `TB_FOUR_STATE` (Icarus, built by `scripts/test/test_four_state.sh`) | X propagation through MED, DVP/CDC startup and arming, all 33 camera pins as Z and driven patterns in `MAIN`, X/Z AHB ready stalls, and the vendor-derived RAM reference comparison | Four-state values; not analog metastability |

`sim_support.hpp` provides `tick(pre, post)`: evaluate settled stimulus, advance
half a period, call `pre`, evaluate the rising clock, call `post`, advance the
other half period and evaluate the falling clock. `sim::Random` and the Verilated
context use the requested seed. Codec references use scalar MED, signed
rounding/clamping, Rice and packing arithmetic and never derive expected data
from DUT output or ROM contents. Design parameters (`FRAME_SIZE`, `NEAR`, `K`,
`SQ_SIZE`, latencies, widths, FIFO and ring dimensions) are read from the DUT
through the wrappers rather than duplicated in tests.

## SDK AHB slave/SRAM timing

Only the `ag32` target uses `--timing`. `advance_to(target)` repeatedly evaluates
the earliest pending event with timestamp `<= target`, then returns at `target`;
the caller samples the settled bus, toggles the clock and evaluates again. This
establishes delayed-events-before-external-clock ordering for ties. SDK delays
are 1,000,000 ps for startup reset and 1,000 ps for SRAM writes. The reset event
coincides with a falling-edge boundary while the writer is still held in reset,
and the SRAM update lands between edges while the writer holds its address and
data, so neither collides with an active handshake. A future model that changes
ready, data or reset at exactly a sampling edge must re-review this ordering;
the current test does not prove the general case.

Verilator 5.050 turns the SDK's delayed `always @ (*)` SRAM process into a
coroutine with no sensitivity suspension, which spins at time zero. The runner
(`scripts/lib/verilator_runner.py`) therefore extracts the SDK prefix, up to
`semaphore mem_ahb_sem = new(1);`, into the build tree and replaces only that
sensitivity spelling with the explicit read set. The process body, random SRAM
initialization, delays, masks, address capture and latency counter are unchanged;
the installed SDK file and project RTL are untouched. The runner requires exactly
one matching boundary. This is a local workaround for the observed 5.050 code
generation, not a claim that every Verilator release needs it.

## Blind spots

- **Two-state C++:** unexpected X/Z values are not generally detected by native
  benches. The Icarus suite covers specific X/Z cases only.
- **Random coverage:** stall schedules, SRAM initial contents and reported
  maxima depend on the seed. Directed grids have explicit completion assertions;
  one seed is not exhaustive random coverage. Seeds 1, 42 and 777 are the standard
  set.
- **Fixtures:** `MAIN` needs the image fixtures in `testdata/pgm`; `entropy` may run
  without them diagnostically. Strict length checks catch truncation but do not
  prove the oracle.
- **RAM model scope:** it rejects unsupported parameter sets and omits vendor
  timing checks and X collision injection. Same-address simultaneous dual-port
  writes are outside its contract.
- **AHB scope:** SRAM writes, SINGLE bursts, legal tags and halfword/word sizes
  only. Reads, byte transfers, error responses, other chunk parameters and FIFO
  overrun beyond the sticky flag are not covered.
- **Reset scope:** component benches add several reset placements. `MAIN` and the
  SDK bench do not demonstrate end-to-end recovery from a reset at every capture,
  codec or SDK state.
- **Camera phases:** `MAIN` uses three fixed phase sets at equal PCLK. They do not
  establish asynchronous CDC metastability or every camera phase/rate
  combination. The supported contract is equal PCLK <= 14 MHz and SYSCLK >= 160 MHz.
- **Observation points:** checks detect persistent mismatches at the observation
  points above, not every transient between edges. The SDK bench does not prove
  SRAM stays unchanged during wait states. FST records the settled last value at
  each timestamp, not every delta cycle.
- **Coverage instrumentation:** `--coverage` records RTL activity, not semantic
  completion of this list. Assertions, directed-grid counters, per-camera final
  counts and fixture comparisons are the acceptance evidence.
- **Physical acceptance:** these are functional simulations. They do not replace
  mapping, fitting, timing reports, hardware CDC/transport bring-up or silicon
  RAM behavior.
