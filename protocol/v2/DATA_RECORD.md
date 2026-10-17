# AG32 data record, v2

Data record version 2 removes the v1 frame ID and chunk frame flags. Capture
boundaries use the epoch; frame boundaries use the in-band Rice delimiter.
UART control remains version 1. PC-to-C5 UDP control is version 2, defined in
[`CONTROL_UDP.md`](CONTROL_UDP.md).

The record is 18 bytes of header followed by 1,400 bytes of FPGA SRAM payload,
for a total of 1,418 bytes. All multi-byte header fields are little-endian.

| Offset | Bytes | Field |
| ---: | ---: | --- |
| 0 | 2 | Magic `0xC532` |
| 2 | 1 | Data version `2` |
| 3 | 1 | Stream ID, 0–2 |
| 4 | 2 | Capture epoch |
| 6 | 2 | Reserved flags, zero |
| 8 | 4 | Per-stream sequence |
| 12 | 2 | Payload bytes, 1,400 |
| 14 | 4 | CRC-32/ISO-HDLC of bytes 0–13 followed by the payload |
| 18 | 1,400 | Payload copied directly from the FPGA SRAM ring |

CRC uses reflected polynomial `0xEDB88320`, initial value `0xFFFFFFFF`, and
final XOR `0xFFFFFFFF`. The CRC field itself is excluded. The header and payload
are serialized bytes, not a native C++ struct. The payload is not padded to
restore the v1 record size.

The first completed chunk of each stream in a new epoch has sequence zero.
Sequence wraps modulo 2^32 within the same epoch; a sequence wrap does not reset
the image decoder. Receivers track the epoch and expected sequence and discard
old-epoch data after STOP, RESTART, or fault. Frame and Rice bit state continue
across records. See the [transport contract](../../docs/AG32_ESP32C5_TRANSPORT.md)
for halfword byte order and the capture handshake.

The AG32 FlashSPI header uses four 4-byte QIO phases followed by one 2-byte
QIO phase, then the unchanged 1,400-byte DMA phase and separate WR_DONE command.
No extra two bytes are transmitted. C5 receive buffers may have aligned storage,
but the valid record length is 1,418 bytes.

[`golden_vectors.json`](golden_vectors.json) contains an independent header/CRC
vector for the incrementing-byte payload. The MCU C++ protocol test consumes
its header bytes. `protocol/v1/` remains the frozen older contract; the C5 and PC
data implementations still need v2 migration and are outside the MCU change.
