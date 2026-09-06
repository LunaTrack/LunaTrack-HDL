# Facial V2 FPGA Project Memory

Last updated: 2026-09-07 (Asia/Seoul)

## Purpose and hardware

- Target: AGM AG32VH407VGT6 FPGA SoC, built with AGM/Supra `af.exe` tools.
- Synthesis/mapping: AGM Yosys plus `sv2v` preprocessing.
- Application: three simultaneous DVP cameras for a VR facial tracker (left eye, right eye, lower face).
- Each DVP camera can run at up to 14 MHz PCLK.
- Current clocks in `board.ve`: MCU/AHB SYSCLK = 160 MHz; FPGA image BUSCLK = 80 MHz. They are phase-related PLL outputs at a 2:1 ratio.

## Current repository state

- Current branch is `main`; this memory was refreshed after the PIN-56 timing batch promotion described below.
- The timing/RTL consolidation is in the preceding commit `22dc99d` (`Consolidate timing-optimized facial pipeline`). The old `ahb-skid-cdc-redesign` branch still points to that preceding commit.
- The repository is on `main`, but the working tree currently contains intentional uncommitted RTL, board-map, transport, test, documentation, and helper-script changes from the recent handoff. Generated AGM/build outputs remain local and ignored; do not discard the uncommitted work.
- The cleanup removed 153 files from Git tracking without deleting their local copies. `git ls-files -ci --exclude-standard` currently reports zero tracked files that match `.gitignore`.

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

Current regression coverage and latest passing results:

- Vendor-M9K layout test: pass.
- AHB randomized held-valid/stall test: pass (11,000 words/camera, including the per-camera address-wrap range).
- Extended AHB wrap/stall stress: pass at 11,000 words/camera.
- Three-camera DVP -> DPCM -> Rice -> bitpacker -> CDC -> M9K FIFO -> AHB test: pass; independent camera streams produced 10,132 / 9,956 / 10,005 words and one frame marker each.
- Exact JavaScript/RTL packed-stream comparison: all three camera streams identical to their independent references.
- 80 MHz DPCM test: 50,176 residuals, 10,132 packed words, no dropped pixels, exact reference match.
- Sustained three-camera AHB stress: pass at PERIOD=16 and PERIOD=12 with registered-M9K modeling, randomized stalls, and a deterministic 64-cycle stall burst.

Reference/test utilities are in `logic/sim/`; real image datasets and golden outputs are in `testdata/`.

## Timing status

Functional correctness is established, but timing closure at 160 MHz is highly placement-sensitive because logic utilization is approximately 96-98% depending on the fit.

- Historical timing results: an earlier route reached SYSCLK 166.113 MHz / BUSCLK 97.561 MHz with +0.230 ns SYSCLK setup slack, and an older main fit reported 157.679 MHz / 99.443 MHz. These results belong to earlier fit/topology states and should not be confused with the current promoted image.
- Do not program or publish a bitstream merely because `af.exe` exits successfully. Inspect `alta_db/fmax.rpt` and require SYSCLK >= 160 MHz and BUSCLK >= 80 MHz.
- Historical final single-clock-buffer verification (2026-09-06): Prepare LOGIC passed, mapping passed, the AG32 firmware build passed, and the then-current regression run reported the expected M9K/AHB/end-to-end results. The historical seed-9 retry-0 fit with affinity `0xF` recognized one XCLK GCLK (`dvp0_xclk_out_data_gclk_outclk`) but failed routing with 81 unresolved overflows. That seed-9 failure and the earlier “no timing-approved image” conclusion preceded the timing batch described below.
- Historical timing-approved candidate for the previous package map (2026-09-06): the controlled parallel batch `logic/build/timing_batch_final_topology_batch1/` produced three passing routes. The selected `seed42_base` result reached SYSCLK Fmax 167.168 MHz, BUSCLK Fmax 83.029 MHz, and SYSCLK setup slack +0.456 ns. Its `board.bin`, `board_batch.bin`, `board.inc`, and `board_routed.v` were promoted into the `logic/` root by `scripts/promote_timing_binary.ps1`. The promoted `board.bin` SHA-256 is `4C622B77CE850D02932D32FA3E00EE4782D1F0A152C7A83448BF9202D4DC96CD`; provenance is in the ignored `logic/board.bin.source.json`.
- The CSN relocation to PIN 56 changes the package map, so the older PIN-38 image is not valid for the current source map. The current map was remapped successfully with `af_map`, then searched with 12 explicit configurations, three concurrent jobs, retry 0, and no affinity restriction.
- Current timing-approved candidate for the PIN-56 map (2026-09-07): `logic/build/timing_batch_csn56_maprerun/seed42_base/` reached SYSCLK Fmax 164.312 MHz / BUSCLK Fmax 91.349 MHz with reported worst setup slack +0.164 ns. Its `board.bin`, `board_batch.bin`, `board.inc`, and `board_routed.v` were promoted into `logic/` by `scripts/promote_timing_binary.ps1`. The promoted `logic/board.bin` SHA-256 is `F43672791DD2F8FCCDB4D8A4E82AC06B9E914C5F050D79975FE83B006696A9B4`; provenance is in the ignored `logic/board.bin.source.json`.
- The current promoted image has a timing-qualified source report for the current PIN-56 map, but it has not yet been revalidated by a fresh full regression or hardware bring-up. Treat it as the current timing candidate, not final deployment approval.

