# AG32 data record, v2

Data record version 2 removes the v1 frame ID and chunk frame flags. Capture
boundaries use the epoch; frame boundaries use the in-band Rice delimiter.
C5-to-AG32 UART control is version 2, defined in
[`../uart/CONTROL_UART.md`](../uart/CONTROL_UART.md). PC-to-C5 UDP control is
version 2, defined in [`CONTROL_UDP.md`](CONTROL_UDP.md). The 2026-10-25
amendment defines flag bit 0 and the optional encryption below; the AG32 still
sends every flag bit as zero.

The record is 18 bytes of header followed by 1,400 bytes of FPGA SRAM payload,
for a total of 1,418 bytes. All multi-byte header fields are little-endian.

| Offset | Bytes | Field |
| ---: | ---: | --- |
| 0 | 2 | Magic `0xC532` |
| 2 | 1 | Data version `2` |
| 3 | 1 | Stream ID, 0–2 |
| 4 | 2 | Capture epoch |
| 6 | 2 | Flags: bit 0 `ENCRYPTED`, set by the C5; bits 1–15 zero |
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

## Encryption

A connection that negotiated encryption (`data_flags` bit 0 in the accepted
`HANDSHAKE`, see [`CONTROL_UDP.md`](CONTROL_UDP.md#data-encryption)) receives
every record encrypted by the C5 with AES-128 in counter mode:

- The C5 sets flag bit 0 (`ENCRYPTED`) in header byte 6 and encrypts bytes
  14 to 1,417, the CRC field and the payload, in place. Bytes 0 to 13 stay
  plaintext and the record stays 1,418 bytes.
- The key is the connection's `data_key = HMAC-SHA256(conn_key, "FV2DK")[:16]`.
- The initial counter block is 16 bytes:

  | Offset | Bytes | Field |
  | ---: | ---: | --- |
  | 0 | 1 | Stream ID |
  | 1 | 2 | Capture epoch, little-endian |
  | 3 | 4 | Per-stream sequence, little-endian |
  | 7 | 5 | Zero |
  | 12 | 4 | Block index, big-endian, starting at 0 |

  The block index counts 16-byte keystream blocks from byte 14, so the 1,404
  encrypted bytes use blocks 0 to 87. This is standard CTR mode with the low
  32 bits of the counter block incremented as a big-endian integer.
- The AG32 computes the CRC with every flag bit zero. A receiver decrypts
  bytes 14 to 1,417, clears flag bit 0 in its copy of the header, and checks
  the CRC as for a plaintext record.
- A counter block must never repeat under one key. Within a connection the
  C5 guarantees this by ending the connection when the AG32 reboots (epochs
  restart) and before an epoch or a stream sequence would repeat.

Encryption gives confidentiality only. Counter mode is malleable and the
CRC-32 is linear, so an attacker on the path can flip chosen payload bits and
fix up the encrypted CRC without being detected. A record that needs
authenticity would need an authenticated mode and a larger record; version 2
does not provide it.

A plaintext record has flag bit 0 clear. A receiver drops a record whose flag
bit 0 does not match its connection's `data_flags`, and any record with flag
bits 1 to 15 set.

[`golden_vectors.json`](golden_vectors.json) contains an independent header/CRC
vector for the incrementing-byte payload. The MCU C++ protocol test consumes
its header bytes. The encrypted form of the same record under the control
vectors' connection 2 (`data_key_2`) is in
[`control_golden_vectors.json`](control_golden_vectors.json)
(`encrypted_record`). `protocol/v1/` remains the frozen older contract; the C5
and PC data implementations still need v2 migration.
