# Facial V2 FPGA Project Memory

## Memory writing convention

Write readable full sentences. Separate words and metrics from their units.
Put exact paths, symbols, hashes, and commit IDs in backticks. Do not compress
prose by deleting spaces or joining prose to `PASS`, status values, or commit
IDs. When shortening a checkpoint, remove repetition or use concise sentences;
never delete word boundaries or copy compressed internal handoff shorthand into
this file. Read back every changed section before finishing.

The 2026-10-04 readability repair corrects checkpoint text that was authored
without proper word spacing. Git history confirms this was not an encoding or
newline-conversion problem. Historical results and provenance remain unchanged.


Archived history lives in [PROJECT_MEMORY_ARCHIVE.md](PROJECT_MEMORY_ARCHIVE.md).
Open it only to investigate why an old decision was made; it is stale.

## Current checkpoint — 2026-10-18

Current sources of truth: `logic/rtl/*.sv` (constants in `logic/rtl/common.sv`:
NEAR=3, K=1, FRAME_SIZE=224), `WORKSPACE.md`, `docs/SHARED_IMAGE_CODEC.md`,
`docs/AG32_ESP32C5_TRANSPORT.md`, `protocol/v2/DATA_RECORD.md`,
`docs/VERILATOR_SIMULATION.md` and the 2026-10-12/13 records in
`docs/verification/`.

- Pipeline: LIFECYCLE, DVP capture, shared DPCM, RICE3_PIPELINE,
  BITPACKER3_PIPELINE, PACKER16_32, AHB_PIPELINE, all on SYSCLK 160 MHz.
  Camera PCLKs are asynchronous at 14 MHz. BUSCLK does not exist.
- The headless/bench test image (`logic/test`, `src/bench`, `[env:bench]`,
  `*_headless_*` scripts, `--headless` fit/promote modes) was removed on
  2026-10-15. Its history remains in Git and in the archive.
- All firmware environments link with `linker/sram_fpga_reserved.ld`, which
  keeps the upper 64 KiB of SRAM (`0x20010000`) exclusive to the FPGA writer.
  It was previously named `bench_flash_rodata.ld` and used only by the bench.
- The local `logic/board.bin` (untracked, provenance in
  `logic/board.bin.source.json`) was promoted on 2026-10-29 from batch
  `timing_batch_timing_batch_camera_mask`, candidate `seed666_base` (15 of 36
  profiles passed). It adds the camera mask: `board.ve` GPIO9_3 to GPIO9_5
  (`camera_mask0..2`, MCU to FPGA, 1 leaves a camera out of the gate and of
  both capture acknowledgments in `LIFECYCLE`). Its `fmax.rpt` reports SYSCLK
  at 169.176 MHz and camera PCLKs at 149.656, 148.302 and 151.378 MHz. The
  previous bitstream (IR LED PWM pins, batch `timing_batch_ir_pwm`, 173.853 MHz)
  stays in its batch directory. Recheck the source record before flashing after
  any later RTL or pin change.
- The AG32 masks a camera that failed its bring-up, and one that completed no
  chunk within 500 ms of a START while others did (camera fault `NO_FRAMES`),
  whether or not it armed: a camera can give a VSYNC and no data, and the FPGA
  then acknowledges the START with it (bench, 2026-10-31);
  an unacknowledged START or STOP faults the epoch (`START_TIMEOUT`,
  `STOP_TIMEOUT`) instead of halting. Camera 1 of the bench board answers on
  SCCB but outputs no frames. The C5 treats only a device with no ready
  camera as a camera fault (setup mode); one or two bad cameras are left out
  of capture and the PC leaves them out of stall detection.
- `.vscode/launch.json` is a local, untracked debugger configuration. It holds
  developer-specific absolute paths and must not be committed.
- The 2026-10-18 pre-merge audit passed the functional regression with
  `SKIP_AG32_COMPAT=1`, the MCU host tests, the protocol and quantization
  tests, `scripts/lint_cpp.sh`, and the debug and release firmware builds. The
  AG32 SDK-model bench was not run because the SDK model was not installed.
- Deliberately removed tests (negative-control runner, fit/promote unit tests,
  verilator benchmark) are not to be restored.
- Since milestone M2 (`feature/production-firmware`, 2026-10-25) the default
  `ft::app::Application` runs the production path: XCLK, IR LED PWM
  (`src/led`), camera bring-up and parameters (`src/camera`, moved from
  `src/hw_test`), `TransportService` with UART control v2, and the nonblocking
  log ring (`src/log`) drained to the C5. `CaptureControl` (`src/app`) handles
  HELLO, `CONFIGURE_CAPTURE`, `SET_LOG_LEVEL` and the unsolicited frames. The
  hw-test env shares the camera driver and logs through the ring with the
  UART0 mirror on.
- PC-to-C5 UDP control version 2 (`protocol/v2/CONTROL_UDP.md`, vectors in
  `protocol/v2/control_golden_vectors.json`, checked by
  `tests/proto/test_control_v2.js`) replaces control v1 with discovery, key
  pairing, persistent sessions, HMAC-authenticated packets and no CRC. AG32
  The C5 firmware implements v2 with the amendment below (M3), and since M6
  (2026-10-27) so do the PC repository's protocol crate, client and
  simulator.