Historical isolated seed results:

| Seed/configuration | SYSCLK Fmax | BUSCLK status |
| --- | ---: | --- |
| seed 1, retry 1 | 138.370 MHz | pass (86.618 MHz) |
| seed 42, retry 1 | 135.501 MHz | pass (90.050 MHz) |
| seed 888, retry 1 | 143.699 MHz | pass (96.172 MHz) |
| seed 666, retry 5 (main run) | 155.909 MHz | pass (82.467 MHz) |
| seed 888, retry 5 | 99.691 MHz | fail (63.091 MHz) |
| seed 9, retry 0, process affinity `0xF`, isolated run 1 | 173.250 MHz | pass (101.616 MHz), setup slack +0.478 ns; historical result |
| seed 9, retry 0, process affinity `0xF`, isolated run 2 | 171.556 MHz | pass (97.962 MHz), setup slack +0.421 ns; historical result |

Previous package-map controlled timing batch (historical):

| Configuration | SYSCLK Fmax | BUSCLK Fmax | Result |
| --- | ---: | ---: | --- |
| `seed42_base` | 167.168 MHz | 83.029 MHz | selected and promoted |
| `seed42_advanced_default` | 161.264 MHz | 86.987 MHz | pass |
| `seed666_base` | 160.875 MHz | 89.166 MHz | pass |

The previous-package-map batch used 12 explicit configurations, three concurrent jobs, retry 0, and no affinity restriction. Nine configurations routed successfully; three met both clock constraints, and the strongest worst-clock margin was `seed42_base` at 3.029 MHz.

Current PIN-56 controlled timing batch (`logic/build/timing_batch_csn56_maprerun/`):

| Configuration | SYSCLK Fmax | BUSCLK Fmax | Result |
| --- | ---: | ---: | --- |
| `seed42_base` | 164.312 MHz | 91.349 MHz | selected and promoted |
| `seed42_advanced_default` | 163.026 MHz | 86.289 MHz | pass |
| `seed9_aggressive_default` | 161.160 MHz | 97.172 MHz | pass |

Nine configurations produced timing reports; three met both clock constraints and three ended in routing/resource failure without an `fmax.rpt`. The no-report cases included unavailable GCLK resources for `sys_resetn` and final routing overflows ranging from 4 to 112. Rerunning `af_map` before this batch improved both route completion and the best timing result compared with the previous PIN-56 batch.

AGM behavior discovered:

- `SEED` is set once with `set_seed_rand $SEED`.
- `--retry N` becomes `place_and_route_design -retry N`; it does not visibly assign another `SEED`, but internal retries perturb the physical solution heavily.
- Explicit seeds, retry 0, isolated result directories, and fixed affinity are useful for documenting comparisons, but they do not guarantee deterministic AGM placement/routing. Repeated current-topology runs with the same seed and affinity produced materially different timing and routing outcomes.
- The old two-pass seed-9/affinity-`0xF` reproducibility result is historical and must not be applied to the modified final topology.
- `logic/af_batch.tcl` uses `JOBS` to launch independent complete fits in parallel and randomly selects values from its configuration lists. This is useful for stochastic timing search, but it is not a deterministic replay mechanism.
- `fit_seed_affinity.cmd` accepts `seed result_dir retry affinity_mask`; it uses `start /affinity` and preserves the AGM license/PATH setup by invoking the existing `af_cmd.bat`.
- All generated timing results now live under the fully ignored `logic/build/` tree. The controlled batch driver records its manifest, per-fit configuration, logs, reports, and summary there.

## Build and utility scripts

