# PC to ESP32-C5 UDP control, v2

Control version 2 replaces [`../v1/CONTROL_UDP.md`](../v1/CONTROL_UDP.md),
which remains frozen. It adds C5 discovery, key-based pairing with persistent
sessions, per-connection authentication of every control packet, ping/pong
liveness, device and camera configuration, firmware update, log forwarding and
optional encryption of the camera data. It removes the CRC-16 and the
PC-facing `HELLO`.

Version 2 was amended on 2026-10-25, before any C5 firmware implemented it:
the body limit grew from 96 to 256 bytes, `CONFIGURE_CAPTURE` and `STATUS`
were specified, and `CONFIGURE_DEVICE`, `DEVICE_INFO`, `DEVICE_ACTION`,
`UPDATE_BEGIN`, `UPDATE_STATUS`, `LOG`, `EVENT`, the `ENCRYPT_DATA` handshake
flag, the `data_flags` handshake byte, the `NACK` `detail` byte and reason
codes 9 to 12 were added. Receivers written against the earlier text must be
updated; no deployed device speaks it.

A second amendment on 2026-10-27, also before any deployment, split long
`LOG` lines into parts (a `part` byte before the text), and added stored
logs: `LOG_READ`, `LOG_DATA`, the `DEVICE_ACTION`s `LOG_DELIVERED`,
`RECORD_NEXT_BOOT`, `CLEAR_LOGS` and `TEST_FAULT`, two `DEVICE_INFO` fields
and fault codes 8 to 10. The stores behind them are described in
[`../../docs/DIAGNOSTIC_LOGS.md`](../../docs/DIAGNOSTIC_LOGS.md).

