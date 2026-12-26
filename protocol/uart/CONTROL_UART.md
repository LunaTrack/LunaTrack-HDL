# ESP32-C5 to AG32 UART control, v2

UART control version 2 is the link between the C5 (master) and the AG32 on
UART1. It replaces version 1, which was described in
[`../../docs/AG32_ESP32C5_TRANSPORT.md`](../../docs/AG32_ESP32C5_TRANSPORT.md)
and is implemented by the bring-up firmware. Version 2 adds a richer `HELLO`,
specifies `CONFIGURE_CAPTURE`, adds `SET_LOG_LEVEL`, unsolicited `LOG` and
`EVENT` frames from the AG32, a reason and detail byte in `NACK`, and raises
the payload limit from 48 to 240 bytes.

[`uart_golden_vectors.json`](uart_golden_vectors.json) holds byte-exact
frames; `tests/proto/test_control_uart.js` rebuilds and checks them.

## Physical link

UART1, 921,600 baud, 8-N-1, no flow control. AG32 TX is package pin 40 and RX
pin 42; the C5 receives on GPIO23 and transmits on GPIO24.

## Framing

Each frame is COBS-encoded and terminated by one `0x00` byte. The decoded
frame is:

| Offset | Bytes | Field |
| ---: | ---: | --- |
| 0 | 1 | Version `2` |
| 1 | 1 | Type |
| 2 | 2 | Transaction id (txid), little-endian |
| 4 | 2 | Payload length `N`, little-endian, at most 240 |
| 6 | N | Payload |
| 6+N | 2 | CRC-16/CCITT-FALSE of bytes 0 to 5+N, little-endian |

CRC-16/CCITT-FALSE uses polynomial `0x1021`, initial value `0xFFFF`, no
reflection and no final XOR; its `123456789` check value is `0x29B1`.

A decoded frame is 8 to 248 bytes, an encoded one at most 249 bytes plus the
terminator. A receiver discards bytes until a terminator once its buffer would
overflow, and drops a frame whose version, length or CRC is wrong; it counts
CRC and format errors separately. A version 1 receiver rejects version 2
frames by the version byte and vice versa.

The AG32 sends one `0x00` byte as soon as UART1 is up. The C5 sees line noise
while the AG32 is in reset and starts its UART; the delimiter ends that noise
as a frame of its own instead of letting it corrupt the first real frame.
The C5 ignores a run shorter than the shortest frame (9 encoded bytes) without
counting it as an error, since only noise produces one.

The C5 sends one `0x00` byte before each request as well. It ends the remains of
a request that lost its terminator on the way, which would otherwise join the next
request and spoil it too. After an intact request it makes an empty frame, which
the AG32 ignores.

The AG32 empties its 16-byte receive FIFO, about 170 us of line time, in an
interrupt into a buffer of 512 bytes. Without that, a request longer than the FIFO
loses bytes when it arrives while the main loop reads a sensor register (about
720 us), which the drift watchdog does about once a second for each camera.

## Types

| Value | Name | Direction |
| ---: | --- | --- |
| `0x01` | `HELLO` | C5 → AG32 request |
| `0x02` | `STATUS` | C5 → AG32 request |
| `0x03` | `CONFIGURE_CAPTURE` | C5 → AG32 request |
| `0x04` | `START_CAPTURE` | C5 → AG32 request |
| `0x05` | `STOP_CAPTURE` | C5 → AG32 request |
| `0x06` | `RESTART_CAPTURE` | C5 → AG32 request |
| `0x10` | `SET_LOG_LEVEL` | C5 → AG32 request |
| `0x80` | `ACK` | AG32 → C5 reply |
| `0x81` | `NACK` | AG32 → C5 reply |
| `0x82` | `EPOCH_STARTED` | AG32 → C5 reply |
| `0x83` | `LOG` | AG32 → C5, unsolicited |
| `0x84` | `EVENT` | AG32 → C5, unsolicited |

Values `0x02`–`0x06` and `0x80`–`0x84` match the PC control protocol
([`../v2/CONTROL_UDP.md`](../v2/CONTROL_UDP.md)).

## Transactions

- The C5 numbers its requests with nonzero txids and increments the txid for
  every new request, skipping 0 on wrap. A retransmission reuses the txid.
- A reply echoes the request txid. Unsolicited `LOG` and `EVENT` frames use
  txid 0, are never answered, and can arrive between a request and its reply.
- At most one state-changing request (`CONFIGURE_CAPTURE`, `START_CAPTURE`,
  `STOP_CAPTURE`, `RESTART_CAPTURE`) is outstanding. A different
  state-changing request while one is pending gets `NACK` `BUSY`. `HELLO`,
  `STATUS` and `SET_LOG_LEVEL` are answered at any time.
