# Shared image codec

This document describes the codec implemented by the active FPGA pipeline. The
authoritative sources are `logic/rtl/common.sv` (constants),
`logic/rtl/spatial_dpcm.sv`, `logic/rtl/rice.sv`, `logic/rtl/bitpacker.sv`,
`logic/rtl/packer16_32.sv` and `logic/rtl/ahb.sv`. The independent C++
reference model is `logic/sim/verilator/codec_reference.hpp`.

All three cameras share one pipeline running on SYSCLK (160 MHz):

```
DVP capture (PCLK) -> PIXEL_CDC -> PIXEL_ARBITER -> LINEBUF_FETCHER -> MED
  -> DPCM_QUANT -> RICE3_PIPELINE -> BITPACKER3_PIPELINE -> PACKER16_32
  -> AHB_PIPELINE -> AG32 SRAM
```

## Parameters

| Constant | Value | Meaning |
| --- | --- | --- |
| `FRAME_SIZE` | 224 | Camera must output 224 x 224 pixels per frame |
| `NEAR` | 3 | Maximum absolute reconstruction error (not a quantizer step) |
| `QUANT_MAX` | 38 | Largest `abs(q)`, reached at `abs(X - P) = 255` |
| `SQ_SIZE` | 7 | Signed width of the quantized residual |
| `K` | 0 | Rice parameter |

Changing a constant changes the stream format. Receivers must be built for the
same values.

## Prediction and quantization

Pixels are 8-bit. MED uses the reconstructed neighbors A (left), B (above) and
C (above-left), never the original pixels:

- The first pixel of a frame uses predictor 128.
- The remaining pixels of the first row use A. The first column uses B.
- Otherwise the predictor is `min(A,B)` if `C >= max(A,B)`, `max(A,B)` if
  `C <= min(A,B)`, and `A + B - C` otherwise.

For pixel X and predictor P the residual is `r = X - P`:

The quantizer is non-uniform. Small residuals get narrow bins, so smooth
gradients keep their slope instead of banding into 7-wide steps:

| `abs(q)` | `abs(r)` | Reconstruction offset | Maximum error |
| --- | --- | --- | --- |
| 0 | 0-1 | 0 | 1 |
| 1 | 2-4 | 3 | 1 |
| 2 | 5-9 | 7 | 2 |
| 3 to 38 | `7*abs(q) - 11` to `7*abs(q) - 5` | `7*abs(q) - 8` | 3 |

```
abs(q) = 0, 1 or 2 for abs(r) <= 1, <= 4 or <= 9, else floor((abs(r) + 11) / 7)
q = sign(r) * abs(q)
reconstruction = clamp(P + sign(q) * offset(abs(q)), 0, 255)
```

so `|X - reconstruction| <= NEAR`; the clamp only moves the value toward X.
The line buffer stores the reconstruction. A receiver must update its context
with reconstructed values. The sweep tool calls this quantizer `nu3357`, and
`testdata/codec_golden_vectors.json` holds its bin table, codewords and
bitstream digests, which the JS tests and the PC codec crate check.

Hardware: the quantizer uses one M9K ROM (512 x 18) addressed by the 9-bit
two's-complement residual. Each word holds `q` and a one-hot mask of the
correction `r - sign(q)*offset(abs(q))`, which is within `-NEAR..NEAR` for every
bin (an elaboration-time check enforces it). In parallel the pipeline forms the
seven clamped candidates `X - c` for `c` in `-NEAR..NEAR`; the registered mask
selects the one equal to `clamp(P + sign(q)*offset(abs(q)))`. The bin
arithmetic exists only in the ROM initialization function. The quantizer has four stages: subtract,
ROM read, ROM output and candidate registers, selection. The registered result
feeds the line-buffer write directly. When a MED sample and the matching A-context
commit fall on the same edge, the new reconstruction is forwarded into MED.

## Rice code

`q` is zigzag mapped: `zigzag = 2*q` for `q >= 0`, otherwise `-2*q - 1`.

With `quotient = zigzag >> K` and `Q_THRESH = 16 - SQ_SIZE = 9`:

- `quotient < 9`: codeword is `quotient` zeros, a one, then the low `K` bits of
  `zigzag`; its length is `quotient + 1 + K`. With `K = 0` there are no low
  bits: the codeword is `zigzag` zeros and a one, `zigzag + 1` bits.
