# PC to ESP32-C5 Reliable UDP Control, v1

This transports controls only; camera data stays as the unchanged 1,420-byte AG32 record.

## Datagram layout

All multi-byte fields are little-endian. Datagram length is 14 plus `payload_bytes`.

| Offset | Bytes | Field |
| ---: | ---: | --- |
| 0 | 2 | magic `0xC543` |
| 2 | 1 | version `1` |
| 3 | 1 | command/result type matching the MCU `ControlType` enum (`src/include/transport/transport_types.hpp`) |
| 4 | 1 | flags: bit 0 `RESPONSE`, bit 1 `NACK`; other bits zero |
| 5 | 1 | attempt, starting at 1 |
| 6 | 4 | PC transaction ID |
| 10 | 2 | payload length, maximum 48 |
| 12 | N | payload |
| 12+N | 2 | CRC-16/CCITT-FALSE over preceding bytes |

Responses echo transaction ID and command type. `ACK` and `EPOCH_STARTED` set `RESPONSE`; `NACK` sets both flags. `EPOCH_STARTED` returns the new two-byte epoch.

## Reliability and forwarding

- Retransmit after 100, 200, 400, 800, and 1,600 ms. Five total transmissions is the visible-failure limit.
- C5 validates magic, version, flags, length, and CRC before side effects; cache each completed response by transaction ID for 10 s and replay it for a duplicate.
- C5 serializes AG32 commands, maps its PC ID to a fresh nonzero 16-bit UART ID, and maps the UART reply back. The UART ID is never exposed to PC.
- Invalid datagrams receive no reply; valid unsupported/failed requests receive `NACK`.
- Sequence gap, duplicate, reordering, or data CRC failure causes PC `RESTART_CAPTURE`; C5 deasserts READY before forwarding it, waits for `EPOCH_STARTED`, then resumes. PC discards old epoch state.
