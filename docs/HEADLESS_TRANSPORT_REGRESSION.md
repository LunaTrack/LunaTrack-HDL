# AG32-only transport regression

The headless image exercises the shared production capture controller, AHB32
writer and MCU transport service. Only the synthetic source and diagnostic AHB
slave are test-specific. Production capture control uses GPIO4.4 exclusively.

## Build and qualification

Run from the repository root in the configured MSYS2 environment:

```sh
scripts/regression.sh
scripts/run_headless_test.sh
scripts/prepare_headless_logic.sh
scripts/map_headless_logic.sh
scripts/fit_headless_logic.sh --seed 1016
pio run -e bench
scripts/test/test_bench_observer.sh
```

Explicit tool paths or environment variables can select local installations;
do not add machine-specific paths to source or project configuration.
Outputs stay below `logic/build`. A successful tool exit is insufficient:
inspect the candidate's Fmax, setup/hold and final route/error reports before
programming its binary. The actual headless SYSCLK must meet 160 MHz. The
production image additionally requires all three camera PCLK constraints.
Do not replace the production `logic/board.bin` with a headless candidate.

The headless and producer simulation runners restore `1ns/1ps` after sv2v,
which removes source timescale directives. The integrated bench checks that
its `#0.2` settling delay advances time and that SYSCLK has a 6.25 ns period.
A missing timebase must fail the test rather than silently rounding delays or
sampling registers before nonblocking updates.

The default suite runs mandatory 38 and 40 Mbps payload profiles for 300 seconds
each with balanced and 2:1:1 stream distributions. It also exercises 50 fps
bursts with 60 Mbps production and idle periods averaging 38 Mbps, exploratory
48/60 Mbps profiles, and at least 100 capture epochs. Compile-time
`BENCH_LOAD_SECONDS`, `BENCH_EXPLORE_SECONDS` and `BENCH_EPOCH_REPEATS` overrides
are smoke-test controls; shortened runs are not throughput acceptance.

The host-generated payload CRC and fixed 1,400-byte CRC shift operator live in
flash. Regenerate them with:

```sh
python scripts/test/generate_bench_fixtures.py --output src/include/bench/bench_payload_crc.hpp
```

Low-rate cases independently compare every payload byte. Sustained cases
combine the metadata CRC with the deterministic host payload CRC, avoiding a
full software payload scan in the hot path. Hardware CRC mismatches fail the
suite; software CRC is never used to conceal peripheral qualification failures.

## Headless control registers

The test-only slave is at `0x60000000`. Its sole purpose is configuring the
synthetic MCU workload and retaining independent chunk-completion evidence.
Firmware and FPGA images are built together; there is no ABI version,
signature, backward compatibility or reserved-address contract. The caller
supplies aligned 32-bit accesses to the listed offsets and performs writes
only after the production GPIO STOP acknowledgement. Upper address bits,
alignment, transfer size and STOP permissions are not checked again in RTL.
Unsupported accesses and START before an outstanding write completes are
outside this test interface's contract.

| Offset | Access | Value |
| --- | --- | --- |
| 0x00 | W | Cadence reload, bits 15:0 |
| 0x04 | W | Fraction remainder in bits 7:0, denominator in bits 15:8 |
| 0x08 | W | Balanced/2:1:1 selector in bit 0, finite chunk limit in bits 15:8 |
| 0x0C / 0x10 / 0x14 | W | Frame terminal halfword indices, streams 0–2 |
| 0x18 / 0x1C | W | Burst window/active terminal counts, bits 21:0 |
| 0x20 | W | Clear all three completion counters; data ignored |
| 0x24 / 0x28 / 0x2C | R | Completed chunks, streams 0–2, zero-extended 20 bits |

There is no configuration readback, lifecycle register, global time,
completion timestamp or rejected-write counter. XCLK detection has been
removed; XCLK generation remains configured once during suite initialization.
Lifecycle readiness uses the same GPIO handshake as production.

Reads and writes use two wait states. Address acceptance registers local write
enables. The following data edge captures HWDATA directly into the selected
configuration fields, followed by a cache-refresh edge before HREADYOUT rises.
Read data passes through a three-way 20-bit counter snapshot and a registered
response, held stable through external stalls. The old wide diagnostic mux,
shared write-data buffer and separate narrow/wide snapshot banks are absent.

Software waits for the write response and orders MMIO before raising START.
The producer samples configuration caches while capture reset is asserted,
so completed writes already have fresh caches before reset is released.
The headless AHB-to-producer reset admission gate is removed; the shared
production lifecycle and writer reset paths are unchanged.

Cadence reload is `period_cycles - 1`, with valid periods from eight through
65535 cycles. Frame terminals are `(halfword_count - 1) & 0xFFFF`; MCU profiles
validate lengths from 700 through 65535 and give raw lengths to the independent
observer. Burst terminals are `(cycles - 1) & 0x3FFFFF`, with the all-ones
sentinel selecting continuous production. The MCU validates raw ranges before
writing and packs related settings into the listed words.

