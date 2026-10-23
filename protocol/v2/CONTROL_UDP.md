# PC to ESP32-C5 UDP control, v2

Control version 2 replaces [`../v1/CONTROL_UDP.md`](../v1/CONTROL_UDP.md),
which remains frozen. It adds C5 discovery, key-based pairing with persistent
sessions, per-connection authentication of every control packet, and
ping/pong liveness. It removes the CRC-16 and the PC-facing `HELLO`.

Camera data is unchanged: [`DATA_RECORD.md`](DATA_RECORD.md) records remain
plaintext, unauthenticated and protected only by their AG32 CRC-32. The
C5-to-AG32 UART control link is unchanged and keeps its own CRC-16.

[`control_golden_vectors.json`](control_golden_vectors.json) contains
byte-exact vectors for every message below.

## Design notes

- **No CRC.** Every datagram is covered by the 802.11 frame check sequence on
  each Wi-Fi hop and by the UDP checksum end to end. The C5 must keep lwIP UDP
  checksum generation and checking enabled. After discovery, every packet also
  carries an HMAC trailer that is strictly stronger than a CRC.
- **Integrity, not confidentiality.** Control contents are not secret and are
  not encrypted. The trailer prevents forgery, and the transaction-id window
  prevents replay.
- **Secrets never go on the air.** The device key, the session key and the
  connection key are never transmitted. Session ids, connection ids and nonces
  are public identifiers.
- **One active PC.** A C5 serves one PC connection at a time. A valid
  handshake from any PC ends the previous connection.

## Ports and addressing

| Endpoint | Default UDP port | Purpose |
| --- | ---: | --- |
| PC discovery socket | 47530 | Receives broadcast `DISCOVERY`. |
| PC probe socket | chosen by PC | Sends `PROBE`; receives the unicast `DISCOVERY` answer. |
| C5 control socket | 47531 | Sends `DISCOVERY`; receives `PROBE`, `HANDSHAKE` and session requests. |
| PC data socket | chosen by PC | Receives data records; announced in `HANDSHAKE`. |

Both default ports are configurable. The C5 sends `DISCOVERY` from its control
socket, so the PC sends `HANDSHAKE` to the source address and port of the
`DISCOVERY` it answers. The source address and port of an accepted
`HANDSHAKE` become the PC control endpoint for that connection. The C5
ignores session requests from any other endpoint and sends data records to
the PC control endpoint's IP address at `data_port`.

Broadcasts use the limited broadcast address `255.255.255.255`.

## Datagram layout

All multi-byte fields are little-endian.

| Offset | Bytes | Field |
| ---: | ---: | --- |
| 0 | 2 | Magic `0xC543` |
| 2 | 1 | Control version `2` |
| 3 | 1 | Type |
| 4 | 1 | Flags |
| 5 | 1 | Attempt, starting at 1 |
| 6 | 4 | Transaction id (txid) |
| 10 | 2 | Body length `N`, at most 96 |
| 12 | N | Body |
| 12+N | 16 | Trailer (absent for `DISCOVERY` and `PROBE`) |

The datagram length must be exactly `12 + N`, or `12 + N + 16` for types that
carry a trailer.

Flags:

| Bit | Name | Meaning |
| ---: | --- | --- |
| 0 | `RESPONSE` | Set on every C5 response. |
| 1 | `NACK` | Set together with `RESPONSE` on `NACK` and on a rejected `HANDSHAKE`. |
| 2 | `MODE` | `HANDSHAKE` request only: 0 = key mode, 1 = session mode. |
| 3–7 | — | Zero. |

Version 1 receivers reject version 2 datagrams by the version byte.

## Types