- `scripts/prepare_logic.ps1`: PlatformIO Prepare LOGIC; regenerates PLL/top-level board files after editing `board.ve`.
- `scripts/map_logic.ps1`: generates `logic/build/gen.v` with `tools/sv2v.exe`, then runs AGM/Yosys mapping through `scripts/map_design.tcl`.
- `scripts/fit_logic.ps1 -Seed N`: main deterministic fit; default seed is 666 and retry is 1.
- `scripts/fit_seed.ps1 -Seed N [-ResultTag tag] [-Retry N]`: isolated deterministic seed trial written under `logic/build/seed_N[_tag]/`; it defaults to retry 1 and forwards the result directory using Tcl-safe path separators.
- `scripts/fit_seed_affinity.cmd seed result_dir retry affinity_mask`: Windows affinity-controlled fit wrapper; the affinity mask defaults to `1` if omitted.
- `scripts/fit_timing_batch.ps1`: controlled stochastic timing search based on `logic/af_batch.tcl`; launches explicit seed/setting configurations concurrently, defaults to three jobs with no affinity restriction, isolates each result, and writes a CSV summary.
- `scripts/promote_timing_binary.ps1`: validates batch `fmax.rpt` files, selects the passing candidate with the strongest worst-clock margin, and copies `board.bin`, `board_batch.bin`, `board.inc`, and `board_routed.v` into `logic/`; writes ignored provenance to `logic/board.bin.source.json`.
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

The root `.gitignore` excludes PlatformIO state, Node dependencies, all generated AGM/build products under `logic/build/`, root board products, simulation outputs, local captures, `sv2v.exe`, and timestamped pin-map backups.

Approved legacy cleanup already performed:

- Deleted root `conv.js`, `test.js`, `cat110.jpg`, `cat_96.png`, `image.hex`, `out.bin`, and `test.webp`.
- Deleted obsolete `dvp_input.sv`, `ahbdma_input.sv`, `sim_main.sv`, old AHB DMA/legacy sources, old bitpacker, and old generated simulator files.
- Moved RTL from `logic/src` to `logic/rtl` and removed the empty old directory.
- Removed all previously tracked files matching `.gitignore` in commit `1afd3b0`; local copies of generated outputs and dependencies were retained.

## Important cautions and next work

- The current branch is `main` with intentional uncommitted work; do not use `git reset`, `git checkout --`, or otherwise discard it.
- Continue timing search with `scripts/fit_timing_batch.ps1` when more margin is needed. Treat AGM results as stochastic; promote only a complete candidate whose own `fmax.rpt` meets both clock constraints, then run the full regression before deployment.
- Keep generated AGM outputs, board products, simulation captures, and local dependencies untracked. If a generated artifact is needed for handoff, record its source/configuration and timing report rather than bypassing `.gitignore`.
- The Windows PowerShell version of `scripts/run_regression.ps1` has a known reliability issue: `>` can make `sv2v` output UTF-16LE, causing Icarus compile failures while stale `.vvp` files may still print old PASS lines. Fix or bypass that encoding/exit-status issue before treating a fresh regression result as valid.
- The recurring SYSCLK critical paths have moved among AHB channel-offset rollover logic and FIFO pointer/full/empty/M9K control. Further RTL optimization should target the reported path for a fixed mapped netlist rather than assuming one permanent bottleneck.
- Some comments in `bitpacker.sv` still mention the old 96 MHz clock. Treat `board.ve` and this memory as authoritative; clean those comments during the next RTL documentation pass.
- External transport to ESP32-C5 is implemented on the AG32 side as described below. ESP32-C5 firmware and final PCB clock-buffer routing remain separate bring-up work.

## AG32 ↔ ESP32-C5 transport