- Otherwise: a 16-bit escape holding the raw zigzag value in the low 7 bits
  (at least nine leading zeros, so it cannot be mistaken for a normal code).
  With `K = 0` the smallest escape is zigzag 9, which has 12 leading zeros.

Outside the delimiter the longest run of zeros is 18 bits: an escape whose
value ends in six zeros (zigzag 64) followed by the escape of zigzag 9. The
delimiter has 31, so a receiver can resynchronize on a run of 31 zeros.

After the last residual of a frame (`frame_end`), `RICE3_PIPELINE` emits an
in-band delimiter for that camera: the 16-bit words `16'h0000` and then
`16'h0001`, interleaved at lowest priority with other cameras' residuals.

### Frame integrity

`dvp.sv` checks every sensor line of a frame: a HREF line with fewer or more
than `FRAME_SIZE` PCLK edges sets a `frame_bad` flag, cleared at VSYNC. Extra
pixels are dropped and a short line leaves its missing columns out, so the
frame keeps its geometry but its content is shifted or stale. The flag travels
with `frame_end` through the DPCM to `RICE3_PIPELINE`, which then ends the frame
with the long delimiter `16'h0000 16'h0000 16'h0001` (47 zeros and a one)
instead of `16'h0000 16'h0001`. A receiver drops a frame that ends with the long
delimiter; a run of at least 47 zeros before the one marks it.

Limits: the last line ends after `frame_end`, so an overlong last line is not
seen; a frame that never reaches its last pixel emits no delimiter at all, and
its residuals run into the next frame, which the receiver discards by size.

## Bit packing

`BITPACKER3_PIPELINE` accepts one codeword per clock and appends it MSB first to
that camera's stream. It is a five-stage shift pipeline with no ROM (S0 position,
S1-S3 shifts, S4 merge). Each camera keeps its bit position and partial word;
whenever 16 bits are complete a halfword is emitted. Streams are continuous
across frames: partial words are never padded or flushed at a frame end, and
the delimiter is the only frame boundary. Only a pipeline reset discards a
partial word.

`PACKER16_32` pairs consecutive halfwords of one camera into a 32-bit word
`{second, first}`. SRAM is little-endian, so a receiver rebuilds each halfword
from bytes `[lo, hi]` and consumes it bit 15 first down to bit 0, not
byte-MSB-first.

## AHB writer and SRAM layout

`AHB_PIPELINE` buffers the three streams in a shared 256 x 36 M9K FIFO
(`alta_ram9k`, both output registers enabled): a 2-bit camera selector and a
32-bit word. Every write is one 32-bit aligned AHB SINGLE write to the camera's
ring. 350 writes complete one 1,400-byte chunk, after which that stream's chunk
toggle is published once the final write has completed; each ring wraps after
5,250 words (15 chunks, 21,000 bytes). Ring bases are `0x20010000`,
`0x20015208` and `0x2001A410`. FIFO overflow sets a sticky flag until the
pipeline is reset.

## Resources and camera timing

The design uses three M9K blocks: the DPCM line buffer, the quantizer ROM and the
AHB FIFO.

Each camera needs PCLK <= 14 MHz and at least 11 SYSCLK cycles between pixel
captures. This is the CDC capture spacing. Reads after arbitration can be
compressed to nine cycles, so read-to-write latency alone does not prove
dependency safety; the MAIN bench separately checks MED context use, live CDC
slot ownership, column accesses and write ordering. An overrun is undefined: no
backpressure hardware exists.

## Verification

Run `scripts/regression.sh` after any functional change (see
[VERILATOR_SIMULATION.md](VERILATOR_SIMULATION.md)). After BRAM, clock or mapping
changes run Prepare LOGIC, mapping and an explicit-seed fit, then inspect the
actual `fmax.rpt`. A fit process exiting with code 0 does not establish timing
acceptance. A software-only parameter study tool is documented in
[QUANTIZATION_SWEEP.md](QUANTIZATION_SWEEP.md).

The PC application decodes the streams in its `codec` crate. Its tests use a copy
of `testdata/codec_golden_vectors.json`, so copy that file again after
regenerating it.