| Value | Name | Direction | Trailer |
| ---: | --- | --- | --- |
| `0x02` | `STATUS` | PC → C5 | connection |
| `0x03` | `CONFIGURE_CAPTURE` | PC → C5 | connection |
| `0x04` | `START_CAPTURE` | PC → C5 | connection |
| `0x05` | `STOP_CAPTURE` | PC → C5 | connection |
| `0x06` | `RESTART_CAPTURE` | PC → C5 | connection |
| `0x20` | `DISCOVERY` | C5 → PC | none |
| `0x21` | `HANDSHAKE` | PC → C5 request, C5 → PC response | proof / connection / zero |
| `0x22` | `PING` / `PONG` | PC → C5 request, C5 → PC response | connection |
| `0x23` | `PROBE` | PC → C5 | none |
| `0x80` | `ACK` | C5 → PC | connection |
| `0x81` | `NACK` | C5 → PC | connection |
| `0x82` | `EPOCH_STARTED` | C5 → PC | connection |

Types `0x02`–`0x06` and `0x80`–`0x82` keep their AG32 UART values
(`src/include/transport/transport_types.hpp`). The UART `HELLO` is not part of
the PC-facing protocol; `HANDSHAKE` replaces it. A response carries the
response type in the header and echoes the request txid.

## Bodies

Strings are a 1-byte length followed by that many UTF-8 bytes, without a
terminator. Each table lists the body only.

### `DISCOVERY` (C5 → PC)

| Offset | Bytes | Field |
| ---: | ---: | --- |
| 0 | 8 | `device_id` |
| 8 | 16 | `c5_nonce`, fresh random value per `DISCOVERY` |
| 24 | 1 | `active`: 1 if the C5 currently has a PC connection |
| 25 | 1+L | `name`, L ≤ 32 |

`device_id` is an opaque, stable 8-byte identifier. The C5 derives it from its
factory base MAC. The txid of a `DISCOVERY` is a free-running counter with no
meaning to the PC. Flags are zero and attempt is 1.

### `PROBE` (PC → C5)

| Offset | Bytes | Field |
| ---: | ---: | --- |
| 0 | 8 | `device_id` filter; all zero matches any C5 |

A matching C5 answers with a unicast `DISCOVERY` to the probe's source address
and port, whether or not it has an active connection. The C5 rate-limits these
replies to one per 100 ms per source.

The PC should send `PROBE` from a socket with a port of its own rather than
from the discovery port. Several PC instances on one host can share the
discovery port, and the host delivers a unicast datagram to only one of them,
so an answer sent to the shared port could reach the wrong instance.

### `HANDSHAKE` request (PC → C5)

| Offset | Bytes | Field |
| ---: | ---: | --- |
| 0 | 8 | `device_id` from the answered `DISCOVERY` |
| 8 | 16 | `c5_nonce` from the answered `DISCOVERY` |
| 24 | 16 | `pc_nonce`, fresh random value per handshake |
| 40 | 8 | `session_id`; zero in key mode |
| 48 | 2 | `data_port`, nonzero |
| 50 | 1+L | `pc_name`, L ≤ 32 |

The txid is 1. The `MODE` flag selects the credential that signs the trailer.

### `HANDSHAKE` response (C5 → PC)

| Offset | Bytes | Field |
| ---: | ---: | --- |
| 0 | 1 | `accepted`: 1 or 0 |
| 1 | 1 | `reason` code |
| 2 | 8 | `session_id`: new in key mode, unchanged in session mode, zero on reject |
| 10 | 4 | `conn_id`: random nonzero connection handle, zero on reject |
| 14 | 1+L | `reason_text`, L ≤ 48 |

An accepted response has flags `RESPONSE` and reason `OK`. A rejected response
has flags `RESPONSE | NACK` and a zero trailer.

### Session requests (PC → C5)

Every session request body starts with the 4-byte `conn_id`.

| Type | Body after `conn_id` | Response |
| --- | --- | --- |
| `PING` | none | `PONG` |
| `STATUS` | none | `ACK` with status bytes |
| `CONFIGURE_CAPTURE` | not yet specified | `NACK` `UNSUPPORTED` until specified |
| `START_CAPTURE` | none | `EPOCH_STARTED` |
| `STOP_CAPTURE` | none | `ACK` |
| `RESTART_CAPTURE` | none | `EPOCH_STARTED` |

Any request may instead receive a `NACK`.

### Responses (C5 → PC)

