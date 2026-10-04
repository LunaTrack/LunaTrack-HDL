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

## Diagnostic ABI

The test-only slave is at `0x60000000`, with signature `0x484C0003` at offset
`0x08`. Registers are aligned 32-bit accesses. Configuration writes are accepted
only in STOPPED after the GPIO completion handshake. Rejected writes increment
the diagnostic rejection counter. AG32 filters unaligned MCU accesses before
they reach this slave; RTL decodes the word index `HADDR[7:2]` and does not
duplicate alignment or transfer-size checks.

Diagnostic accesses capture the word offset `HADDR[7:2]` and decode it on the
following local stage. Reads insert three AHB wait states: decode, simultaneous
snapshots of the narrow and wide register banks, and registered result
publication. Both banks sample on the same edge, so a dynamic 32-bit value is
never assembled from samples taken on different cycles. Read data remains
stable through an external response stall.

Writes insert two wait states and capture raw HWDATA in the shared 32-bit
transaction buffer. On the true response edge with aggregate `HREADY` HIGH,
the slave records the live STOPPED permission and retires the response once.
The selected configuration register or rejection counter changes on the next
SYSCLK edge, using a local application pulse. A following address may be
accepted on the response edge; its decode and write-data capture cannot replace
the preceding command before application. A following read snapshots after
application and therefore sees the new value. Reset aborts pending application.
Internal stages advance while their own registered `HREADYOUT` is LOW; address
acceptance and response retirement still require aggregate `HREADY` HIGH.

A headless-only producer reset admission register keeps the synthetic source
in reset through pending configuration application and one cache-refresh
cycle. It releases synchronously after settlement and asserts asynchronously
on capture STOP. This protects configuration followed immediately by START,
including response/START coincidence. The shared lifecycle and production
writer reset paths are unchanged. This slave remains exclusive to headless.

The AG32 SoC forwards selected FPGA accesses through active HTRANS; this test
slave deliberately ignores upper HADDR bits and aliases offsets modulo 256
bytes (for example 0x10 and 0x110). IDLE/BUSY phases do not accept an access.
No new select input or package pin is added.

ABI v3 retains the MCU preload encoding introduced in v2. The cadence register stores
`max(period_cycles, 1) - 1`; the two burst registers store
`(cycles - 1) & 0x3FFFFF`. Reads return these stored values directly. Raw periods
zero and one both mean one-cycle cadence and share reload zero; a zero burst
value becomes the existing all-ones sentinel. MCU configuration validates the
raw ranges before writing, and the ISR deadline uses `cadence_reload + 1`.
Frame registers now store `(halfword_count - 1) & 0xFFFF`, removing per-lane
subtraction from the source's frame-boundary comparison. MCU profiles still
validate raw frame lengths from 700 through 65535 and pass raw lengths to the
independent observer. Reads return stored terminal values. The signature
rejects firmware/images using either previous register ABI.

| Offset | Register |
| --- | --- |
| 0x00 | Measured XCLK period in SYSCLK cycles |
| 0x04 | Shared controller state: STOPPED=0, STARTING=1, RUNNING=2, STOPPING=3 |
| 0x08 | ABI signature |
| 0x0C | Free-running SYSCLK counter |
| 0x10 / 0x14 / 0x18 | Cadence reload, fractional remainder, denominator |
| 0x1C | Stream distribution: balanced=0, 2:1:1=1 |
| 0x20 / 0x24 / 0x28 | Frame terminal halfword index, streams 0–2 |
| 0x2C / 0x30 | Burst window and active terminal counts |
| 0x34 | Per-stream finite chunk limit; zero means continuous |
| 0x38 / 0x3C | Reserved, reads zero / rejected configuration writes |
| 0x40 / 0x44 / 0x48 | Completed chunks, streams 0–2 |
| 0x4C / 0x50 / 0x54 | Latest completed-chunk SYSCLK timestamps |
| 0x58 / 0x5C / 0x60 | Reserved, read zero |

Epoch counters reset with the writer. Collect completion counters before STOP
resets them. Frame length must be at least one chunk to ensure at most one frame
end per chunk. The source emits 700 little-endian halfwords per chunk, with
three stream/pattern markers and deterministic counter-derived data. Patterns repeat every
32 chunks; the full sequence counter continues across many ring wraps.