- A retransmission of the pending state-changing request gets its eventual
  reply once; a retransmission of the most recently completed one gets the
  remembered reply without running the command again. Older history is not
  kept.
- The C5 retransmits a request without a reply after the timeout below, at
  most three times, and then treats the AG32 as unresponsive. The four attempts
  of a `CONFIGURE_CAPTURE` last 1 s: longer than its slowest reply, which waits up
  to about 0.6 s for the sensor writes, and shorter than the 3.1 s after which the
  PC gives up.

| Request | C5 reply timeout |
| --- | ---: |
| `HELLO`, `STATUS`, `SET_LOG_LEVEL` | 100 ms |
| `STOP_CAPTURE` | 100 ms |
| `START_CAPTURE`, `RESTART_CAPTURE` | 1,000 ms |
| `CONFIGURE_CAPTURE` | 250 ms |

The AG32 sends one frame at a time and never interleaves two. When several
are ready it sends a pending reply first, then `EVENT`, then `LOG`.

## Replies

Every reply payload starts with the request type:

| Type | Payload |
| --- | --- |
| `ACK` | `request_type` u8, result bytes |
| `EPOCH_STARTED` | `request_type` u8, `capture_epoch` u16 |
| `NACK` | `request_type` u8, `reason` u8, `detail` u8 |