| Type | Body |
| --- | --- |
| `PONG` (`0x22` + `RESPONSE`) | `conn_id` u32, `capture_state` u8, `capture_epoch` u16 |
| `ACK` | `conn_id` u32, `request_type` u8, result bytes |
| `EPOCH_STARTED` | `conn_id` u32, `request_type` u8, `capture_epoch` u16 |
| `NACK` | `conn_id` u32, `request_type` u8, `reason` u8, `reason_text` (L ≤ 48) |

`capture_state` uses the MCU `CaptureState` values: `STOPPED` 0, `STARTING`
1, `RUNNING` 2, `STOPPING` 3, `FAULT` 4. `ACK` result bytes are empty except
for `STATUS`, whose layout is not yet specified; until then receivers treat
them as opaque.

### Reason codes

| Value | Name | Used by |
| ---: | --- | --- |
| 0 | `OK` | accepted `HANDSHAKE` |
| 1 | `BAD_PROOF` | `HANDSHAKE` |
| 2 | `UNKNOWN_SESSION` | session-mode `HANDSHAKE` |
| 3 | `STALE_NONCE` | `HANDSHAKE` |
| 4 | `WRONG_DEVICE` | `HANDSHAKE` |
| 5 | `UNSUPPORTED` | `NACK` |
| 6 | `BUSY` | `NACK` |
| 7 | `FAILED` | `NACK`: the AG32 rejected the command |
| 8 | `TIMEOUT` | `NACK`: the AG32 did not answer |

## Keys and trailers

`HMAC` is HMAC-SHA256. `‖` is byte concatenation. ASCII labels have no
terminator. `[:16]` keeps the first 16 bytes.

```
key          = device key, UTF-8 bytes
session_key  = HMAC(key,         "FV2SK" ‖ device_id ‖ session_id)        (32 bytes)
conn_key     = HMAC(session_key, "FV2CK" ‖ c5_nonce ‖ pc_nonce)           (32 bytes)

handshake trailer  = HMAC(credential, "FV2HS" ‖ header ‖ body)[:16]
message trailer    = HMAC(conn_key,   "FV2MS" ‖ header ‖ body)[:16]
```

`header` is the 12-byte header exactly as transmitted, including flags,
attempt and txid.

| Packet | Trailer |
| --- | --- |
| `HANDSHAKE` request, key mode | handshake trailer, credential = `key` |
| `HANDSHAKE` request, session mode | handshake trailer, credential = `session_key` |
| Accepted `HANDSHAKE` response | message trailer |
| Rejected `HANDSHAKE` response | 16 zero bytes |
| Session requests and their responses | message trailer |

In key mode the PC derives `session_key` from the key and the `session_id` in
the accepted response, then `conn_key`, and only then verifies the response.
Each side computes `conn_key` once per connection.

The PC stores `device_id`, `session_id` and `session_key` per paired C5, and
never the key. The C5 stores the key and its list of issued session ids and
re-derives `session_key` when needed. Changing the device key invalidates every
session.

The key-mode handshake trailer lets an observer test key guesses offline.
Keys must therefore be device-generated random secrets of at least 128 bits,
for example 26 base32 characters, between 16 and 64 bytes long.

## Validation

A receiver silently drops a datagram unless all of these hold, checked in this
order:

1. Length is at least 12, magic is `0xC543` and version is 2.
2. Type, flags and direction are valid for this receiver; attempt is nonzero.
3. Body length is at most 96 and the datagram length matches it exactly.
4. The body has the exact layout of its type; string lengths are in range.
5. For session packets, the source is the connection's PC control endpoint,
   `conn_id` is the active connection, and the trailer verifies.
6. The txid passes the replay check below.

Only a datagram that passes every check may change state or produce a reply.
`HANDSHAKE` requests are verified as described under the handshake flow.

## Transaction ids and replay protection

Within a connection the PC numbers requests 1, 2, 3 and so on. The handshake
uses txid 1, and each new session request, including `PING`, takes the next
value. A retransmission reuses its txid, increments attempt and recomputes the
trailer. A new connection starts again at 1; its new `conn_key` makes packets
from older connections fail verification. A connection must re-handshake
before its txid would wrap.

