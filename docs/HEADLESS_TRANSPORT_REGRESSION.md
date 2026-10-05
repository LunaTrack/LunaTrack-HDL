# AG32 MCU component regression with a headless FPGA source

The headless image supplies repeatable camera-like data so the actual AG32 C++
capture lifecycle and transport components can be exercised without the camera
board. It is not an FPGA throughput qualification image. Its input source is a
fixed-interval halfword generator with a small configuration slave. The existing
`AHB_MEM32_PIPELINE` remains responsible for halfword pairing, buffering, AHB
transactions, SRAM ring addressing, and chunk/frame event publication.

## Build and run

Run from the repository root in the configured MSYS2 environment:

```sh
pio run -e bench
scripts/test/test_bench_rate.sh
scripts/test/test_bench_observer.sh
scripts/test/test_simple_producer.sh
scripts/run_headless_test.sh
```

The two RTL benches use Verilator `--binary --timing` by default. Select the
four-state Icarus path explicitly when needed:

```sh
scripts/test/test_simple_producer.sh --simulator icarus
scripts/run_headless_test.sh --simulator icarus
```

An unavailable selected simulator is an error; the scripts do not change
backends automatically.

On the Windows/MSYS2 UCRT64 host, Verilator 5.050 measured 21.603 seconds for
the producer script, compared with 103.025 seconds for Icarus. Verilator's
simulator report gave 20.045 seconds. The integrated eight-epoch Verilator run
measured 22.676 seconds with the earlier primary writer and 22.825 seconds
with the current shared writer; their simulator reports were 10.722 and
10.917 seconds. The Icarus integrated run on the earlier writer measured
198.334 seconds. These are full script wall times measured around each
command, including its build step. Icarus `vvp` does not report host wall time
in these logs. The output directories were reused, so these host-specific
measurements are evidence of the local test workflow, not clean-build
performance guarantees. The final Verilator run used the current shared writer;
the earlier Icarus and primary-writer timings are historical measurements.
Build-only payload mutation checks also made both backends fail on the retained
producer phase-cancellation assertion.

`scripts/test/test_bench_rate.sh` checks fixed-period rounding, range handling,
stream rate distribution, and the MCU register map. The observer test checks
the retained independent payload and CRC fixtures. The PlatformIO environment
builds the AG32 bench image and links the production transport components.

The headless FPGA image can be prepared and inspected separately:

```sh
scripts/prepare_headless_logic.sh
scripts/map_headless_logic.sh
scripts/fit_headless_logic.sh --seed 1016
```

Those commands produce source-specific reports and a test image. A successful
build or fit does not establish timing closure or hardware qualification. The
available headless FPGA image may not reach the MCU's intended SYSCLK; the MCU
prints the clock value it uses when it converts each requested rate. Keep the
production `logic/board.bin` separate from headless outputs. Production camera
PCLK requirements are a separate acceptance check.

Run `scripts/regression.sh` after functional RTL changes, including headless
changes. This
headless MCU regression uses the existing capture lifecycle, transport service,
software CRC reference, hardware CRC peripheral, FlashSPI/DMA path, and
`WR_DONE` command path. Host tests and RTL simulation verify functional
behavior; only a real AG32/board run exercises the peripheral and electrical
paths.

The default MCU run keeps the 38 and 40 Mbps requested total-payload profiles
continuous, with both balanced and 2:1:1 stream schedules. Optional continuous
48 and 60 Mbps profiles cover additional MCU load. Low-rate runs compare every
payload byte and exercise frame lengths of 701, 1400, and 1399 halfwords. The
default long profiles run for 300 seconds; optional and frame-boundary profiles
run for 60 seconds. `BENCH_LOAD_SECONDS`, `BENCH_OPTIONAL_SECONDS`, and
`BENCH_EPOCH_REPEATS` can shorten a local smoke run. A shortened run is useful
for checking integration but does not cover the configured full duration.

The MCU prints the requested total rate, quantized total rate, per-stream rate,
SYSCLK, and selected period each time it configures the source. The measured
complete-chunk rate later in the report is an end-to-end MCU transport metric;
it is not an exact readback of the source cadence.

## Fixed-interval source

Each source emission is one 16-bit halfword. The MCU computes the integer
interval from the actual `SYS_GetPLLFreq()` value and requested total payload
rate:

```text
period_cycles = round_nearest(16 * SYSCLK_Hz / requested_total_payload_bps)
actual_total_payload_bps = round_nearest(16 * SYSCLK_Hz / period_cycles)
```

The interval must be between 8 and 65,535 SYSCLK cycles. The rounded interval
is written directly. Rates too high or low to fit this range are rejected
before the MCU writes any configuration register. Rate quantization is expected
and reported. The FPGA emits at that fixed interval while capture is active.

