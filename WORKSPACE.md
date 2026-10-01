# Facial Tracker Integration Workspace

This checkout remains the authoritative AG32 FPGA/MCU repository. The pre-board components below evolve the shared protocol and hardware design without moving or rewriting the verified AG32 project.

| Directory | Purpose | Board required? |
| --- | --- | --- |
| `protocol/` | Versioned cross-device contract and canonical vectors. | No |
| `c5/` | ESP-IDF skeleton and portable protocol library. | Only for SPI/Wi-Fi drivers |
| `pc/` | Windows receiver core and future Tauri UI. | No for unit tests |
| `hardware/` | KiCad inputs, release review, and bring-up record. | No |

Pre-board work must not claim that C5 SPI Slave HD, Wi-Fi forwarding, or end-to-end capture is validated. Those are hardware-backed milestones.

## Pre-board verification

- `npm run test:protocol` validates the Node/AG32-compatible vectors.
- Compile `c5/host_tests/protocol_selftest.c` with
  `c5/components/facial_protocol/facial_protocol.c` for the portable C5
  library vectors.
- `cargo test --manifest-path pc/Cargo.toml` validates the Rust receiver
  core, including continuity faults that require `RESTART_CAPTURE`.
- `./scripts/regression.sh` remains the AG32 FPGA/codec regression.

## Current FPGA build

The active three-camera codec and AHB writer run entirely on SYSCLK at
160 MHz. Camera PCLK inputs remain asynchronous and constrained to 14 MHz;
the retired BUSCLK pipeline and its dedicated tests have been removed.

State registers use ordinary `always_ff` load enables; synthesis may choose
CE or data muxes. The bitpacker control/context ROM uses one packed M9K
with its internal output registers replacing the former S0 control FFs,
so its camera recurrence and latency stay unchanged. Length >8 is decoded
in the existing ingress stages. NEAR=2 quantization uses its separate M9K
with an output register and five preclamped reconstruction candidates in
four stages. Its registered result drives line-buffer writeback directly,
keeping physical read-to-write latency at ten clocks. The AHB FIFO also uses its M9K internal output FFs, preserving
the previous read-delivery schedule. All four M9Ks remain occupied.
MED forwards a matching same-edge reconstruction commit into its A input.
Its three A contexts are packed fixed lanes so memory_dff does not collapse
the MED input sampling registers through write-first memory forwarding.
Equal-rate camera arbitration can compress the eleven-clock CDC spacing
to nine clocks at RAM reads. Regression checks the actual context dependency,
two outstanding adjacent-column accesses, and aligned/staggered/near-wrap
camera phases rather than requiring every write to precede the next read.

Run `scripts/regression.sh` before preparing and mapping with
`scripts/prepare_logic.sh` and `scripts/map_logic.sh`. Save the passing
regression output and supply it with `scripts/fit_batch.sh --regression-log <log-path>`.
The batch keeps the original 24-setting matrix and adds 12 skew, hold,
fitting and effort alternatives. It defaults to 36 explicit-seed fits,
six concurrent processes and retry 3, each with a private frozen netlist
and database. `-Count` and `-Jobs` remain available. The active shell batch
  intentionally does not expose fixed CPU affinity because it did not establish
  deterministic AGM results.
Results include per-candidate `summary.json`, final timing
reports and `batch_summary.csv`. A passing candidate needs SYSCLK >=160 MHz,
all camera clocks >=14 MHz, nonnegative setup/hold and no tool/routing errors.
The batch preserves `logic/board.bin`; image selection is a separate step.

Use `scripts/promote_logic.sh --batch-directory logic/build/<batch>` to select
a qualified batch candidate, or `--fit-directory logic/build/<fit>` to qualify
one standalone fit. Add `--validate-only` to check the candidate without copying
artifacts; replacing existing production artifacts requires `--force`.
For a headless standalone image, explicitly add `--headless`; its
`fit_config.json` must confirm production binary isolation before camera PCLK
qualification is omitted.
`--headless --force` intentionally installs the qualified test image into
`logic/`; use `--headless --validate-only` when only checking a headless result.
