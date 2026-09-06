# Facial V2 FPGA Project Memory

Last updated: 2026-09-06 (Asia/Seoul)

## Purpose and hardware

- Target: AGM AG32VH407VGT6 FPGA SoC, built with AGM/Supra `af.exe` tools.
- Synthesis/mapping: AGM Yosys plus `sv2v` preprocessing.
- Application: three simultaneous DVP cameras for a VR facial tracker (left eye, right eye, lower face).
- Each DVP camera can run at up to 14 MHz PCLK.
- Current clocks in `board.ve`: MCU/AHB SYSCLK = 160 MHz; FPGA image BUSCLK = 80 MHz. They are phase-related PLL outputs at a 2:1 ratio.

## Current data path

Per camera:

```text
DVP capture
  -> JPEG-LS-style MED spatial DPCM + NEAR quantization
  -> 16-bit-limited Rice encoder (RICE_VAR16, including escape coding)
  -> BITPACKER16_VAR16
  -> BUSCLK-to-SYSCLK bundled-data CDC
  -> per-camera M9K-backed 18-bit FIFO (16-bit payload + frame_end)
```

The three SYSCLK streams feed `AHB_MEM16x3_MASTER`, which round-robins complete 16-bit words onto the AG32 AHB-Lite SRAM interface and tolerates arbitrary `HREADYOUT` stalls.

## Clock domains and throughput

- DVP capture begins in each camera PCLK domain.
- DPCM, Rice, and bitpacker run at BUSCLK = 80 MHz.
- Packed words cross to SYSCLK = 160 MHz through `BUS_TO_SYS_WORD_CDC`.
- AHB and the output FIFOs run at SYSCLK.
- Rice output is capped at 16 bits, so the aggregate absolute worst case is about 42 Mwords/s for three 14 MHz cameras. SYSCLK and the BRAM FIFOs provide ample average throughput margin; FIFO storage is retained to absorb unpredictable SRAM/AHB stalls.
- The original DPCM implementation dropped 6,913 of 50,176 pixels at 80 MHz. Merging one MED processing state while retaining the required synchronous-M9K `LOAD` state made it lossless at 80 MHz.
- Do not remove the DPCM `LOAD` state: an experiment doing so changed the compressed stream even at 96 MHz.

## BRAM layout

The active four-M9K physical arrangement is intentionally clock-domain separated:

```text
M9K1: cam2 line buffer
M9K2: cam0 + cam1 line buffers
M9K3: cam2 output FIFO
M9K4: cam0 + cam1 output FIFOs
```

This avoids sharing one physical M9K between BUSCLK DPCM traffic and SYSCLK AHB traffic.

The Icarus-compatible RAM model in `logic/sim/alta_ram9k_icarus.sv` was adapted from AGM's `alta_sim.v`. Use it for default M9K/AHB regression tests.

## AHB design details

- Source: `logic/rtl/ahb_mem16x3_master.sv`.
- SRAM base: `0x20010000`.
- Chunk size: 1,400 bytes by default, 15 chunks per camera region.
- AHB transfer size: 16-bit halfword.
- Address and data phases are registered and held through `HREADYOUT=0` stalls.
- Camera offsets are separate explicit high/low registers to avoid a wide carry chain and indexed read/modify/write muxes.
- FIFO read addresses are registered before enabling the M9K read.
- FIFO `mem_empty` and `mem_full` are registered. The FIFO operation pipeline guarantees at least one cycle between a pointer update and another dependent command, so the registered flags remain functionally safe while removing equality trees from immediate M9K/clock-enable control paths.
- An extra write-address reservation stage was tested and rejected: it slightly improved SYSCLK in one fit but reduced BUSCLK below target and consumed more routing resources.
- `frame_end` is stored in bit 16 of each 18-bit FIFO entry. A completed AHB word with `frame_end` toggles the corresponding `cam_frame_endN` GPIO-visible signal.
- Chunk interrupts are independent toggles generated after each 1,400-byte chunk.

## Functional verification

Run:

```powershell
./scripts/run_regression.ps1
```

Generated simulation products go only to `logic/build/sim/`; `logic/sim/` contains source files only.

Current regression coverage and last passing results:

- Vendor-M9K layout test: pass.
- AHB randomized held-valid/stall test: pass (2,000 words/camera in the standard suite).
- Extended AHB wrap/stall stress: pass at 11,000 words/camera.
- Full DVP -> DPCM -> Rice -> bitpacker -> CDC -> M9K FIFO -> AHB test: pass.
- Exact JavaScript/RTL packed-stream comparison: 10,132 words identical.
- 80 MHz DPCM test: 50,176 residuals, 10,132 packed words, no dropped pixels, exact reference match.

Reference/test utilities are in `logic/sim/`; real image datasets and golden outputs are in `testdata/`.

## Timing status

Functional correctness is established, but timing closure at 160 MHz is highly placement-sensitive because logic utilization is approximately 96-98% depending on the fit.

