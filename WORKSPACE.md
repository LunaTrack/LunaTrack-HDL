# Facial Tracker Integration Workspace

This checkout remains the authoritative AG32 FPGA/MCU repository. The pre-board components below evolve the shared protocol and hardware design without moving or rewriting the verified AG32 project.

| Directory   | Purpose                                                |
| ----------- | ------------------------------------------------------ |
| `protocol/` | Versioned cross-device contract and canonical vectors. |
| `hardware/` | KiCad inputs, release review, and bring-up record.     |

## Target device

The target is the AGM AG32VH407VGT6: an RV32 MCU plus an AGRV2K FPGA fabric
(LUT4 based, about 2,112 slices, four M9K blocks) with no hardware multiplier,
divider or DSP blocks. The codec therefore avoids runtime division and
multiplication (the quantizer is a ROM). The fabric is small enough that logic
density limited earlier designs; timing results are placement-sensitive.

AG32 SRAM spans `0x20000000`-`0x2001FFFF` (128 KiB). The lower 64 KiB belongs
to the MCU and the upper 64 KiB (`0x20010000` onward) holds the three FPGA
camera rings; `linker/sram_fpga_reserved.ld` enforces this split. The FPGA is an
AHB master writing to that SRAM; the MCU DMA (PL080-style, SPI channel 0 and CRC
channel 1) reads the chunks out.

## Pre-board verification

- `npm run test:protocol` validates the Node/AG32-compatible vectors.
- `./scripts/regression.sh` remains the AG32 FPGA/codec regression.

## Current FPGA build

The active three-camera codec and AHB writer run entirely on SYSCLK at
160 MHz. Camera PCLK inputs remain asynchronous and constrained to 14 MHz;
BUSCLK is intentionally absent. The pipeline is LIFECYCLE, per-camera DVP
capture, a shared DPCM (MED predictor and non-uniform quantizer), RICE3_PIPELINE,
BITPACKER3_PIPELINE, PACKER16_32 and AHB_PIPELINE. Codec constants live in
`logic/rtl/common.sv` (currently the nu3357 quantizer with NEAR=3, K=0,
FRAME_SIZE=224).

Three M9K blocks are used: the inferred DPCM line buffer, the NEAR
quantization ROM and the AHB 256x36 FIFO. The bitpacker is a shift pipeline
with no ROM. The AHB FIFO enables both of its M9K output registers, and the
NEAR ROM has an output register. The production FPGA exposes no capture AHB
slave registers; the MCU controls capture through GPIO (see `board.ve` and
`docs/AG32_ESP32C5_TRANSPORT.md`).

AGM's tool scripts (`logic/af_*.tcl`) and `logic/board.qsf` are not in this
repository. `scripts/prepare_logic.sh` generates them from the installed AGM tool,
so run it once before mapping or fitting in a new clone.

Run `scripts/prepare_logic.sh`, then `scripts/regression.sh`, then
`scripts/map_logic.sh`. Save the passing
regression output and supply it with `scripts/fit_batch.sh --regression-log <log-path>`.
The batch keeps the original 24-setting matrix and adds 12 skew, hold,
fitting and effort alternatives. It defaults to 36 explicit-seed fits,
eight concurrent processes and retry 3, each with a private frozen netlist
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