Completion counters count through STOP drain, freeze through writer reset and
remain readable after STOP acknowledgement. Reset-to-zero GPIO toggles are
not completions. The bench backend clears counters synchronously before each
START GPIO write, including automatic RESTART and fault recovery, after prior
epoch checks. Per-stream loss checks compare coherent live counter reads with
accepted descriptors immediately before STOP. STOPPING events are deliberately
discarded by the production service and are outside this enqueue-loss window;
the frozen counter tail must not be equated with accepted descriptors.

Each completion counter uses two ten-bit halves and a registered carry
predicate. Both halves update on the same event edge, including consecutive
events, so an MMIO snapshot remains coherent at a low-half rollover. Clear
resets both halves and the predicate; the wire value still wraps modulo 2^20.

Frame length must be at least one chunk to ensure at most one frame
end per chunk. The source emits 700 little-endian halfwords per chunk, with
three stream/pattern markers and deterministic counter-derived data. Patterns repeat every
32 chunks; the full sequence counter continues across many ring wraps.

Normal payload halfword at offset 3 through 699 is
`seed(stream) XOR (pattern << 8) XOR offset`, with stream seeds
`0x1D0F`, `0x2A5B`, and `0x5A31`. The offset includes marker positions.
This reuses the chunk counter and removes the LFSR state. Python/zlib supplies
the regenerated CRC fixtures independently of the RTL and MCU byte reference.
The producer captures a finite terminal while reset is held and marks a stream
done only when its last chunk's word 699 has been emitted and written back.

The RAM source publishes the complete payload/stream/valid/frame-end bundle
five SYSCLK edges after its scheduled request. The output register updates every
SYSCLK and capture-local reset clears it asynchronously, so STOP cannot leave a
valid word for the next epoch. Independent completion counters record actual
completed AHB chunks. GPIO ISR timing and descriptor gaps use MCU `mcycle`;
FPGA-completion-to-ISR-entry latency is unmeasured without hardware timestamps.
No placeholder zero or combined timestamp-based deadline qualifies that metric.
ISR observer callbacks perform no diagnostic MMIO reads.

Stream scheduling uses four one-hot slots: balanced capture cycles through
0, 1, 2 and skips the fourth slot; skewed capture uses 0, 1, 2, 0. Each stream
has its own chunk/frame record in RAM. A single owned token sequences the
selected record through shared comparisons, payload and update arithmetic. The slot advances
even when a finite stream has stopped, so other streams can finish.

The diagnostic bank stores the short cadence reload and reversible burst
terminal encodings directly, avoiding duplicate raw/shadow configuration.
The producer uses a one-cycle hold bit for a fractional extra
cycle and a registered burst-active flag that changes at the active/window
terminals. This preserves the first tick, fractional phase and burst boundaries
while separating configuration arithmetic from the producer enable path.
Configuration must remain stable during capture; the STOPPED-only diagnostic
write contract is enforced by the MCU caller. The focused suite compares
every valid cycle with an independent raw counter/fraction model and checks
reset-time configuration changes, maximum-period intervals and terminal wrap.

The MCU reduces the fractional remainder/denominator by their greatest common
divisor before writing the registers. For example, at 160 MHz, 38 Mbps uses
`7/19`, 40 Mbps uses `0/1`, 48 Mbps uses `1/3`, and 60 Mbps uses `2/3`.
Both fractional registers are 8 bits, with a maximum denominator of 255.
Unsupported reduced fractions are
rejected before configuration writes; accepted rates retain their exact value.

To fit the AG32 fabric, frame lengths and frame-end counters are 16 bits.
Finite chunk limits and producer chunk indices are 8 bits. Completed-chunk counters retain
20 bits and burst durations retain 22 bits. Unused produced-halfword and
frame-count outputs can be removed by synthesis. They remain producer simulation
observables; the 30-bit produced-halfword observable wraps modulo `2^30`.
The MCU verifies frames through payload reference and descriptor flags, and
checks event loss through the retained per-stream completed-chunk counters.
MMIO reads zero-extend these values. A finite epoch supports at most 255
chunks per stream; zero selects continuous production. Continuous producer
index wrap preserves the low-five-bit marker/payload pattern, while the separate
20-bit completion counters cover the specified 300-second profiles.

In producer simulation, the default 15,833-halfword frames keep the hottest stream below 24,000 frame
ends during the mandatory 300-second profiles. Low-rate boundary cases and
60-second exploratory profiles also fit the 16-bit frame counter. Custom
profiles must account for its modulo-65,536 behavior. These widths do not
define an unlimited-duration soak test. FPGA timekeeping is absent; the MCU
owns cycle and elapsed-time measurements.