- The transport uses the AG32 FlashSPI1 hard peripheral as a 20 MHz QIO master (`SYSCLK / 8`). Do not add FPGA SPI logic; the FPGA continues to fill the existing three 15-chunk, 1,400-byte SRAM rings and emit `cambuf_intN` toggles.
- Each SPI record is exactly 1,420 bytes: a 20-byte little-endian v1 header followed by the unmodified 1,400-byte FPGA chunk. Header fields are magic `0xC532`, version, stream ID, capture epoch, flags, sequence, payload length, frame ID, frame flags, and CRC-32/ISO-HDLC. The frame ID identifies the frame at the start of the chunk; frame flags report an end toggle or capture start. Because GPIO does not reveal the byte offset of an end, the decoder—not the MCU—assigns any remainder of that chunk to the next frame and derives frame-relative chunk ordinals. See `docs/AG32_ESP32C5_TRANSPORT.md` and `src/transport_protocol.h` for the authoritative wire format.
- AG32 sends C5 SPI Slave HD QIO `Wrdma` command `0xA3`, a required zero address byte, five QIO header phases, and one final QIO DMA phase sourced directly from the FPGA-written SRAM payload. It then issues `WR_DONE` command `0x07`. The payload is never copied into an AG32 staging buffer.
- `src/ag32_transport.c` owns the round-robin source queues, per-stream sequences, capture epochs, CRC generation, SPI phase/DMA setup, COBS UART1 framing, status counters, and idempotent AG32-side control replies. `src/example.c` is now the transport service loop.
- C5 is the supervisor: use ESP-IDF SPI Slave Half Duplex QIO on SPI2, an initial pool of eight word-aligned 1,420-byte DMA receive buffers, and active-high READY only when at least two usable descriptors remain. Forward valid records to the PC as one UDP payload with custom pbufs; one internal Wi-Fi TX copy is accepted. C5/PC code lives outside this repository.
- UART1 is 921600 baud, 8-N-1, COBS-framed with CRC-16/CCITT-FALSE. Supported phase-1 commands are HELLO, STATUS, CONFIGURE_CAPTURE, START, STOP, and RESTART. A PC sequence loss must cause reliable UDP `RESTART_CAPTURE`, C5 READY deassertion, a new capture epoch, and decoder reset; do not silently continue a variable-length compressed stream after loss.
- FlashSPI1 uses GPIO0_4..7 for IO0..3, GPIO4_7 for SCK, and GPIO5_0 for CSN. The current package map keeps IO0..3 on PIN_51..PIN_54, SCK and CSN on PIN_55/PIN_56, UART1 TX/RX on PIN_40/PIN_42, and active-high C5 READY on GPIO3_0/PIN_44. The six SPI signals are intentionally contiguous to simplify the PCB escape and controlled-impedance routing at 20 MHz QIO.
- PCB SI guidance for the contiguous SPI block: use a solid ground reference, keep SCK/IO0..IO3 closely length-matched, add optional AG32-end source damping (22--33 ohm for SCK/QIO and 22--47 ohm for CSN), and keep the bus away from camera clocks. Place the external camera XCLK buffer close to PIN_88 and route its three outputs with a continuous reference and approximately matched lengths.
- GPIO4 is reserved for `cambuf_int0..2` on bits 1..3. GPIO9 carries `cam_frame_end0..2` on bits 0..2 and `cam_stabilized` on bit 3; GPIO4.4..6 are unused and GPIO4.7 remains reserved for FlashSPI1 SCK. The frame-end toggles retain the existing MCU-side frame ID/flag behavior.
- `PLL_CLKOUT4` drives only `dvp0_xclk` on package pin 88 as the input to a PCB clock buffer; `dvp1_xclk` and `dvp2_xclk` are unassigned in the FPGA map. There is no RTL XCLK fanout. The external buffer drives all three camera XCLK inputs, while the existing `src/example.c` runtime PLL_CLKOUT4 divider logic remains authoritative. PARLIO package assignments and RTL ports were removed.
- Final RTL/wrapper state: `logic/rtl/main.sv` has no XCLK or PARLIO ports/fanout. The ignored generated wrapper `logic/facial_v2.v` matches `logic/facial_v2_tmpl.v` and connects only `dvp0_xclk_out_data/en` to the single `dvp0_xclk` package pin; the external PCB buffer is responsible for fanout to all cameras.
- `AG32_C5_BOARD_PINMAP_READY` is enabled for the current `board.ve` map, and `AG32_C5_ReadyIsAsserted()` reads GPIO3_0 directly. No FPGA SPI logic or compression algorithm was added.
- The target remains at least 40 Mbps sustained lossless AG32→C5 payload. Acceptance requires protocol vectors, C5 descriptor/ownership and Wi-Fi-backpressure tests, deliberate UDP-loss epoch recovery, and an extended three-camera hardware run at 1/5/10/20 MHz with logic-analyzer traces. After any pin/mapping change, run Prepare LOGIC, mapping, a deterministic timing fit, and inspect both SYSCLK and BUSCLK Fmax before using `board.bin`. The current PIN-56 image is timing-qualified and promoted, but still requires a fresh full regression and hardware bring-up acceptance; the previous PIN-38 timing image must not be reused.