A third amendment on 2026-10-31 added the connection lifecycle: the
`DISCONNECT` request, the `TAKEOVER` handshake flag and reason 13 `IN_USE`,
so that a held device refuses a second PC unless it forces a takeover, and
`EVENT` `CONNECTION_ENDING`, which tells a PC why its connection ends. See
[Handshake flow](#handshake-flow) and
[Liveness and connection end](#liveness-and-connection-end).

A fourth amendment on 2026-11-02 lets `SAVE` name what it persists, so that one
camera's settings can become boot defaults without the unsaved values of the
others. A `SAVE` without entries still persists the whole domain. See
[Configure requests](#configure-requests).

A fifth amendment on 2026-11-04 keeps with each stored session the `pc_name` of
its last handshake, and `LIST_SESSIONS` reports it. The list no longer fits one
response, so the request names its first entry and the result is one page. See
[`DEVICE_ACTION`](#device_action).

A sixth amendment on 2026-11-07 adds turbo mode: the capture parameters
`TURBO_ENABLE`, `FPS_TARGET`, `FPS_UNLOCK` and the read-only `FRAME_RATE`,
`FRAME_RATE_MAX` and `READOUT_MODE`
([`CONFIG_PARAMS.md`](CONFIG_PARAMS.md)), the minimums 5 for `VBLANK_ROWS`
and 84 for `HBLANK_PIXELS`, and the `EVENT` `CAMERA_TIMING_MARGIN`.

A seventh amendment on 2026-12-22 lets a camera that stopped sending data come
back within the running epoch: the `EVENT` `CAMERA_RECONNECT`, and the
reconnecting bit and the fault code in the camera status bytes of `STATUS`. See
[`STATUS` result](#status-result).

Camera data uses [`DATA_RECORD.md`](DATA_RECORD.md) records. They are
plaintext unless the connection negotiated encryption (see
[Data encryption](#data-encryption)), are never authenticated, and are
protected by their AG32 CRC-32. Configuration parameters are listed in
[`CONFIG_PARAMS.md`](CONFIG_PARAMS.md). The C5-to-AG32 UART link is specified
in [`../uart/CONTROL_UART.md`](../uart/CONTROL_UART.md) and keeps its own
CRC-16.

[`control_golden_vectors.json`](control_golden_vectors.json) contains
byte-exact vectors for the messages below; `tests/proto/test_control_v2.js`
rebuilds and checks them.

## Design notes

- **No CRC.** Every datagram is covered by the 802.11 frame check sequence on
  each Wi-Fi hop and by the UDP checksum end to end. The C5 must keep lwIP UDP
  checksum generation and checking enabled. After discovery, every packet also
  carries an HMAC trailer that is strictly stronger than a CRC.
- **Integrity, not confidentiality, for control.** Control contents are not
  secret and are not encrypted. The trailer prevents forgery, and the
  transaction-id window prevents replay. Consequently Wi-Fi credentials and the
  device key are never sent over this protocol; they are set on the C5 setup
  page or by the provisioning tool.
- **Secrets never go on the air.** The device key, the session key, the
  connection key and the data key are never transmitted. Session ids,
  connection ids, nonces and update tokens are public identifiers.
- **One active PC.** A C5 serves one PC connection at a time. While it is
  held, a handshake from another PC is refused with `IN_USE` unless that PC
  sets `TAKEOVER`, which ends the previous connection.

## Ports and addressing

| Endpoint | Default UDP port | Purpose |
| --- | ---: | --- |
| PC discovery socket | 47530 | Receives broadcast `DISCOVERY`. |
| PC probe socket | chosen by PC | Sends `PROBE`; receives the unicast `DISCOVERY` answer. |
| C5 control socket | 47531 | Sends `DISCOVERY`, `LOG`, `LOG_DATA` and `EVENT`; receives `PROBE`, `HANDSHAKE` and session requests. |
| PC data socket | chosen by PC | Receives data records; announced in `HANDSHAKE`. |
| C5 update socket | 47532 (TCP) | Receives a firmware image after `UPDATE_BEGIN`. |

Both default UDP ports are configurable. The C5 sends `DISCOVERY` from its
control socket, so the PC sends `HANDSHAKE` to the source address and port of
the `DISCOVERY` it answers. The source address and port of an accepted
`HANDSHAKE` become the PC control endpoint for that connection. The C5
ignores session requests from any other endpoint, sends `LOG`, `LOG_DATA`
and `EVENT` to the PC control endpoint, and sends data records to the PC control endpoint's
IP address at `data_port`.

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
| 10 | 2 | Body length `N`, at most 256 |
| 12 | N | Body |
| 12+N | 16 | Trailer (absent for `DISCOVERY` and `PROBE`) |

The datagram length must be exactly `12 + N`, or `12 + N + 16` for types that
carry a trailer. The largest datagram, 284 bytes, needs no IP fragmentation.

Flags:

| Bit | Name | Meaning |
| ---: | --- | --- |
| 0 | `RESPONSE` | Set on every C5 response. Clear on requests and on `LOG`, `LOG_DATA` and `EVENT`. |
| 1 | `NACK` | Set together with `RESPONSE` on `NACK` and on a rejected `HANDSHAKE`. |
| 2 | `MODE` | `HANDSHAKE` request only: 0 = key mode, 1 = session mode. |
| 3 | `ENCRYPT_DATA` | `HANDSHAKE` request only: the PC asks for encrypted data records. |
| 4 | `TAKEOVER` | `HANDSHAKE` request only: end another PC's connection to this C5 (see [Handshake flow](#handshake-flow)). |
| 5–7 | — | Zero. |

Version 1 receivers reject version 2 datagrams by the version byte.

## Types

| Value | Name | Direction | Trailer |
| ---: | --- | --- | --- |
| `0x02` | `STATUS` | PC → C5 | connection |
| `0x03` | `CONFIGURE_CAPTURE` | PC → C5 | connection |
| `0x04` | `START_CAPTURE` | PC → C5 | connection |
| `0x05` | `STOP_CAPTURE` | PC → C5 | connection |
| `0x06` | `RESTART_CAPTURE` | PC → C5 | connection |
| `0x07` | `CONFIGURE_DEVICE` | PC → C5 | connection |
| `0x08` | `DEVICE_INFO` | PC → C5 | connection |
| `0x09` | `DEVICE_ACTION` | PC → C5 | connection |
| `0x0A` | `UPDATE_BEGIN` | PC → C5 | connection |
| `0x0B` | `UPDATE_STATUS` | PC → C5 | connection |
| `0x0C` | `LOG_READ` | PC → C5 | connection |
| `0x0D` | `DISCONNECT` | PC → C5 | connection |
| `0x20` | `DISCOVERY` | C5 → PC | none |
| `0x21` | `HANDSHAKE` | PC → C5 request, C5 → PC response | proof / connection / zero |
| `0x22` | `PING` / `PONG` | PC → C5 request, C5 → PC response | connection |
| `0x23` | `PROBE` | PC → C5 | none |
| `0x80` | `ACK` | C5 → PC | connection |
| `0x81` | `NACK` | C5 → PC | connection |
| `0x82` | `EPOCH_STARTED` | C5 → PC | connection |
| `0x83` | `LOG` | C5 → PC, unsolicited | connection |
| `0x84` | `EVENT` | C5 → PC, unsolicited | connection |
| `0x85` | `LOG_DATA` | C5 → PC, unsolicited | connection |

Types `0x02`–`0x06` and `0x80`–`0x84` keep their AG32 UART values. The UART
`HELLO` is not part of the PC-facing protocol; `HANDSHAKE` replaces it. A
response carries the response type in the header and echoes the request txid.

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
meaning to the PC. Flags are zero and attempt is 1. The device setting
`DISCOVERY_ENABLE` can stop the broadcasts; `PROBE` answers continue.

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
The `ENCRYPT_DATA` flag asks for encrypted data records. The `TAKEOVER` flag
lets the handshake end another PC's connection.

### `HANDSHAKE` response (C5 → PC)

| Offset | Bytes | Field |
| ---: | ---: | --- |
| 0 | 1 | `accepted`: 1 or 0 |
| 1 | 1 | `reason` code |
| 2 | 8 | `session_id`: new in key mode, unchanged in session mode, zero on reject |
| 10 | 4 | `conn_id`: random nonzero connection handle, zero on reject |
| 14 | 1 | `data_flags`: bit 0 = data records of this connection are encrypted; zero on reject |
| 15 | 1+L | `reason_text`, L ≤ 48 |

An accepted response has flags `RESPONSE` and reason `OK`. A rejected response
has flags `RESPONSE | NACK` and a zero trailer. Bits 1–7 of `data_flags` are
zero. In an `IN_USE` reject, `reason_text` is the `pc_name` of the PC holding
the connection; this is the one `reason_text` the PC may interpret, as the
holder's name.

### Session requests (PC → C5)

Every session request body starts with the 4-byte `conn_id`.

| Type | Body after `conn_id` | Success response |
| --- | --- | --- |
| `PING` | none | `PONG` |
| `STATUS` | none | `ACK` with [status bytes](#status-result) |
| `CONFIGURE_CAPTURE` | [configure body](#configure-requests) | `ACK` with configure result |
| `CONFIGURE_DEVICE` | [configure body](#configure-requests) | `ACK` with configure result |
| `START_CAPTURE` | none | `EPOCH_STARTED` |
| `STOP_CAPTURE` | none | `ACK` |
| `RESTART_CAPTURE` | none | `EPOCH_STARTED` |
| `DEVICE_INFO` | none | `ACK` with [device info](#device_info-result) |
| `DEVICE_ACTION` | [action body](#device_action) | `ACK`, with result bytes for `LIST_SESSIONS` |
| `UPDATE_BEGIN` | [update body](#update_begin) | `ACK` with port and token |
| `UPDATE_STATUS` | none | `ACK` with [update status](#update_status-result) |
| `LOG_READ` | [read body](#log_read) | `ACK` with a [log chunk](#log-chunk) |
| `DISCONNECT` | none | `ACK` |

Any request may instead receive a `NACK`.

`START_CAPTURE`, `RESTART_CAPTURE` and an `UPDATE_BEGIN` that starts an update
get `INVALID_STATE` while the C5 erases its recording area, which `CLEAR_LOGS`
and `RECORD_NEXT_BOOT` leave running in the background: the erase stalls the C5
for long enough to overrun the AG32 queues, and an update writes to the same
flash. Bit 4 of the `DEVICE_INFO` log flags is set until the erase ends; the PC
can then send the request again.

### Responses (C5 → PC)

| Type | Body |
| --- | --- |
| `PONG` (`0x22` + `RESPONSE`) | `conn_id` u32, `capture_state` u8, `capture_epoch` u16 |
| `ACK` | `conn_id` u32, `request_type` u8, result bytes |
| `EPOCH_STARTED` | `conn_id` u32, `request_type` u8, `capture_epoch` u16 |
| `NACK` | `conn_id` u32, `request_type` u8, `reason` u8, `detail` u8, `reason_text` (L ≤ 48) |

`capture_state` uses the MCU `CaptureState` values: `STOPPED` 0, `STARTING`
1, `RUNNING` 2, `STOPPING` 3, `FAULT` 4. `ACK` result bytes are empty for
`STOP_CAPTURE`, `DISCONNECT` and every `DEVICE_ACTION` except
`LIST_SESSIONS`.

`NACK` `detail` is the zero-based index of the offending configure entry for
`INVALID_PARAM`, `INVALID_STATE` and `FAILED` on a configure request, and
`0xFF` otherwise. `reason_text` is for people; receivers must not parse it
(the one exception is the `IN_USE` handshake reject).

### Configure requests

`CONFIGURE_CAPTURE` and `CONFIGURE_DEVICE` share one body layout after
`conn_id`:

| Offset | Bytes | Field |
| ---: | ---: | --- |
| 0 | 1 | `op`: 0 `GET`, 1 `SET`, 2 `SAVE`, 3 `RESET` |
| 1 | 1 | `count`: number of entries |
| 2 | … | `count` entries |

An entry is either numeric or a string:

| Form | Layout | Bytes |
| --- | --- | ---: |
| Numeric | `param` u8, `target` u8, `value` i32 | 6 |
| String | `param` u8, `target` = `0xFE`, `value` string (1+L) | 3+L |

`target` is a camera index 0–2 for per-camera parameters and `0xFF` for global
parameters. Entries are processed in order; the body must contain exactly
`count` entries and nothing after them. The parameters, their ranges and
defaults are in [`CONFIG_PARAMS.md`](CONFIG_PARAMS.md).

| `op` | Entries | Effect |
| --- | --- | --- |
| `GET` | parameters to read; `value` ignored and sent as 0 (a string entry sends L = 0). `param` `0xFF` reads every parameter of that target. | none |
| `SET` | parameters with new values | Validates every entry first and applies none if any is invalid. Applied values are volatile until `SAVE`. |
| `SAVE` | none, or entries naming what to persist; `value` ignored and sent as 0 (a string entry sends L = 0). `param` `0xFF` names every saved parameter of that target. | Persists the current values as boot defaults: without entries every one of that command's domain, with entries only those named, while every other saved value stays as stored. Validates every entry first and persists none if any is invalid. |
| `RESET` | none, or `param` `0xFF` entries naming targets | Restores the factory defaults of all, or of the named targets, and applies them. Volatile until `SAVE`. |

The `ACK` result of a configure request is `op` u8, `count` u8 and the
entries, in request order, with the values now in effect (a wildcard `GET`
expands into one entry per parameter). Applied values can differ from
requested ones: for example, the achieved XCLK after divider rounding or an
exposure rounded to whole rows. `SAVE`, with or without entries, and `RESET`
without entries answer with `count` 0.

Naming any of `ROI_SCALE`, `ROI_X` and `ROI_Y` in a `SAVE` persists all three
for that camera. The range of the window depends on the scale, so a window
saved without its scale could be refused when the profile is applied at boot.

A configure request fails with:

- `INVALID_PARAM`: an unknown parameter, a wrong target or entry form, a value
  out of range, a `SET` of a read-only parameter, a `SAVE` naming a parameter
  that is not saved (read-only, `RAW_REG`, `CONFIRM`), or a malformed entry
  list.
- `INVALID_STATE`: a `SET` or `RESET` that would change a parameter marked
  *stopped* while capture is not `STOPPED`. The PC stops capture, configures,
  and restarts.
- `DENIED`: a parameter that needs the device setting `DEBUG_ENABLE`, or
  lowering `DATA_ENCRYPTION` without the confirmation entry.
- `FAILED`: the AG32 could not apply an entry (an SCCB error). Entries before
  `detail` may have been applied; a `GET` shows the current values. A `SAVE`
  gets it with `detail` `0xFF` when the C5 cannot write its flash: the values
  in effect do not change, but they are not saved.
- `TIMEOUT`: the AG32 did not answer. A capture `SAVE` reads the values from
  the AG32 first, so it then persists nothing.

Every configure request is state-changing for the purposes of
[Reliability](#reliability), including `GET`, so that its reply reflects the
results of any `SET` before it.

### `STATUS` result

| Offset | Bytes | Field |
| ---: | ---: | --- |
| 0 | 1 | `capture_state` |
| 1 | 2 | `capture_epoch` |
| 3 | 1 | `data_flags` of this connection |
| 4 | 4 | C5 records forwarded |
| 8 | 4 | C5 records dropped (no PC, send failure, Wi-Fi stalled for longer than the C5 may wait, or no memory for a new receive buffer) |
| 12 | 4 | C5 send retries (no free Wi-Fi TX buffer) |
| 16 | 4 | C5 READY-low events |
| 20 | 4 | C5 UART link errors (timeouts and bad frames) |
| 24 | 4 | AG32 records sent |
| 28 | 4 | AG32 SPI errors |
| 32 | 4 | AG32 source overruns |
| 36 | 4 | AG32 queue overruns |
| 40 | 4 | AG32 CRC errors |
| 44 | 4 | AG32 DMA errors |
| 48 | 4 | AG32 control errors (CRC and format) |
| 52 | 3 | Camera status, one byte per camera: bit 0 present, bit 1 configured, bit 2 fault, bit 3 reconnecting, bits 4–6 camera fault code while bit 2 is set |
| 55 | 1 | Wi-Fi RSSI, i8 dBm |
| 56 | 1 | Wi-Fi primary channel |
| 57 | 1 | Wi-Fi PHY mode: 0 11a, 1 HT20, 2 HT40, 3 VHT20, 4 HE20, 5 11b/g, 255 other |
| 58 | 4 | C5 minimum free heap since boot, bytes |

AG32 counters come from its last `STATUS` reply over UART and wrap modulo
2^32. The C5 refreshes them at most every 100 ms.

A camera with the fault bit set, or without the configured bit, is left out of
capture: the AG32 runs the others without it and its stream sends no
records. A PC must not take the silence of that stream for a stall. The AG32
leaves a camera out when it sends no data for 500 ms and tries to bring it back
by itself, within the same epoch
([`CONTROL_UART.md`](../uart/CONTROL_UART.md#camera-reconnection)): the camera
is reconnecting at first (`EVENT` `CAMERA_RECONNECT`), faulted after three
failed attempts (`EVENT` `CAMERA_FAULT`, usually code 5 `NO_FRAMES`), and tried
again every 10 s after that. Its stream then continues with the next sequence
number. The camera fault codes are in
[`CONTROL_UART.md`](../uart/CONTROL_UART.md#fault-codes).

The camera status bytes can be older than an `EVENT` about the same camera,
because the C5 answers from its last AG32 `STATUS`. A PC lets the event win for
1 s.

### `DEVICE_INFO` result

| Offset | Bytes | Field |
| ---: | ---: | --- |
| 0 | 8 | `device_id` |
| 8 | 4 | C5 uptime, seconds |
| 12 | 1 | C5 reset reason (`esp_reset_reason_t` value) |
| 13 | 1 | Last fault code, 0 for none ([fault codes](#fault-codes)) |
| 14 | 2 | Faults recorded since the last factory reset |
| 16 | 1 | AG32 UART control version |
| 17 | 4 | AG32 `boot_id` |
| 21 | 8 | First 8 bytes of the SHA-256 of the AG32 bitstream in use |
| 29 | 1+L | C5 firmware identity, L ≤ 32: the build version (release number and `git describe --dirty`) and the first 8 hexadecimal digits of the app ELF SHA-256, for example `1.2.0+g1a2b3c4.3fa81c02` |
| … | 1+L | AG32 firmware identity, L ≤ 32: the `HELLO` version of [`../uart/CONTROL_UART.md`](../uart/CONTROL_UART.md), with the CRC-32 of the AG32 flash image |
| … | 1+L | Device name, L ≤ 32 |
| … | 1 | Image flags: bit 0 this C5 image still waits for its healthy run (rollback pending), bit 1 an earlier image was rolled back, bit 2 the AG32 was programmed during this boot, bit 3 an external debug probe is active on the AG32 SWD port (the C5 leaves the AG32 alone) |
| … | 4 | `boot_number` of this boot ([`DIAGNOSTIC_LOGS.md`](../../docs/DIAGNOSTIC_LOGS.md#record-format)) |
| … | 1 | Log flags: bit 0 a recording is armed for the next boot, bit 1 this boot is being recorded, bit 2 a recording of an earlier boot is stored, bit 3 the recording area is full, bit 4 the recording area is being erased |

#### Fault codes

These codes are shared with the C5 setup page and with `EVENT`.

| Value | Fault |
| ---: | --- |
| 0 | none |
| 1 | crash loop: 3 boots without reaching a healthy run |
| 2 | Wi-Fi station failure |
| 3 | AG32 unreachable |
| 4 | AG32 programming failed |
| 5 | camera fault: no camera came up, so capture cannot start (a bad camera among working ones is left out of capture, not a fault) |
| 6 | capture fault loop |
| 7 | no Wi-Fi credentials |
| 8 | panic |
| 9 | watchdog reset |
| 10 | brownout |

Codes 8 to 10 are recorded at the boot after the reset, from the reset reason
and the panic information the panic handler kept.

### `DEVICE_ACTION`

| Offset | Bytes | Field |
| ---: | ---: | --- |
| 0 | 1 | `action` |
| 1 | … | arguments |

| Value | Action | Arguments | Behaviour |
| ---: | --- | --- | --- |
| 1 | `REBOOT` | none | `ACK`, then `EVENT` `CONNECTION_ENDING` `RESTART`; the C5 restarts after 200 ms. |
| 2 | `REBOOT_AG32` | none | Stops capture, resets the AG32 through nRST and re-sends the saved capture profile. Answers `ACK` once accepted, since the AG32 bring-up outlasts the retransmissions ([Reliability](#reliability)); `EVENT` `AG32_REBOOTED` follows once `HELLO` succeeded, and an AG32 that stays silent is retried and recorded like at boot (fault 3). On an encrypted connection the C5 then ends the connection with `CONNECTION_ENDING` `REKEY`, since the new AG32 boot repeats its epochs under the data key ([Data encryption](#data-encryption)); the PC reconnects and gets `AG32_REBOOTED` on the new one. |
| 3 | `ENTER_SETUP` | none | `ACK`, then `CONNECTION_ENDING` `RESTART`; the C5 restarts into setup mode. |
| 4 | `FACTORY_RESET` | `confirm` u32 = `0x4D524643` | `ACK`, then `CONNECTION_ENDING` `RESTART`; the C5 then erases Wi-Fi credentials, sessions and all settings (the device key stays) and restarts into setup mode. A wrong `confirm` gets `DENIED`. |
| 5 | `LIST_SESSIONS` | `first` u8: index of the first entry wanted | `ACK` with one page of the session list below. |
| 6 | `REVOKE_SESSION` | `session_id` 8 bytes | Removes that session, or every session except the current one when `session_id` is zero. Revoking the current session gets `INVALID_PARAM`. |
| 7 | `LOG_DELIVERED` | `area` u8, `generation` u32 | Marks that area generation as received by the PC, so the C5 stops pushing it on connection. A generation other than the area's current one gets `INVALID_PARAM`. |
| 8 | `RECORD_NEXT_BOOT` | `arm` u8: 1 arm, 0 disarm | Arming saves the one-shot flag, discards any stored recording and starts erasing the recording area in the background; `DEVICE_INFO` log flags show the progress. Needs capture `STOPPED` (`INVALID_STATE`) and no update running (`UPDATE_ACTIVE`). Disarming keeps the erased area. |
| 9 | `CLEAR_LOGS` | `confirm` u32 = `0x4D524643` | Erases the fault history, the recording, the previous boot log and the delivered marks; `boot_number` keeps counting. The recording area is erased in the background, as for `RECORD_NEXT_BOOT`. Same state requirements as `RECORD_NEXT_BOOT`. A wrong `confirm` gets `DENIED`. |
| 10 | `TEST_FAULT` | `kind` u8: 0 panic, 1 watchdog | For testing the fault history: `ACK`, then `CONNECTION_ENDING` `RESTART`; after 200 ms the C5 crashes on purpose, with an illegal instruction (kind 0) or by blocking interrupts until the interrupt watchdog resets it (kind 1). The next boot records fault 8 or 9. Needs the device setting `DEBUG_ENABLE` (`DENIED` otherwise); another kind gets `INVALID_PARAM`. |

`0x4D524643` is the ASCII bytes `CFRM` read as a little-endian u32. The C5
answers `ACK` before an action that restarts it, so the PC sees the result; a
retransmission after the restart is lost with the connection.

`LIST_SESSIONS` result: `total` u8 (all stored sessions), `count` u8 (entries in
this page), then `count` entries of `session_id` (8 bytes), `idle_s` u32 (seconds
since its last handshake), `current` u8 (1 for the session of this connection)
and `pc_name` (1+L, L ≤ 32; the name in its last handshake, empty when that
handshake gave none or the session predates this field). The C5 stores at most 8
sessions.

A page holds as many whole entries as fit the response, and always at least one
when `first` is below `total`; `first` at or above `total` gets `count` 0. The PC
asks again from `first` + `count` until it has `total` entries. Eight sessions
with full names take two pages.

### `UPDATE_BEGIN`

| Offset | Bytes | Field |
| ---: | ---: | --- |
| 0 | 4 | `image_bytes`; 0 cancels a pending update |
| 4 | 32 | SHA-256 of the whole image |
| 36 | 1+L | `version`, L ≤ 32, for display |

The C5 answers `INVALID_STATE` unless capture is `STOPPED`, no log erase is
running ([Session requests](#session-requests-pc--c5)) and its running image is
confirmed (not waiting for its healthy run, during which ESP-IDF keeps the
other slot as the rollback image), `UPDATE_ACTIVE` while another update is
receiving or verifying, and `INVALID_PARAM` if the image does not fit its
update partition. The `ACK` result is the TCP `port` u16 followed by a random
16-byte `token`.

The PC then opens a TCP connection to the C5 address at `port` within 10 s,
sends the token followed by exactly `image_bytes` bytes, and waits for the C5
to close the connection. The C5 aborts after 10 s without a connection or
without received data, on a wrong token, and on more than `image_bytes` bytes.
The format and the boot-time handling of the image are in
[`../../docs/FIRMWARE_UPDATE.md`](../../docs/FIRMWARE_UPDATE.md).

The token travels in an unencrypted packet and only keeps stray connections
out. Authenticity comes from the SHA-256, which arrived in an authenticated
`UPDATE_BEGIN`: an image that does not hash to it is rejected. A verified
image does not boot until the PC sends `DEVICE_ACTION` `REBOOT`.

### `UPDATE_STATUS` result

| Offset | Bytes | Field |
| ---: | ---: | --- |
| 0 | 1 | `state`: 0 idle, 1 waiting for TCP, 2 receiving, 3 verifying, 4 ready (verified, boots on the next restart), 5 failed; after the restart into the update: 6 self-test, 7 confirmed, 8 rolled back |
| 1 | 4 | Bytes received |
| 5 | 4 | `image_bytes` of the update |
| 9 | 1 | `error`: 0 none, 1 timeout, 2 wrong token, 3 wrong length, 4 SHA-256 mismatch, 5 invalid image, 6 flash error, 7 cancelled; why an update rolled back: 8 AG32 images damaged, 9 AG32 programming failed, 10 AG32 not paired, 11 camera regression, 12 capture regression, 13 Wi-Fi regression, 14 self-test timeout, 15 reset during self-test |
| 10 | 1 | `detail`: the camera (11) or stream (12) that regressed, otherwise `0xFF` |
| 11 | 1+L | `target`: the C5 identity of the update (`DEVICE_INFO`), L ≤ 32; empty until known |

States 0 to 5 describe a transfer of the current boot. Without one, states 6
to 8 come from the record of the last update, which survives the restart into
it and a rollback out of it
([`../../docs/FIRMWARE_UPDATE.md`](../../docs/FIRMWARE_UPDATE.md#self-test)).
The PC sends `REBOOT` once the state is *ready*; the old image then records
its self-test baseline for a few seconds and restarts. The PC reconnects and
polls until *confirmed* or *rolled back* with its image's identity as
`target`, and reports the update as successful only on *confirmed*. A
`REBOOT` during *self-test* rolls the update back. A new `UPDATE_BEGIN`
replaces the record. The C5 identity of an image file is its app description
version (offset 48 of the image, 32 bytes) and the first 4 bytes of its app
ELF SHA-256 (offset 176) in lower-case hexadecimal, joined by a dot.

### `LOG` (C5 → PC)

| Offset | Bytes | Field |
| ---: | ---: | --- |
| 0 | 4 | `conn_id` |
| 4 | 1 | `source`: 0 C5, 1 AG32 |
| 5 | 1 | `level`: 0 error, 1 warning, 2 info, 3 debug |
| 6 | 2 | Lines the source dropped before this one, saturating |
| 8 | 4 | Source uptime, milliseconds |
| 12 | 1 | `part`: bits 0–6 part index from 0, bit 7 more parts follow |
| 13 | 1+L | `text` of this part, L ≤ 242, without a line terminator |

The C5 sends `LOG` only for the sources selected by the device setting
`LOG_FORWARD` and at or above their configured levels.

A line is at most 512 bytes ([`DIAGNOSTIC_LOGS.md`](../../docs/DIAGNOSTIC_LOGS.md#line-length)).
One longer than 242 bytes goes out as consecutive `LOG` messages with part
indices 0, 1, 2 and bit 7 set on all but the last; every part repeats the
fields at offsets 4 to 11, and only the last part may be shorter than 242
bytes. Parts split bytes, not characters: the PC joins the texts before
decoding them as UTF-8. Part 0 always starts a new line, so a PC that misses
a part sees either a part index out of order or a new part 0 while it waits;
it then shows what it has, marked as incomplete.

### `LOG_READ`

| Offset | Bytes | Field |
| ---: | ---: | --- |
| 0 | 1 | `area`: 0 `FAULTS`, 1 `RECORDING`, 2 `PREVIOUS_BOOT`, 3 `CURRENT_BOOT` |
| 1 | 4 | `generation` to read, 0 for whatever the area holds now |
| 5 | 4 | `offset` in the area stream |

The areas, generations, offsets and the record stream are defined in
[`DIAGNOSTIC_LOGS.md`](../../docs/DIAGNOSTIC_LOGS.md#areas-and-offsets).
The `ACK` result is a [log chunk](#log-chunk) of up to 237 data bytes
starting at `offset`, or at the oldest byte still kept if that is later.
An `offset` at or past the end gives an empty chunk. An unknown area or a
nonzero generation that the area no longer holds gets `INVALID_PARAM`; the
PC reads the area again with generation 0. `LOG_READ` is not state-changing.

### `LOG_DATA` (C5 → PC)

| Offset | Bytes | Field |
| ---: | ---: | --- |
| 0 | 4 | `conn_id` |
| 4 | … | [log chunk](#log-chunk) of up to 237 data bytes |

After an accepted handshake the C5 pushes each stored area that the PC has
not confirmed with `DEVICE_ACTION` `LOG_DELIVERED`, from offset 0 to the end,
in consecutive chunks. Which areas it pushes, and the pacing that keeps the
push from disturbing the camera stream, are in
[`DIAGNOSTIC_LOGS.md`](../../docs/DIAGNOSTIC_LOGS.md#delivery-to-the-pc).
The PC fills chunks it did not receive with `LOG_READ`.

### Log chunk

| Offset | Bytes | Field |
| ---: | ---: | --- |
| 0 | 1 | `area` |
| 1 | 1 | `flags`: bit 0 this chunk reaches the end of the area as it is now |
| 2 | 4 | `generation` of the area |
| 6 | 4 | `offset` of the first data byte |
| 10 | 4 | `total`: the end offset of the area as it is now |
| 14 | n | Record stream bytes, n ≤ 237 |

A chunk may end inside a record; the next chunk continues it. For the areas
that grow (`RECORDING` while it is recorded, `CURRENT_BOOT`), `total` and bit
0 describe the moment the chunk was made.

### `EVENT` (C5 → PC)

| Offset | Bytes | Field |
| ---: | ---: | --- |
| 0 | 4 | `conn_id` |
| 4 | 1 | `event` |
| 5 | … | event data |

| Value | Event | Data |
| ---: | --- | --- |
| 1 | `AG32_REBOOTED` | `boot_id` u32, AG32 reset cause u8 |
| 2 | `CAPTURE_STATE` | `capture_state` u8, `capture_epoch` u16; sent when capture changes without a PC request |
| 3 | `CAPTURE_FAULT` | AG32 fault code u8 ([`CONTROL_UART.md`](../uart/CONTROL_UART.md)), `capture_epoch` u16 |
| 4 | `CAMERA_FAULT` | camera u8, camera fault code u8 ([`CONTROL_UART.md`](../uart/CONTROL_UART.md#fault-codes)); the AG32 leaves that camera out of capture and tries it again every 10 s |
| 5 | `CONFIG_CHANGED` | domain u8: 0 capture, 1 device; sent after a change that did not come from this connection |
| 6 | `UPDATE_PROGRESS` | `UPDATE_STATUS` result bytes |
| 7 | `ENCRYPTION_POLICY` | previous `DATA_ENCRYPTION` u8, new u8 |
| 8 | `CONNECTION_ENDING` | `reason` u8, `pc_name` (1+L, L ≤ 32; the new PC's name for `reason` 1 `TAKEN_OVER`, empty otherwise); sent just before the C5 ends this connection, see [Liveness and connection end](#liveness-and-connection-end) |
| 9 | `CAMERA_TIMING_MARGIN` | camera u8, Hb in effect u16, margin steps u8; the AG32's drift watchdog lengthened that camera's row, so its frame rate may be lower ([`../../docs/CAMERA_TIMING.md`](../../docs/CAMERA_TIMING.md#drift-watchdog)) |
| 10 | `CAMERA_RECONNECT` | camera u8, state u8: 1 the camera left capture and the AG32 is setting it up again, 0 it delivers data again ([`CONTROL_UART.md`](../uart/CONTROL_UART.md#camera-reconnection)) |

`LOG`, `LOG_DATA` and `EVENT` carry flags 0 and attempt 1. Their txid is one
C5 counter that starts at 1 for each connection and is independent of the
PC's txids. The PC accepts such a datagram only if its trailer verifies and
its txid is greater than the last one it accepted, so a replayed or reordered
copy is dropped. None is acknowledged or retransmitted; a lost `EVENT` is
recovered by `STATUS` and `DEVICE_INFO`, and a lost `LOG_DATA` chunk by
`LOG_READ`.

### Reason codes

| Value | Name | Used by |
| ---: | --- | --- |
| 0 | `OK` | accepted `HANDSHAKE` |
| 1 | `BAD_PROOF` | `HANDSHAKE` |
| 2 | `UNKNOWN_SESSION` | session-mode `HANDSHAKE` |
| 3 | `STALE_NONCE` | `HANDSHAKE` |
| 4 | `WRONG_DEVICE` | `HANDSHAKE` |
| 5 | `UNSUPPORTED` | `NACK`: unknown request type or action |
| 6 | `BUSY` | `NACK`: another state-changing request is pending |
| 7 | `FAILED` | `NACK`: the AG32 rejected the command or could not apply it, or the C5 could not write its flash |
| 8 | `TIMEOUT` | `NACK`: the AG32 did not answer |
| 9 | `INVALID_STATE` | `NACK`: not allowed in the current capture or update state, or during a log erase |
| 10 | `INVALID_PARAM` | `NACK`: bad parameter, value or argument |
| 11 | `DENIED` | `NACK`: needs `DEBUG_ENABLE` or a confirmation |
| 12 | `UPDATE_ACTIVE` | `NACK`: an update is in progress; `HANDSHAKE`: a takeover is refused while an update is in progress |
| 13 | `IN_USE` | `HANDSHAKE`: another PC holds the connection and the request did not set `TAKEOVER` |

## Keys and trailers

`HMAC` is HMAC-SHA256. `‖` is byte concatenation. ASCII labels have no
terminator. `[:16]` keeps the first 16 bytes.

```
key          = device key, UTF-8 bytes
session_key  = HMAC(key,         "FV2SK" ‖ device_id ‖ session_id)        (32 bytes)
conn_key     = HMAC(session_key, "FV2CK" ‖ c5_nonce ‖ pc_nonce)           (32 bytes)
data_key     = HMAC(conn_key,    "FV2DK")[:16]                            (16 bytes)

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
| Session requests and their responses, `LOG`, `LOG_DATA`, `EVENT` | message trailer |

In key mode the PC derives `session_key` from the key and the `session_id` in
the accepted response, then `conn_key`, and only then verifies the response.
Each side computes `conn_key` once per connection.

The PC stores `device_id`, `session_id` and `session_key` per paired C5, and
never the key. The C5 stores the key and its list of issued session ids and
re-derives `session_key` when needed. Changing the device key invalidates every
session.

### Device key

The device key is also the WPA2 passphrase of the C5 setup access point, so
it is typed by people. It is UTF-8, 16 to 63 bytes long (the WPA2 passphrase
limit), and has at least 100 bits of entropy. The provisioning tool and the
C5's own generator draw 8 words uniformly from the EFF large wordlist (7,776
words), capitalise the first letter of each and concatenate them, for example
`CobaltRiverMuffinTundraSwiftLanternOrbitFable`, and draw again while the result
is longer than 63 bytes. That gives about 103 bits.

The key-mode handshake trailer lets an observer test key guesses offline. A
key chosen by a person rather than generated must not be used.

## Validation

A receiver silently drops a datagram unless all of these hold, checked in this
order:

1. Length is at least 12, magic is `0xC543` and version is 2.
2. Type, flags and direction are valid for this receiver; attempt is nonzero.
3. Body length is at most 256 and the datagram length matches it exactly.
4. The body has the exact layout of its type; string lengths are in range.
   For configure requests this covers the entry list framing; parameter
   values are checked afterwards and answered with `NACK`.
5. For session packets, the source is the connection's PC control endpoint,
   `conn_id` is the active connection, and the trailer verifies.
6. The txid passes the replay check below (C5), or is a txid the PC is waiting
   for or, for `LOG`, `LOG_DATA` and `EVENT`, greater than the last accepted
   one (PC).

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

The C5 caches up to the 16 most recent responses, each for 10 s. The PC
accepts a response only if its txid matches an outstanding request and its
trailer verifies, and ignores further copies.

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
    - the handshake trailer verifies, else `BAD_PROOF`;
    - if a connection is active, the [in-use rules](#in-use-and-takeover)
      allow this handshake, else `UPDATE_ACTIVE` or `IN_USE`. The request
      was verified, so these two rejects consume `c5_nonce` as an acceptance
      does; a captured request cannot be replayed later.
4. On success the C5 consumes `c5_nonce`, ends any previous connection (with
   the notice described under [In-use and takeover](#in-use-and-takeover)), issues
   a new random `session_id` in key mode and persists it, picks a random
   nonzero `conn_id`, derives `conn_key`, decides `data_flags` (below),
   records the PC control endpoint and `data_port`, stops broadcasting, and
   sends the accepted response.
5. The C5 caches each handshake response by `pc_nonce` for 10 s. A
   retransmitted handshake with the same `pc_nonce` receives the cached
   response.

Rejected responses carry no authentication, so the PC treats them as
advisory. After `UNKNOWN_SESSION` or `BAD_PROOF` in session mode the PC marks
the device as needing pairing, but keeps its stored session until a key-mode
handshake succeeds.

The C5 keeps 8 stored sessions and evicts the least recently used one when
full. `DEVICE_ACTION` `REVOKE_SESSION` removes sessions explicitly.

### In-use and takeover

While a connection is active, a handshake that passed every other check is
decided in this order:

1. A session-mode handshake with the `session_id` of the active connection is
   accepted without `TAKEOVER`. This is the same PC reclaiming a connection it
   lost, for example after a Wi-Fi drop or an application restart. A key-mode
   handshake never matches, since it carries no `session_id`. Unless the
   handshake comes from the old connection's PC control endpoint, the old
   connection gets `EVENT` `CONNECTION_ENDING` `REPLACED`, so that two
   application instances, or PCs that share a copied session, do not reclaim
   the device from each other in turn.
2. While an update is in progress (`UPDATE_STATUS` state 1, 2 or 3), any other
   handshake is rejected with `UPDATE_ACTIVE`, even with `TAKEOVER`.
3. Without `TAKEOVER`, it is rejected with `IN_USE`, and `reason_text` is the
   holder's `pc_name`.
4. With `TAKEOVER`, the C5 sends `EVENT` `CONNECTION_ENDING` `TAKEN_OVER`,
   carrying the new PC's `pc_name`, to the holder, then accepts.

The C5 answers `IN_USE` only to a handshake whose trailer verified, so a party
without the device key or a stored session cannot ask who holds the device;
`DISCOVERY` carries just the `active` byte. The name is not secret, though: the
reject and the holder's own handshake carry it in clear. An `IN_USE` reject is
unauthenticated like every reject, so the PC treats it as advisory, shows the
name as unverified, and may still retry with `TAKEOVER`.

The PC never sets `TAKEOVER` on its own: after `IN_USE` it asks the user, and
an automatic connection instead waits until `DISCOVERY` reports `active` 0.
Since the reject consumed `c5_nonce`, the retry with `TAKEOVER` first sends
`PROBE` for a fresh one, and uses a fresh `pc_nonce`.

## Data encryption

The C5 sets `data_flags` bit 0 (encrypted) in the accepted handshake response
according to its `DATA_ENCRYPTION` device setting:

| `DATA_ENCRYPTION` | PC sent `ENCRYPT_DATA` | PC did not |
| --- | --- | --- |
| 0 off | plaintext | plaintext |
| 1 allowed (default) | encrypted | plaintext |
| 2 required | encrypted | encrypted |

The choice holds for the whole connection. A PC that cannot decrypt, or that
asked for encryption and received plaintext, ends the connection with
`DISCONNECT`. The PC should store per paired device that it requires encryption and
refuse a connection that comes up unencrypted, so that a downgrade needs a
deliberate change on the PC as well.

`data_flags` is inside the authenticated accepted response, so it cannot be
altered in transit. Changing `DATA_ENCRYPTION` is an authenticated
`CONFIGURE_DEVICE` request from the connected PC. A change to a lower value
(required to allowed or off, allowed to off) also needs the confirmation entry
described in [`CONFIG_PARAMS.md`](CONFIG_PARAMS.md), takes effect only for
later connections, and makes the C5 log it and send `EVENT`
`ENCRYPTION_POLICY`.

Encrypted records use `data_key` and the layout in
[`DATA_RECORD.md`](DATA_RECORD.md#encryption). The C5 ends an encrypted
connection when the AG32 reboots or before a capture epoch or a stream
sequence would repeat inside it, so that a counter block never repeats under
one key.

## Liveness and connection end

- The PC sends `PING` every 1 s. `PING` is never retransmitted; the next
  `PING` supersedes it. After three consecutive missing `PONG`s the PC treats
  the C5 as offline and reconnects with `PROBE` and a session-mode handshake.
- The PC ends its connection with `DISCONNECT`, for example when the user
  disconnects or the application exits. The C5 answers `ACK` and then ends
  the connection. A retransmission after that end finds no connection and is
  dropped, so the PC waits about 300 ms for the `ACK` and then considers the
  connection ended either way.
- The C5 also ends the connection after 5 s without a verified session packet,
  when another handshake succeeds, in the encryption cases above, and when it
  restarts. A restarting action keeps the connection, and its response cache,
  until the restart itself, so a retransmitted request still gets its cached
  `ACK`. From that `ACK` until the restart the C5 drops every `HANDSHAKE`, so
  no PC connects in between, broadcasts no `DISCOVERY`, and does not end the
  connection for idleness, since the PC was told and may stop pinging.
- When a connection ends, the C5 stops forwarding data, sends
  `STOP_CAPTURE` to the AG32 if capture is not stopped, discards the
  connection and data keys and the response cache, and resumes broadcasting
  `DISCOVERY` at once. A state-changing request still pending gets no
  response.
- Except after `DISCONNECT`, whose `ACK` already tells the PC, the C5 sends
  `EVENT` `CONNECTION_ENDING` to the ended PC just before it ends the
  connection, or right after the `ACK` of a restarting action, signed with
  that connection's key. It is best
  effort like every `EVENT`; a PC that misses it notices the end by its
  missing `PONG`s.

  | `reason` | Name | When | PC reaction |
  | ---: | --- | --- | --- |
  | 1 | `TAKEN_OVER` | another PC's handshake set `TAKEOVER`; `pc_name` names it | stays disconnected and does not reconnect by itself; shows who took over |
  | 2 | `RESTART` | the C5 restarts after the `ACK` of `REBOOT`, `ENTER_SETUP`, `FACTORY_RESET` or `TEST_FAULT` | treats the device as offline and reconnects as usual |
  | 3 | `REKEY` | an encrypted connection must end: the AG32 rebooted, or an epoch or sequence would repeat under the data key | reconnects at once |
  | 4 | `IDLE` | 5 s without a verified session packet | reconnects at once |
  | 5 | `REPLACED` | a handshake with this connection's session from another endpoint | stays disconnected and does not reconnect by itself |

  The PC reads `pc_name` only for `TAKEN_OVER` and ignores it otherwise; an
  unknown `reason` is handled like `IDLE`. The PC also ignores
  `CONNECTION_ENDING` for a connection it has already given up, for example
  its own previous connection after it reconnected.

  A PC that missed `TAKEN_OVER` and reconnects with its own session gets
  `IN_USE`, so two PCs do not take the device back and forth.

## Reliability

Requests other than `PING`, `DISCOVERY` and `PROBE` are retransmitted after
100, 200, 400, 800 and 1,600 ms with the same txid, for at most five
transmissions. Exhausting them is a visible failure.

At most one state-changing request (`CONFIGURE_CAPTURE`, `CONFIGURE_DEVICE`,
`START_CAPTURE`, `STOP_CAPTURE`, `RESTART_CAPTURE`, `DEVICE_ACTION`,
`UPDATE_BEGIN`) is outstanding. The C5 forwards AG32 commands over UART with
a fresh UART transaction id and does not reply to duplicates until the AG32
answers. A different state-changing request that arrives while one is pending
receives `NACK` `BUSY`. `PING`, `STATUS`, `DEVICE_INFO`, `UPDATE_STATUS` and
`LOG_READ` are answered while a state change is pending. `DISCONNECT` is
answered and ends the connection even while a state change is pending.

A sequence gap, duplicate, reordering or CRC failure in the data stream makes
the PC send `RESTART_CAPTURE` and discard old-epoch decoder state, as in
version 1. The C5 keeps READY under normal flow control and keeps forwarding
while the restart runs: holding READY low would make the AG32 overrun its
queues. Records of the old epoch may still arrive after `EPOCH_STARTED`; the
PC drops them by their epoch field.

## Implementation status

The ESP32-C5 firmware implements this version, amendment included (production
plan milestones M3 to M5 in
[`../../docs/PRODUCTION_FIRMWARE_PLAN.md`](../../docs/PRODUCTION_FIRMWARE_PLAN.md)).
The PC repo's protocol crate, client and simulator follow the amended text
since milestone M6, the second amendment since milestone M7, the third since
milestone M8, the fourth since milestone M9 and the fifth since milestone M10.
The C5 follows each amendment from the same milestone.