`reason` uses the PC reason codes: 5 `UNSUPPORTED`, 6 `BUSY`, 7 `FAILED`, 9
`INVALID_STATE`, 10 `INVALID_PARAM`. `detail` is the zero-based configure
entry index for `INVALID_PARAM`, `INVALID_STATE` and `FAILED` on
`CONFIGURE_CAPTURE`, the [fault code](#fault-codes) for a capture command
refused or ended by a fault, and `0xFF` otherwise.

## Requests

### `HELLO`

No payload. The C5 sends it after every AG32 reset and whenever it sees a new
`boot_id`. `ACK` result:

| Offset | Bytes | Field |
| ---: | ---: | --- |
| 0 | 1 | UART control version, 2 |
| 1 | 4 | `boot_id`, random per boot, nonzero |
| 5 | 1 | Reset cause: 0 power-on, 1 pin, 2 watchdog, 3 software, 255 other |
| 6 | 1 | `capture_state` |
| 7 | 2 | `capture_epoch` |
| 9 | 4 | Achieved XCLK, Hz |
| 13 | 6 | Per camera 0, 1, 2: status u8, chip ID u8 |
| 19 | 8 | First 8 bytes of the SHA-256 of the running bitstream (`logic/board.bin`) |
| 27 | 1+L | Firmware identity, L ≤ 32: the build version, a dot and the CRC-32 of the flash image, for example `1.2.0+g1a2b3c4.9d7bb1d7` |

Camera status byte:

| Bits | Field |
| ---: | --- |
| 0 | Present: the chip ID read back as expected |
| 1 | Configured: the current parameters were applied and the camera is in use |
| 2 | Fault: the camera could not be brought back, see [Camera reconnection](#camera-reconnection) |
| 3 | Reconnecting: the AG32 is setting the camera up again |
| 4–6 | [Camera fault code](#fault-codes) while bit 2 is set, 0 otherwise |
| 7 | 0 |

A camera takes part in capture only while bit 1 is set and bit 2 is clear. A
missing camera reports chip ID 0.

The bitstream hash is fixed into the firmware at build time from the promoted
bitstream's provenance record, so it names the bitstream that firmware was
built and flashed with.

The firmware identity names the exact binary. The build version is the
release number and `git describe --dirty` (`src/include/app/version.hpp`); the
firmware appends the CRC-32 (IEEE, as `zlib.crc32`) of its own flash image, from
`__boot_addr` to the linker symbol `__flash_image_end`, as 8 lower-case
hexadecimal digits. The image cannot hold its own hash, so the AG32 computes it
at boot (`src/app/build_identity.cpp`). Two builds of one modified tree thus
differ whenever their binaries do.

### `STATUS`

No payload. `ACK` result:

| Offset | Bytes | Field |
| ---: | ---: | --- |
| 0 | 1 | `capture_state` |
| 1 | 2 | `capture_epoch` |
| 3 | 4 | Records sent |
| 7 | 4 | SPI errors |
| 11 | 4 | READY-low polls |
| 15 | 4 | Source overruns |
| 19 | 4 | Queue overruns |
| 23 | 4 | CRC errors |
| 27 | 4 | DMA errors |
| 31 | 4 | Control CRC errors |
| 35 | 4 | Control format errors |
| 39 | 3 | Camera status, one byte per camera, as in `HELLO` |
| 42 | 4 | Log lines dropped since boot |

The counters are those of `TransportStatus` and wrap modulo 2^32.

### `CONFIGURE_CAPTURE`

Payload: `op` u8, `count` u8, then `count` numeric entries of `param` u8,
`target` u8, `value` i32 LE, exactly as in the PC configure body
([`../v2/CONTROL_UDP.md`](../v2/CONTROL_UDP.md#configure-requests)), with the
capture parameters of [`../v2/CONFIG_PARAMS.md`](../v2/CONFIG_PARAMS.md).
At most 39 entries fit in one frame; the C5 splits a longer `SET` (for
example, the profile it sends after boot) into several requests.

| `op` | AG32 behaviour |
| --- | --- |
| 0 `GET` | Reads the listed parameters; `param` `0xFF` reads every parameter of that target. |
| 1 `SET` | Validates every entry first, applies none if one is invalid, then applies them in order. |
| 2 `SAVE` | `NACK` `UNSUPPORTED`: the AG32 has no persistent settings; the C5 saves. |
| 3 `RESET` | Applies the factory defaults of all targets, or of the targets named by `0xFF` entries. |

The `ACK` result is `op`, `count` and the entries with the values in effect.
A wildcard `GET` reply that would exceed 240 bytes is not possible: the
largest target has fewer than 39 parameters. A `SET` or `RESET` that changes
a *stopped* parameter while capture is not `STOPPED` gets `INVALID_STATE`.

Live parameters are applied over SCCB from the AG32 main loop, one SCCB
transaction per loop pass, so the transport worker keeps running during a
change. The reply follows once every entry has been applied, or with `NACK`
`FAILED` at the first SCCB failure.

### `START_CAPTURE`, `STOP_CAPTURE`, `RESTART_CAPTURE`

No payload. Unchanged from version 1 except for the reply payloads:
`START_CAPTURE` and `RESTART_CAPTURE` answer `EPOCH_STARTED` with the new
epoch once the FPGA acknowledges all cameras armed (a camera left out of
capture does not count); `STOP_CAPTURE` answers
`ACK` once the FPGA acknowledges the stop. `START_CAPTURE` in `FAULT` gets
`NACK` `INVALID_STATE` with the latched fault code as `detail`; the C5 sends
`RESTART_CAPTURE` instead. A fault during the transition ends it with `NACK`
`FAILED` and the fault code.

### `SET_LOG_LEVEL`

Payload: `level` u8 (0 error, 1 warning, 2 info, 3 debug) and `uart0_mirror`
u8 (1 = also print log lines on the UART0 console). `ACK` with no result
bytes; a level above 3 gets `INVALID_PARAM`. The AG32 boots at level 2 with
the UART0 mirror on in debug builds and off in release builds.

## Unsolicited frames

### `LOG`

| Offset | Bytes | Field |
| ---: | ---: | --- |
| 0 | 1 | `level` |
| 1 | 2 | Lines dropped before this one, saturating at 65,535 |
| 3 | 4 | AG32 uptime, milliseconds |
| 7 | N−7 | Text, UTF-8, without a terminator or line end, at most 233 bytes |

A line has to fit one frame; the AG32 does not split lines. A longer line is
cut at a UTF-8 character boundary and ends with `...`, so the cut shows in
every log that carries it. AG32 log messages should stay well below the
limit.

The AG32 logger appends lines to a RAM ring of about 2 KB and never blocks:
when the ring is full it drops the oldest line and counts it. The ring drains
over UART1 while no reply is waiting. During the start-up, from UART1 being
up until the cameras are brought up, the main loop does not run yet and the
camera bring-up logs more than the ring holds; then each line is sent as soon
as it is written, and the start-up waits for it to go out. The C5 listens
before it releases the AG32 from reset, so it receives the whole boot log. Logging in the capture path must stay
rare; at 921,600 baud a full 240-byte frame takes about 2.7 ms on the wire.

### `EVENT`

| Offset | Bytes | Field |
| ---: | ---: | --- |
| 0 | 1 | `event` |
| 1 | … | data |

| Value | Event | Data |
| ---: | --- | --- |
| 1 | `BOOTED` | `boot_id` u32, reset cause u8; sent once after start-up |
| 2 | `CAPTURE_STATE` | `capture_state` u8, `capture_epoch` u16; sent when the state changes other than in reply to a request, for example on a fault |
| 3 | `CAPTURE_FAULT` | fault code u8, `capture_epoch` u16 |
| 4 | `CAMERA_FAULT` | camera u8, camera fault code u8 |
| 5 | `CAMERA_TIMING_MARGIN` | camera u8, Hb in effect u16, margin steps u8; the drift watchdog lengthened the camera's row ([`../../docs/CAMERA_TIMING.md`](../../docs/CAMERA_TIMING.md#drift-watchdog)) |
| 6 | `CAMERA_RECONNECT` | camera u8, state u8: 1 the camera left capture and the AG32 is setting it up again, 0 it delivers data again ([Camera reconnection](#camera-reconnection)) |

`BOOTED` is the first frame after start-up other than the start-up's `LOG`
lines, sent once the cameras are brought up and requests are served. It lets the C5 notice an AG32 restart without waiting
for its next `HELLO`; the C5 still sends `HELLO` and the saved profile.

An unacknowledged capture handshake faults the epoch like any other fault:
`START_TIMEOUT` when the FPGA does not report every camera armed although the
silent ones were left out, `STOP_TIMEOUT` when it does not drop that
report within 10 ms of the stop (a camera whose PCLK stopped while armed). The
AG32 lowers `CAPTURE_CTRL`, completes the stop without the acknowledgment and
keeps answering requests.

## Camera reconnection

A camera with a loose cable stops sending data, and after the contact returns
it runs with its power-on registers, which keep its outputs off. The AG32
therefore sets such a camera up again instead of waiting for it. The other
cameras keep capturing meanwhile, in the same epoch.

1. **Detection.** A camera in capture that completes no chunk for 500 ms, after
   a start or later, is left out of capture. For slow frame rates the limit is
   two frame times and 200 ms, if that is longer. A failed SCCB write to a
   camera has the same effect. The camera's status changes to reconnecting and
   the AG32 sends `CAMERA_RECONNECT` with state 1. A start waits for a silent
   camera only until this limit and then completes without it.
2. **Attempt.** The AG32 probes the chip ID, resets the sensor and writes and
   verifies all its registers with the parameters now in effect, at most one
   register operation per 4 ms so that the record sender keeps up. That takes
   about 1.7 s. Then the camera joins the running capture. One completed chunk
   ends the reconnection: `CAMERA_RECONNECT` with state 0. While capture is not
   running, the prepared camera waits for the next start and joins right after
   it.
3. **Failure.** An attempt fails when the sensor does not answer, does not keep
   its registers, or sends no chunk within the limit of step 1. The next one
   follows after 1 s. After the third failure in a row the AG32 sets the fault
   bit and sends `CAMERA_FAULT` with the code of what started the
   reconnection, `NO_FRAMES` for a silent camera.
4. **Later attempts.** The AG32 goes on trying a faulted camera every 10 s,
   without further events, until it delivers data; `CAMERA_RECONNECT` with
   state 0 then clears the fault. This includes a camera that failed its
   bring-up at boot.

Failures count until a camera has delivered data for 5 s, so one with a loose
contact ends up faulted rather than reconnecting for ever. Cameras are set up
one after another. `CONFIGURE_CAPTURE` keeps the new parameters of a camera
that is out of capture and applies them with its next attempt.

`START_CAPTURE` is accepted with every camera left out: the epoch then runs
without records until one is back.

## Fault codes

Capture fault codes, latched with `FAULT` until `RESTART_CAPTURE`:

| Value | Fault |
| ---: | --- |
| 1 | `START_TIMEOUT`: the FPGA did not acknowledge all cameras armed |
| 2 | `STOP_TIMEOUT`: the FPGA did not acknowledge the stop |
| 3 | `AHB_OVERFLOW`: the FPGA FIFO overflowed (`ahb_ovf`) |
| 4 | `QUEUE_OVERRUN`: a stream completed a chunk while its queue was full |
| 5 | `CRC_ERROR`: CRC0 stage error or timeout |
| 6 | `DMA_ERROR`: WRDMA refused, failed or timed out |
| 7 | `SPI_ERROR`: WR_DONE refused, failed or timed out |

Camera fault codes:

| Value | Fault |
| ---: | --- |
| 1 | `NOT_FOUND`: no answer at the sensor address, or a wrong chip ID |
| 2 | `SCCB_TIMEOUT`: the bus did not complete a transaction |
| 3 | `MUX_FAILED`: the TCA9546A did not accept the channel |
| 4 | `VERIFY_FAILED`: a written register did not read back |
| 5 | `NO_FRAMES`: the camera completed no chunk for 500 ms (no VSYNC, PCLK or data) and three attempts to reconnect it failed |

## C5 behaviour

- After releasing the AG32 reset the C5 waits for `EVENT` `BOOTED`, which the
  AG32 sends once its cameras are brought up (about 2 s), and only then sends
  `HELLO`. Bytes the C5 sends earlier are not served; after 5 s without
  `BOOTED` it sends `HELLO` anyway.
- The C5 reader task decodes every frame and routes replies by txid, `LOG`
  lines to the log ring and `EVENT`s to the supervisor. It does not flush the
  UART input before a request.
- After an AG32 reset the C5 sends `HELLO`, `SET_LOG_LEVEL` and the saved
  capture profile as `CONFIGURE_CAPTURE` `SET` requests, and allows
  `START_CAPTURE` only after all of them succeeded.
- AG32 status counters reach the PC through `STATUS`
  ([`../v2/CONTROL_UDP.md`](../v2/CONTROL_UDP.md#status-result)).