The C5 keeps the highest accepted txid `H` and a 64-entry bitmap of txids in
`H-63` through `H`. Only a packet whose trailer verifies may update them.

- txid > `H`: new request; accept it and advance the window.
- `H-63` ≤ txid ≤ `H`, not yet seen: new request; accept it.
- `H-63` ≤ txid ≤ `H`, already seen: duplicate. Replay the cached response if
  there is one; otherwise drop it.
- txid < `H-63` or txid = 0: drop it.

The C5 caches each response for 10 s. The PC accepts a response only if its
txid matches an outstanding request and its trailer verifies, and ignores
further copies.

## Handshake flow

1. While it has no active connection, the C5 broadcasts `DISCOVERY` every
   1 s to the PC discovery port. It also answers `PROBE` at any time.
2. A PC that receives `DISCOVERY` from an unpaired `device_id` asks the user
   for the device key once, then sends a key-mode `HANDSHAKE`. For a paired
   `device_id` it sends a session-mode `HANDSHAKE` without user interaction.
3. The C5 checks, in this order, replying with the first failure:
    - `device_id` is its own, else `WRONG_DEVICE`;
    - `c5_nonce` is one of the last three it issued within the last 10 s and
      has not been consumed, else `STALE_NONCE`;
    - in session mode, `session_id` is in its session store, else
      `UNKNOWN_SESSION`;
    - the handshake trailer verifies, else `BAD_PROOF`.
4. On success the C5 consumes `c5_nonce`, ends any previous connection, issues
   a new random `session_id` in key mode and persists it, picks a random
   nonzero `conn_id`, derives `conn_key`, records the PC control endpoint and
   `data_port`, stops broadcasting, and sends the accepted response.
5. The C5 caches each handshake response by `pc_nonce` for 10 s. A
   retransmitted handshake with the same `pc_nonce` receives the cached
   response.

Rejected responses carry no authentication, so the PC treats them as
advisory. After `UNKNOWN_SESSION` or `BAD_PROOF` in session mode the PC marks
the device as needing pairing, but keeps its stored session until a key-mode
handshake succeeds.

The C5 keeps at least four stored sessions and evicts the least recently used
one when full. Revoking sessions from the PC is not yet specified.

## Liveness and connection end

- The PC sends `PING` every 1 s. `PING` is never retransmitted; the next
  `PING` supersedes it. After three consecutive missing `PONG`s the PC treats
  the C5 as offline and reconnects with `PROBE` and a session-mode handshake.
- The C5 ends the connection after 5 s without a verified session packet, and
  when another handshake succeeds.
- When a connection ends, the C5 stops forwarding data, sends
  `STOP_CAPTURE` to the AG32 if capture is not stopped, discards the
  connection key and response cache, and resumes broadcasting `DISCOVERY`.
  The ended PC is not notified.

## Reliability

Requests other than `PING`, `DISCOVERY` and `PROBE` are retransmitted after
100, 200, 400, 800 and 1,600 ms with the same txid, for at most five
transmissions. Exhausting them is a visible failure.

At most one state-changing request (`CONFIGURE_CAPTURE`, `START_CAPTURE`,
`STOP_CAPTURE`, `RESTART_CAPTURE`) is outstanding. The C5 forwards it to the
AG32 over UART with a fresh UART transaction id and does not reply to
duplicates until the AG32 answers. A different state-changing request that
arrives while one is pending receives `NACK` `BUSY`. `PING` and `STATUS` are
answered while a state change is pending.

A sequence gap, duplicate, reordering or CRC failure in the data stream makes
the PC send `RESTART_CAPTURE` and discard old-epoch decoder state, as in
version 1. The C5 deasserts READY while forwarding it and resumes forwarding
after `EPOCH_STARTED`.

## Implementation status

The ESP32-C5 firmware still implements control version 1 and needs migration.
The PC application's simulator implements the C5 side of this version for
pre-board testing.