The first active SYSCLK edge samples the final stopped-state period. The
producer's public halfword appears at active edge `N + 2`; the integrated
headless output buffer presents it to the AHB writer at `N + 3`. Subsequent
emissions are exactly `N` edges apart. STOP clears a buffered word the writer
has not accepted, while an accepted AHB transfer drains before writer reset.
The independent producer test checks this phase, reset cancellation, interval
boundaries, payload/frame positions and sequence wrap. The integrated test
checks the retained writer and GPIO lifecycle.

The balanced schedule gives one emission each to streams 0, 1, and 2 in a
three-slot cycle. The 2:1:1 schedule emits stream 0 twice for each emission to
streams 1 and 2. These schedules divide the configured total source rate as
1/3 per stream or 1/2, 1/4, and 1/4 respectively.

The payload remains the established deterministic pattern so the MCU observer
and independent fixtures remain valid. Each chunk contains 700 halfwords. At
halfword positions 0, 1, and 2 it emits `0xD000 | stream`,
`0xC000 | (chunk & 31)`, and
`0xA000 | (stream << 5) | (chunk & 31)`. At position `p` from 3 through 699 it
emits `seed(stream) XOR ((chunk & 31) << 8) XOR p`, with seeds `0x1D0F`,
`0x2A5B`, and `0x5A31`. The 8-bit chunk sequence wraps; the visible payload
pattern repeats every 32 chunks. No payload or CRC fixture regeneration is
needed for a source-cadence change.

## Headless configuration registers

The test-only slave starts at `0x60000000`. Firmware and FPGA image are built
together, without a versioned or backward-compatible ABI. The MCU caller
guarantees aligned 32-bit accesses and writes configuration only while capture
is stopped. The FPGA does not add independent alignment or lifecycle checks.

| Offset | Access | Value |
| --- | --- | --- |
| `0x00` | W | `PERIOD_CYCLES`, direct interval `N`, 8 through 65,535 |
| `0x04` | W | `STREAM_OPTIONS`: bit 0 selects 2:1:1; bits 15:8 set maximum chunks per stream, with 0 meaning unlimited |
| `0x08` | W | `FRAME_LAST0`, terminal halfword index for stream 0 |
| `0x0C` | W | `FRAME_LAST1`, terminal halfword index for stream 1 |
| `0x10` | W | `FRAME_LAST2`, terminal halfword index for stream 2 |
| `0x14` | W | `CLEAR_COMPLETED`, clears all completion counters; data is ignored |
| `0x18` | R | Stream 0 completed-chunk counter, zero-extended 20 bits |
| `0x1C` | R | Stream 1 completed-chunk counter, zero-extended 20 bits |
| `0x20` | R | Stream 2 completed-chunk counter, zero-extended 20 bits |

Each frame terminal is `(frame_halfword_count - 1)`. The bench accepts frame
lengths from 700 through 65,535 halfwords so no chunk contains more than one
frame end. Completion counters count completed chunks, continue through STOP
drain, freeze after the stopped handshake, and wrap modulo 2^20. The MCU clears
them before each start and compares the running counts against accepted
descriptors before STOP; the STOPPING drain tail is checked separately.

## MCU component cases

The bench runs `TransportService` with its production capture lifecycle and
actual transport backend. The C++ observer checks chunk ordering, stream and
frame metadata, deterministic payload bytes at low rate, and independent
payload/CRC fixtures at all rates. CRC qualification checks CPU-fed and
DMA-fed CRC0 against software vectors, including `123456789 -> 0xCBF43926`,
empty input, zero and `0xFF` buffers, walking bits, aligned and offset buffers,
and payload-plus-metadata records. Record transport exercises the real
FlashSPI1 QIO `WRDMA` and `WR_DONE` path.

The suite also exercises repeated START/STOP/RESTART epochs, short READY-low
windows followed by resumed descriptor progress, UART framing and CRC errors,
and MCU error recovery for CRC, SPI-DMA start, logical completion, WRDMA
timeout, and `WR_DONE` timeout. These error cases use the bench's software
backend controls and the production C++ service; they do not require extra FPGA
fault-generation or buffer-overwrite hardware.

The hardware CRC path stages qualification input through an aligned buffer and
uses bounded DMA/HALT deadlines. A stuck DMA channel retains the source buffer
and CRC lease until it becomes inactive. Host register-stub tests do not qualify
the SDK DMA transfer limit or physical CRC/SPI behavior. `AG32_LOCAL` completion
means CRC, FlashSPI/DMA, and `WR_DONE` completed inside the AG32; it does not
establish C5 receipt, QIO electrical behavior, or physical camera input.
