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
```

Explicit tool paths or environment variables can select local installations;
do not add machine-specific paths to source or project configuration.
Outputs stay below `logic/build`. A successful tool exit is insufficient:
inspect the candidate's Fmax, setup/hold and final route/error reports before
programming its binary. The actual headless SYSCLK must meet 160 MHz. The
production image additionally requires all three camera PCLK constraints.
Do not replace the production `logic/board.bin` with a headless candidate.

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

The test-only slave is at `0x60000000`, with signature `0x484C0001` at offset
`0x08`. Registers are aligned 32-bit accesses. Configuration writes are accepted
only in STOPPED after the GPIO completion handshake. Rejected writes increment
the diagnostic rejection counter.

| Offset | Register |
| --- | --- |
| 0x00 | Measured XCLK period in SYSCLK cycles |
| 0x04 | Shared controller state: STOPPED=0, STARTING=1, RUNNING=2, STOPPING=3 |
| 0x08 | ABI signature |
| 0x0C | Free-running SYSCLK counter |
| 0x10 / 0x14 / 0x18 | Integer interval, fractional remainder, denominator |
| 0x1C | Stream distribution: balanced=0, 2:1:1=1 |
| 0x20 / 0x24 / 0x28 | Frame length in halfwords, streams 0–2 |
| 0x2C / 0x30 | Burst window and active duration in SYSCLK cycles |
| 0x34 | Per-stream finite chunk limit; zero means continuous |
| 0x38 / 0x3C | Produced halfwords / rejected configuration writes |
| 0x40 / 0x44 / 0x48 | Completed chunks, streams 0–2 |
| 0x4C / 0x50 / 0x54 | Latest completed-chunk SYSCLK timestamps |
| 0x58 / 0x5C / 0x60 | Produced frame ends, streams 0–2 |

Epoch counters reset with the writer. Collect completion counters before STOP
resets them. Frame length must be at least one chunk to ensure at most one frame
end per chunk. The source emits 700 little-endian halfwords per chunk, with
three stream/pattern markers and deterministic LFSR data. Patterns repeat every
32 chunks; the full sequence counter continues across many ring wraps.

To fit the AG32 fabric, frame lengths are 16 bits, per-stream chunk/frame
counters are 20 bits, burst window/active durations are 22 bits, and rejected
write count is 8 bits. Their 32-bit MMIO reads are zero-extended. These widths
cover the specified 300-second load profiles and many ring wraps; they do not
define an unlimited-duration soak test. SYSCLK and event timestamps remain
32 bits and their differences use unsigned wrap arithmetic.

`AG32_LOCAL` completion means CRC, FlashSPI/DMA and WR_DONE completed inside the
AG32. It does not establish C5 receipt or QIO electrical behavior. Camera SCCB,
C5 descriptor ownership, Wi-Fi/UDP recovery and physical camera input remain
separate board acceptance requirements.