- Best observed route: SYSCLK Fmax 166.113 MHz, BUSCLK Fmax 97.561 MHz, SYSCLK setup slack +0.230 ns. This proved 160/80 can close, but that exact result was overwritten before per-seed result isolation was introduced.
- Current main `logic/board.bin` is NOT guaranteed timing-clean. The latest main report before isolated seed trials was SYSCLK 157.679 MHz with -0.092 ns slack and BUSCLK 99.443 MHz.
- Do not program or publish a bitstream merely because `af.exe` exits successfully. Inspect `alta_db/fmax.rpt` and require SYSCLK >= 160 MHz and BUSCLK >= 80 MHz.

Explicit isolated seed results so far:

| Seed/configuration | SYSCLK Fmax | BUSCLK status |
| --- | ---: | --- |
| seed 1, retry 1 | 138.370 MHz | pass (86.618 MHz) |
| seed 42, retry 1 | 135.501 MHz | pass (90.050 MHz) |
| seed 888, retry 1 | 143.699 MHz | pass (96.172 MHz) |
| seed 666, retry 5 (main run) | 155.909 MHz | pass (82.467 MHz) |
| seed 888, retry 5 | 99.691 MHz | fail (63.091 MHz) |

AGM behavior discovered:

- `SEED` is set once with `set_seed_rand $SEED`.
- `--retry N` becomes `place_and_route_design -retry N`; it does not visibly assign another `SEED`, but internal retries perturb the physical solution heavily.
- For reproducible comparisons, use an explicit nonzero seed and `--retry 1`, with one isolated result directory per seed.
- Seed directories live at `logic/build/seed_<N>/` and are ignored by Git.

## Build and utility scripts

- `scripts/prepare_logic.ps1`: PlatformIO Prepare LOGIC; regenerates PLL/top-level board files after editing `board.ve`.
- `scripts/map_logic.ps1`: generates `logic/build/gen.v` with `tools/sv2v.exe`, then runs AGM/Yosys mapping through `scripts/map_design.tcl`.
- `scripts/fit_logic.ps1 -Seed N`: main deterministic fit; default seed is 666 and retry is 1.
- `scripts/fit_seed.ps1 -Seed N`: isolated deterministic seed trial written under `logic/build/seed_N/`.
- `scripts/simulate.ps1`: simulation wrapper.
- `scripts/run_regression.ps1`: full functional regression.
- `scripts/build_and_test.ps1`: prepare -> map -> fit -> simulation.
- `scripts/fit_seed_666.cmd` and `fit_seed_888.cmd`: Windows CMD seed wrappers, both using retry 1.

PlatformIO may need permission to write `C:\Users\user\.platformio\platforms.lock`. A sandboxed agent must run Prepare LOGIC with appropriate external permission; this is an environment restriction, not a project failure.

## Repository organization

```text
logic/rtl/        synthesizable SystemVerilog
logic/sim/        testbench/model/reference source files only
logic/build/      generated sv2v, simulation, and isolated seed products
scripts/          build, map, fit, and regression entry points
tools/            sv2v executable and pin-map HTML
testdata/         source images, PGM/HEX data, and golden streams
```

The root `.gitignore` excludes PlatformIO state, Node dependencies, generated AGM products, simulation outputs, isolated seed outputs, local captures, `sv2v.exe`, and timestamped pin-map backups.

Approved legacy cleanup already performed:

- Deleted root `conv.js`, `test.js`, `cat110.jpg`, `cat_96.png`, `image.hex`, `out.bin`, and `test.webp`.
- Deleted obsolete `dvp_input.sv`, `ahbdma_input.sv`, `sim_main.sv`, old AHB DMA/legacy sources, old bitpacker, and old generated simulator files.
- Moved RTL from `logic/src` to `logic/rtl` and removed the empty old directory.

## Important cautions and next work

- The working tree contains a large uncommitted directory reorganization plus RTL/build changes. Do not use `git reset`, `git checkout --`, or otherwise discard it.
- Before the next commit, review moves/deletions carefully and stage the new `logic/rtl`, `logic/sim`, `scripts`, `tools`, `.gitignore`, `PROJECT_MEMORY.md`, and `AGENTS.md` paths together so Git records renames cleanly.
- Continue deterministic seed search with `scripts/fit_seed.ps1 -Seed N`. Promote a seed only after both SYSCLK and BUSCLK meet constraints and regression still passes.
- The recurring SYSCLK critical paths have moved among AHB channel-offset rollover logic and FIFO pointer/full/empty/M9K control. Further RTL optimization should target the reported path for a fixed mapped netlist rather than assuming one permanent bottleneck.
- Some comments in `bitpacker.sv` still mention the old 96 MHz clock. Treat `board.ve` and this memory as authoritative; clean those comments during the next RTL documentation pass.
- External transport to ESP32-C5 (target at least 40 Mbps, likely SPI) and PC-side decoder are future work, not implemented here.