Normal STOP discards are counted separately from failed SPI records. Bench
completion comparisons use the current epoch's enqueue counts, including
epochs that stop before their first interrupt. The native observer test checks
100 epochs and independent payload/CRC fixtures; its host
clock substitutes for `mcycle` and does not qualify AG32 ISR timing.

`AG32_LOCAL` completion means CRC, FlashSPI/DMA and WR_DONE completed inside the
AG32. It does not establish C5 receipt or QIO electrical behavior. Camera SCCB,
C5 descriptor ownership, Wi-Fi/UDP recovery and physical camera input remain
separate board acceptance requirements.

CRC qualification compares CPU-fed CRC0 and DMA-fed CRC0 with the software
reference vectors. The SDK backend stages qualification input through a
persistent aligned 256-byte buffer, limits each call to 16,384 bytes, and uses
a 100 ms DMA qualification deadline plus a 1 ms HALT deadline. A stuck ACTIVE
channel retains its source buffer and exclusive CRC0/channel-1 lease; subsequent
users cannot reprogram it until inactivity permits disable/release. Record CRC
uses the existing direct metadata/SRAM path and worker deadlines.

The staged qualification checks byte values and lengths, including a separate
257-byte all-zero vector. An unaligned caller vector tests the staging copy,
not an unaligned DMA source; neither staging nor host register-stub tests qualify
the SDK 4,092-byte single-transfer boundary. Actual CRC byte ordering, DMA timing
and physical SPI behavior still require the AG32/board acceptance stages.
Run `scripts/test/test_sdk_crc_qualification.sh` for ownership, timeout, late
completion, CPU/DMA mismatch and metadata/payload host register-stub coverage.

## RAM producer architecture and qualification gates

`logic/test/rtl/ram_test_producer.sv` is the test-only source used by
`HEADLESS_MAIN`. Unit and integrated simulation results establish functional
behavior; they do not establish 160 MHz closure or hardware qualification.

The producer stores three 34-bit stream records in one additional x36 M9K.
Each record contains a 10-bit chunk position, an 8-bit chunk index and a
16-bit frame position. One shared working register sequences the RAM read,
frame/finite comparisons, payload generation and writeback. The supported
simple-dual-port mode uses full eight-bit addresses and four nine-bit byte
enable lanes, matching the existing writer RAM model contract.

A request on E0 owns its stream until writeback: E1 captures the selected
frame terminal, E2 publishes the registered RAM output, E3 captures the old
record, E4 registers frame/chunk/finite comparisons and the three marker
selectors, E5 emits the old-record payload and advances the working record,
and E6 writes the next record. Output latency is exactly five SYSCLK edges.
Separating record capture from comparisons removes the RAM-output selection
and frame comparator from the same clock path. Registering marker selectors
also separates the chunk-position decode from the payload output mux. The
sole 34-bit working record is reused; no second record bank is needed.
Burst activity qualifies requests; a request accepted near a burst boundary
can therefore publish after the active interval ends.

The caller contract requires nominal cadence of at least eight
SYSCLK cycles. Existing 38/40/48/60 Mbps profiles have ample spacing at
160 MHz. Firmware rejects smaller periods, and the reference tests preserve
exact fractional request timing. The compact control map uses the preload and
terminal encodings documented above. Legacy period-one tests cover only the old
producer.

STOP asynchronously cancels ownership and output validity, gates RAM writes,
and clears per-stream validity/done bits. RAM contents are retained; invalid
records initialize lazily from zero regardless of stored data. Already accepted
writer data follows the existing drain/reset contract. Production RTL,
clock constraints and lifecycle interfaces are unchanged.

Run `scripts/test/test_ram_producer.sh` for the independent request/payload
oracle, fixed latency, poisoned RAM, finite limits, wrap and reset fixtures.
Simulation monitors are enabled explicitly before sv2v conversion with
`RAM_PRODUCER_SIM_CHECKS`; synthesis conversion leaves them absent. Preserve
the old producer runner as reference coverage. Run the unit suite, full headless
and shared regression before Prepare/map. Measure actual area before one fit,
and inspect the full compressed setup/hold reports in addition to `fmax.rpt`.

The common AHB32 writer caches raw address increments and raw chunk decrements
in six 15-bit and six 10-bit registers, respectively. A reservation updates
the current values; the mandatory following ownership bubble refreshes these
caches before the earliest next reservation. Reservation assertions verify
that freshness invariant. Wrap flags select the base address outside the raw
sum registers, and the original outer chunk-reset ternary remains outside
the raw single/pair decrement selection to preserve X/Z merging. Removing the
bubble or adding another counter-update path requires revisiting this contract.
This optimization changes no public transaction latency. Functional regression
passes, but current isolated headless fits still fall short of 160 MHz; retain
the source/configuration-specific full timing reports for physical acceptance.