Normal payload halfword at offset 3 through 699 is
`seed(stream) XOR (pattern << 8) XOR offset`, with stream seeds
`0x1D0F`, `0x2A5B`, and `0x5A31`. The offset includes marker positions.
This reuses the chunk counter and removes the LFSR state. Python/zlib supplies
the regenerated CRC fixtures independently of the RTL and MCU byte reference.
A lane caches its final-chunk prediction and updates its allow flag only after
word 699, preserving exact finite limits at minimum cadence.

The synthetic source registers the complete payload/stream/valid/frame-end
bundle once before the shared AHB writer. This adds one SYSCLK of source
latency without changing payload order or steady-state input intervals. The
register updates every SYSCLK and capture-local reset clears it asynchronously,
so STOP cannot leave a valid word for the next epoch. Completion timestamps
continue to record actual completed AHB chunks, including this fixed source
latency; MCU latency checks use those timestamps rather than a pre-register
source phase.

Stream scheduling uses four one-hot slots: balanced capture cycles through
0, 1, 2 and skips the fourth slot; skewed capture uses 0, 1, 2, 0. Each stream
updates its own chunk/frame state from a local grant, finite-limit check
and frame boundary, avoiding dynamic state-write selection. The slot advances
even when a finite stream has stopped, so other streams can finish.

The diagnostic bank stores the short cadence reload and reversible burst
terminal encodings directly, avoiding duplicate raw/shadow configuration.
MMIO still reads the original period and burst values, including zero and the
maximum values. The producer uses a one-cycle hold bit for a fractional extra
cycle and a registered burst-active flag that changes at the active/window
terminals. This preserves the first tick, fractional phase and burst boundaries
while separating configuration arithmetic from the producer enable path.
Configuration must remain stable during capture; the STOPPED-only diagnostic
write contract and lifecycle reset hold enforce this. The focused suite compares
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
20 bits, burst durations retain 22 bits, and rejected-write count is 8 bits.
Unused produced-halfword and frame-count diagnostic reads return zero, allowing
their counters to be removed by synthesis. They remain producer simulation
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
define an unlimited-duration soak test. SYSCLK remains 32 bits; event
timestamps are 24 bits and their differences are masked with `0x00FFFFFF`.

Normal STOP discards are counted separately from failed SPI records. Bench
completion comparisons use the current epoch's enqueue counts, including
epochs that stop before their first interrupt. The native observer test checks
100 epochs, independent payload/CRC fixtures and timestamp wrap; its host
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

## RAM producer prototype and next integration gate

`logic/test/rtl/ram_test_producer.sv` is a test-only prototype. It is not yet
instantiated by `HEADLESS_MAIN`; the current mapped headless image still uses
the previously qualified counter producer. Prototype unit results do not
qualify an integrated image or establish 160 MHz closure.

The prototype stores three 34-bit stream records in one additional x36 M9K.
Each record contains a 10-bit chunk position, an 8-bit chunk index and a
16-bit frame position. One shared working register sequences the RAM read,
frame/finite comparisons, payload generation and writeback. The supported
simple-dual-port mode uses full eight-bit addresses and four nine-bit byte
enable lanes, matching the existing writer RAM model contract.

A request on E0 owns its stream until writeback: E1 captures the selected
frame terminal, E2 publishes the RAM output, E3 captures the old record and
flags, E4 emits the old-record payload and advances the working record, and
E5 writes the next record. Output latency is exactly four SYSCLK edges.
Burst activity qualifies requests; a request accepted near a burst boundary
can therefore publish after the active interval ends.

The proposed caller contract requires nominal cadence of at least eight
SYSCLK cycles. Existing 38/40/48/60 Mbps profiles have ample spacing at
160 MHz. Before integration, firmware must reject smaller periods and tests
must preserve exact fractional request timing. ABI3 register encodings remain
unchanged. Legacy period-one tests cover only the old producer.

STOP asynchronously cancels ownership and output validity, gates RAM writes,
and clears per-stream validity/done bits. RAM contents are retained; invalid
records initialize lazily from zero regardless of stored data. Already accepted
writer data follows the existing drain/reset contract. Production RTL,
clock constraints and lifecycle interfaces are unchanged.

Run `scripts/test/test_ram_producer.sh` for the independent request/payload
oracle, fixed latency, poisoned RAM, finite limits, wrap and reset fixtures.
Simulation monitors are enabled explicitly before sv2v conversion with
`RAM_PRODUCER_SIM_CHECKS`; synthesis conversion leaves them absent. Preserve
the old producer runner as reference coverage. Integrate only after the new
unit suite passes, then run full headless and shared regression, update the
firmware caller guard, and prepare/map to measure actual area before one fit.
