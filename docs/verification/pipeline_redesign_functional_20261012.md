# Pipeline redesign functional verification — 2026-10-12

Run from the repository root in the configured MSYS2 environment:

```sh
bash scripts/prepare_logic.sh
bash scripts/regression.sh --suite all --seed 1 --output-dir logic/build/pipeline_functional_20261012 --jobs 4
bash scripts/regression.sh --suite all --seed 42 --output-dir logic/build/pipeline_functional_20261012 --jobs 4
bash scripts/regression.sh --suite all --seed 777 --output-dir logic/build/pipeline_functional_20261012 --jobs 4
```

## Result

Complete regressions for seeds **1, 42 and 777 passed with `qualified=true`**.
Each run includes the native Verilator benches, all three MAIN phase modes, valid-input
guard negatives, and the focused Icarus X/Z suite. No production RTL was changed
while migrating or repairing the simulation infrastructure. No mapping, fitting,
bitstream promotion or programming was performed.

| Check | Evidence |
| --- | --- |
| Generated wrapper | Prepare LOGIC succeeded. `facial_v2.v` ports match the generated template, excluding the unused optional BUSCLK; its body connects every current MAIN port. |
| PACKER16_32 | 196,620 checked words per seed: exhaustive halfword values, ordering, camera interleaving, bubbles and orphan-halfword reset. |
| Entropy | Independent serial MSB-first oracle; all representable residuals, code lengths and bit placements; consecutive inputs, camera interleaving, continuous frames, in-band delimiters and reset. |
| Lifecycle | Completely replaced old drain/FSM tests. Checks staggered camera arming/stopping, full pixel metadata, status sequencing, zero request-toggle baseline, repeated restart and asynchronous system reset. |
| AHB | Per-camera data/address order, ring wraps, completion-time chunk interrupts, stalled-field stability, discard/reset/restart, FIFO wrap and sticky overflow. |
| AG32 SDK | 16,800 writes through the actual SDK slave/SRAM prefix; all 32,768 SRAM words checked, including untouched memory. Slave latency is read from the SDK instance. |
| MAIN | Original three image datasets, two complete frames per camera plus a discarded partial epoch, all three clock phases, independent MED/quantization/stream oracle, bus stalls and dirty restart. Early cameras produce checked residuals before all-camera status acknowledgment. |
| MED/quantizer | Exhaustive MED boundary vectors, all 65,536 pixel/predictor combinations, and parameter-aware restart prediction. |
| X/Z only | Icarus retained for MED X propagation, DVP X/Z payload, MAIN Z-pin connectivity, X/Z AHB ready stalls and four-state RAM-reference behavior. |

## Parameter and monitor checks

Tests read `FRAME_SIZE`, `NEAR`, `K`, `SQ_SIZE`, quantizer latency, payload widths,
camera count, FIFO capacity and AHB ring/chunk dimensions through test wrappers.
SYSCLK comes from `board.ve` and PCLK from `logic/board.sdc`. Test vectors and
workload counts are separate from these design parameters.

An isolated RTL copy with **NEAR=4, K=2 and FRAME_SIZE=32** passed every native
bench except the intentionally skipped, unchanged SDK target. MAIN passed all
three phases. The original image dimensions do not match that configuration,
so the test used seeded synthetic frames. Production parameters remained
**NEAR=3, K=1 and FRAME_SIZE=224**.

Three isolated RTL mutations (a one-time check; the mutation runner has since been
retired) were rejected by their intended public-output scoreboards: corrupted 32-bit pairing, an incorrect Rice delimiter and inverted
camera payload. Runtime logs and successful build completion were checked;
configuration/build failures cannot count as successful negative controls.
Invalid camera selections and invalid codeword lengths also fail their explicit
RTL guards.

## Simulation repairs and boundaries

Automatic Verilator `unique case` runtime assertions were disabled: unreset
payload metadata can legitimately be outside the camera domain while invalid.
CASEINCOMPLETE lint, explicit assertions and valid-gated `$fatal` checks remain
enabled. No `default` branches were added to the RTL.

The X/Z frontend uses a generated AHB copy with explicit `int` casts on constant
array elements. This preserves their declared type and values while avoiding
sv2v's unsized-concatenation output; authoritative AHB source is untouched.

Shared source lists and generated-wrapper handling select the current
lifecycle, packer and AHB modules.

After that cleanup, the complete seed-1 regression passed again with
`qualified=true`, including the SDK and focused X/Z suite. Its log is
`logic/build/lifecycle_review_20261012/cleanup_regression.log`.

Results and per-test logs are under `logic/build/pipeline_functional_20261012`.
Parameter-copy results are under `logic/build/pipeline_parameter_variant_20261012`;
fault-injection results are under `logic/build/pipeline_negative_20261012`.
These ignored artifacts record input, executable and SDK hashes. This is
functional simulation evidence; physical timing and hardware behavior remain
separate acceptance stages.