- Production firmware specification (2026-10-25, plan in
  `docs/PRODUCTION_FIRMWARE_PLAN.md`): control v2 was amended in place
  (configuration per `protocol/v2/CONFIG_PARAMS.md`, `DEVICE_INFO`,
  `DEVICE_ACTION`, update, `LOG`/`EVENT`, AES-CTR data encryption),
  `protocol/uart/CONTROL_UART.md` defines UART control v2, and
  `docs/FIRMWARE_UPDATE.md` covers the C5 update and SWD programming of the
  AG32. `npm run test:protocol` checks all vectors. The AG32 and C5 firmware
  implement them (M2 to M5).
- Hardware (PCB) design is finished and manufactured. Do not change anything
  under `hardware/` or `eda/` as part of software, RTL or documentation work.

## Working notes that remain valid

**AGM fitting.** `SEED` is set once with `set_seed_rand`. `--retry N` becomes
`place_and_route_design -retry N` and perturbs placement heavily without visibly
changing the seed. Explicit seeds, retry 0 and isolated result directories help
document comparisons but do not give deterministic placement or routing; fixed
CPU affinity was tried and removed. A single passing fit is not robustness
evidence. `logic/af_batch.tcl` runs independent complete fits in parallel with
randomized settings; it is a stochastic search, not a replay mechanism. Never
promote a bitstream because `af.exe` exited successfully: inspect `fmax.rpt`
(SYSCLK >= 160 MHz, all camera PCLK >= 14 MHz). A `clken_ctrl` or CE name in a
critical path does not prove the enable logic is the bottleneck; read the whole
path. Critical paths move between runs, so optimize the reported path of a fixed
mapped netlist rather than assuming one permanent bottleneck.

**Scripts** (shell entry points only; Python helpers live in `scripts/lib/`).
`prepare_logic.sh` regenerates PLL/top-level files after `board.ve` edits and
reapplies project-owned cleanup; `map_logic.sh` runs sv2v and AGM/Yosys mapping;
`fit_logic.sh --seed N` is one isolated fit under `logic/build/seed_N[_tag]`;
`fit_batch.sh` is the 36-profile batch; `promote_logic.sh` qualifies and installs
a candidate (`--validate-only`, `--force`); `regression.sh` is the functional
regression; `build_and_test.sh` chains prepare, regression, map and batch.
The full regression needs the SDK `alta_rv32` model through `AGRV_RV32_MODEL`
or `--alta-rv32-model-path`; `SKIP_AG32_COMPAT=1` runs only a diagnostic
subset. `--output-dir` must stay under `logic/build`.
PlatformIO may need permission to write `platforms.lock` under its home; that is
an environment restriction, not a project failure.

**Repository.** `logic/rtl` synthesizable RTL; `logic/sim` simulation sources
only; `logic/build` generated and ignored; `scripts`, `scripts/lib`,
`scripts/test`; `tools` (sv2v, pin-map HTML and its backups); `testdata`
(`pgm/` fixtures read by the regression, sweep tool); `src` MCU C++17;
`protocol`, `hardware`, `eda`. The C5 firmware and PC receiver moved to a
separate repository and are no longer part of this checkout. Generated AGM outputs, board
products, simulation captures and dependencies stay untracked. Git policy
(branches, `--no-ff` merges, policy changes on `main`) is in `AGENTS.md`.

**MCU notes.** `ASSERT`, `ASSERT_MSG` and `PANIC` stay active in release builds;
`DEBUG_ASSERT*` are debug-only (`src/include/assertions/assertion_handler.hpp`).
`PLL_CLKOUT4` drives only `dvp0_xclk` (package pin 88) into an external PCB
buffer that fans out to the three cameras; there is no RTL XCLK fanout. The
runtime divider in `src/clock/xclk_controller.cpp` derives the PLL source from
the live `CLKOUT0` SYSCLK divider. The CRC-32 software implementation in
`src/transport/protocol/protocol_codec.cpp` is the protocol reference and stays
while the CRC0/DMA hardware path is qualified. The transport target is at
least 40 Mbps sustained lossless AG32 to C5; hardware acceptance (CRC0
byte order, SPI/DMA throughput, C5 reception, camera bring-up) remains open.

**MCU interrupt sharing.** The AG32 is single-core and `GPIO4_isr` (into
`TransportService::on_chunk_interrupt`) is the only interrupt that touches
transport state. The MCU code therefore uses no `std::atomic`: the fields the
ISR shares are grouped in one commented `volatile` block in
`src/include/transport/transport_service.hpp`, the ISR reads and writes them
freely, and main-loop code writes them only inside a `CriticalSection`. Keep
new ISR-shared state in that block under the same rule.

**MCU lint and host tests.** `scripts/lint_cpp.sh` checks clang-format and runs
clang-tidy with the AG32 RISC-V headers; `--fix` reformats. Its output is
empty when clean. `.clang-tidy` turns off `performance-no-int-to-ptr` and
`clang-analyzer-optin.core.FixedAddressDereference`, which on this MCU only
flag fixed register and SRAM addresses (SDK register macros such as `SYS->`,
the FPGA SRAM window, the flash loader mailbox); clangd showed them on every
`SYS->` line. `scripts/test/test_mcu_transport.sh` needs a C++17 host `g++`
such as the MSYS2 UCRT64 one; an older MinGW `g++` earlier on `PATH` fails to
build the tests.
