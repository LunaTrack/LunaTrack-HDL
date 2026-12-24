# AG32 ↔ ESP32-C5 Transport Contract

This document describes the current FPGA source contract and the AG32-to-C5
transport. ESP32-C5 firmware belongs in its separate repository.

As of 2026-10-13, the FPGA uses `LIFECYCLE`, `RICE3_PIPELINE`,
`BITPACKER3_PIPELINE`, `PACKER16_32`, and `AHB_PIPELINE`. The production AG32
C++ transport now uses this GPIO handshake and FIFO overflow indication.
The default application in `src/app/application.cpp` runs the transport with
UART control v2 (`protocol/uart/CONTROL_UART.md`) since milestone M2 of
`docs/PRODUCTION_FIRMWARE_PLAN.md`.

Data records use version 2: an 18-byte header and a 1,400-byte payload, with
frame ID and frame flags removed; see the
[v2 data record](../protocol/v2/DATA_RECORD.md). SPI commands, CRC algorithms,
SRAM regions, and chunk sizes retain their contracts.

## Electrical and peripheral contract

- AG32 FlashSPI1 is the master at 26.7 MHz (`SYSCLK / 6`) and uses QIO data
  phases.  SPI0 is not part of this transport. The SDK enum names only
  power-of-two dividers; the backend writes 6 into the 8-bit SCLK_DIV field.
  Bring-up stage 6 measured 43.4 Mbps sustained to the PC at 20 MHz, 48 to 50 at
  26.7 MHz and 56 to 57 at 40 MHz, where Wi-Fi is the limit; all three were
  free of loss and corruption (`docs/HW_TEST_BRINGUP.md`).
- ESP32-C5 SPI2 is an ESP-IDF SPI Slave Half Duplex QIO slave.
- The data transfer is unidirectional, AG32 to C5.  C5 must post a DMA receive
  descriptor before asserting its active-high `READY` output to AG32.
- UART1 is bidirectional, 921600 baud, 8-N-1, no hardware flow control.
- The current board map keeps the complete SPI1 bus together on package pins
  51..56: IO0..IO3 on 51..54, SCK on 55, and CSN on 56. UART1 TX/RX remain
  on pins 40/42, and active-high READY remains on GPIO3.0/package pin 44.
  Keeping the six SPI signals contiguous gives the PCB a short, uniform
  controlled-impedance escape; CSN is low-rate but benefits from staying with
  the bus and does not need a separate long route to pin 38.
- PCB routing recommendation: route PIN_51..PIN_56 as one short, solid-ground-
  referenced single-ended bus, with SCK and IO0..IO3 length-matched closely
  enough for the 26.7 MHz edge rate (40 MHz was clean on the bring-up board). Place optional 22--33 ohm source-series
  damping footprints at the AG32 end of SCK and the four QIO outputs, and a
  22--47 ohm option on CSN. Keep the bus away from camera PCLK and the XCLK
  buffer outputs; do not route it across a split reference plane. UART1 and
  READY are low-speed control signals and can use ordinary GPIO routing.
- The internal MCU/FPGA GPIO mapping is defined by `board.ve`:

  | MCU GPIO | Signal | Direction | Meaning |
  | --- | --- | --- | --- |
  | GPIO4.1–3 | `cambuf_int0..2` | FPGA to MCU | Per-stream completed-chunk toggles |
  | GPIO4.4 | `capture_status` | FPGA to MCU | Capture lifecycle acknowledgment |
  | GPIO9.1 | `capture_ctrl` | MCU to FPGA | HIGH requests capture; LOW requests stop |
  | GPIO9.2 | `ahb_ovf` | FPGA to MCU | Sticky AHB FIFO overflow indication |
  | GPIO9.3–5 | `camera_mask0..2` | MCU to FPGA | HIGH leaves camera 0..2 out of capture |

  These internal signals require no additional package pins. GPIO4.7 remains
  reserved for FlashSPI1 SCK. There are no GPIO frame-end snapshots, and
  GPIO9.3 is no longer the capture request but the mask of camera 0. An
  undriven mask pin reads LOW, so firmware that does not drive the mask runs
  every camera.
- `PLL_CLKOUT4` is bonded to the single `dvp0_xclk` output (package pin 88)
  as the input to a PCB clock buffer.  `dvp1_xclk` and `dvp2_xclk` are left
  unassigned in the FPGA package map; the external buffer fans the clock out
  to all three cameras.  There is no RTL XCLK fanout, and the runtime divider
  control remains in `src/clock/xclk_controller.cpp`.
- Place the XCLK buffer close to PIN_88, use a short source trace into the
  buffer, and fan out its three outputs with a continuous ground reference and
  approximately matched lengths. Add footprints for output damping if the
  selected buffer or camera-module interconnect requires it.

## SPI record transaction

The 1,400-byte chunk size is chosen so that the C5 can forward each record
(18-byte header plus payload) in one Wi-Fi UDP datagram below the 1,500-byte
MTU with IP and protocol headers. The MCU transfers chunks continuously and does
not align them to frame boundaries; frame boundaries are recovered by the decoder
from the in-band delimiter.

For each completed 1,400-byte FPGA ring chunk, AG32 executes:

1. single-line command phase: `0xA3` (`Wrdma` QIO write command);
2. one-byte QIO address `0x00`, then 8 dummy clocks (4 QIO bytes), both
   required by the C5 slave protocol;
3. the address, dummy bytes and 18-byte transport header go out in six QIO
   register-TX phases (five 4-byte phases and a final 3-byte phase);
4. one QIO DMA-TX phase containing the original 1,400-byte SRAM chunk;
5. a separate single-line `0x07` (`WR_DONE`) transaction, also followed by the
   address byte and 8 dummy clocks (two single-line zero bytes).

Both were found in stage 5 of the board bring-up (`docs/HW_TEST_BRINGUP.md`).
Without the WRDMA dummy clocks the C5 counted 1,414 data bytes, having taken the
first 4 header bytes as its dummy cycles. A bare `0x07` raised the slave's
command error, so no receive buffer was ever closed.

The payload is read directly from these existing FPGA-written SRAM regions:

| Stream | Base | Region bytes | Ring chunks |
| --- | ---: | ---: | ---: |
| 0 | `0x20010000` | 21,000 | 15 |
| 1 | `0x20015208` | 21,000 | 15 |
| 2 | `0x2001A410` | 21,000 | 15 |

`AHB_PIPELINE` writes aligned 32-bit words. A chunk contains 350 writes and
each stream wraps after 5,250 words. Its chunk toggle is published after the
final write completes. Capture reset returns write offsets to the stream bases,
resets chunk counters, and clears the chunk-toggle levels. A toggle returning
to zero during reset is not a completed chunk.

The AG32 worker observes these toggles, queues completed chunks, and selects
pending streams round-robin. Each immutable descriptor owns its ring slot
through CRC and SPI completion. A stream may have at most 14 outstanding
descriptors, including the in-flight descriptor; the fifteenth slot is reserved
as an overwrite guard. This is MCU bookkeeping, not FPGA backpressure: the
writer continues wrapping unless capture is stopped. Queue overflow stops new
transmission and aborts the current epoch rather than continuing it. The MCU
must service chunk events before repeated toggles can be lost.

`ahb_ovf` reports overflow of the FPGA's shared 256-entry FIFO, not overwrite
of an SRAM ring slot. It remains asserted until pipeline reset; data from an
overflowed epoch must be discarded. The FIFO is an explicit 256 x 36 M9K with
both physical output registers enabled and aligned read-valid bookkeeping.

## Compressed payload and frame boundaries

The source path is DVP -> shared DPCM/MED/NEAR -> Rice -> bitpacker ->
`PACKER16_32` -> AHB SRAM. Only DVP runs on camera PCLK; the shared pipeline
runs on SYSCLK. DPCM is unchanged by the downstream redesign.

`logic/rtl/common.sv` defines the codec configuration. The current values are
`FRAME_SIZE=224`, the non-uniform quantizer with maximum error `NEAR=3`, and
`K=0`; readers must use the configuration of the selected image rather than
assume these values are permanent. `SQ_SIZE` is derived from the largest
quantized residual. Cameras must provide `FRAME_SIZE` x `FRAME_SIZE` pixels.

Rice emits the last residual followed by an in-band delimiter consisting of
two 16-bit codewords, `16'h0000` and `16'h0001`, in that order. The bitpacker
appends their bits to the existing MSB-first stream. There is no frame padding
or forced word alignment: the delimiter can cross halfword, word, and chunk
boundaries, and partial bits continue into the next frame.

`PACKER16_32` pairs halfwords independently for each camera as
`{second_halfword, first_halfword}`. In little-endian SRAM, the first halfword
occupies the lower-addressed two bytes. A decoder reconstructs each little-endian
halfword and consumes its bits from bit 15 down to bit 0; it must not treat the
raw byte sequence as an ordinary byte-MSB-first bitstream.

The receiver keeps decoder state across chunks, decodes the configured number
of residuals, consumes the in-band delimiter, and then begins the next frame.
It must not search for aligned `0x0000`/`0x0001` SRAM words or infer a frame
boundary from a chunk toggle. Transport record validation alone does not
implement image decoding. Capture reset discards incomplete bits and any
unpaired halfword, so a new epoch starts a fresh stream for each camera.

## Capture lifecycle and execution

`capture_ctrl` and `capture_status` form a level request/acknowledgment pair.
The MCU holds one request at a time until acknowledged: HIGH requests start
and is acknowledged by status HIGH; LOW requests stop and is acknowledged by
status LOW. It must finish the stop handshake before requesting another start.
Status LOW while STARTING is not a stop acknowledgment for a new stop request.

The camera mask leaves cameras out of capture: a masked camera gets no capture
gate, the start acknowledgment does not wait for it and the stop does not wait
for it to go idle. The lifecycle controller registers the mask once on SYSCLK
and takes changes at any time, also while STARTING or running. The MCU masks a
camera that failed its bring-up, and one that completed no chunk for 500 ms
during a start or while running. It sets a masked camera up again and unmasks
it in the running epoch, where the DVP arms on the next VSYNC
(CONTROL_UART.md, "Camera reconnection"). A camera can arm on a VSYNC and still
deliver no data, so the check watches the chunks and not the acknowledgment.
A STOP or fault during arming is queued until the HIGH request is acknowledged;
the MCU then issues LOW. It never overlaps capture requests.
The production FPGA exposes no capture AHB slave registers.

The lifecycle controller and DVP modules use system reset. Each DVP module
synchronizes system-reset release to its own PCLK with two flip-flops, while
reset assertion remains asynchronous. The MCU GPIO request is in the shared
SYSCLK domain; camera capture gates and active acknowledgments cross domains
through synchronizers. All downstream pipeline modules use
`pipeline_nrst = system_nrst & pipeline_en`.

### START

1. Keep `capture_ctrl` LOW and wait for `capture_status` LOW.
2. Initialize the new epoch, stream sequences, queues, slot indices, and
   chunk-toggle baseline; clear pending chunk IRQs and enable reception before
   raising `capture_ctrl`.
3. Hold `capture_ctrl` HIGH. The lifecycle controller releases pipeline reset
   and raises the DVP capture gate.
4. Each camera synchronizes the gate to PCLK and arms when VSYNC is HIGH.
   Each can start producing independently, before the other cameras arm.
5. Wait for `capture_status` HIGH, which acknowledges that the active
   signals of all unmasked cameras have reached the lifecycle controller. The
   transport sends `EPOCH_STARTED` at this point. After 500 ms without it the
   MCU masks the cameras with no chunk and waits another 500 ms; if every
   camera has delivered one, or the masking does not help, the epoch faults
   with `START_TIMEOUT`.

Status HIGH means all unmasked cameras are armed. It does not mean a full frame or a
completed SRAM chunk is available. The MCU must retain valid early-camera
chunks while STARTING, even before the all-camera acknowledgment.

### STOP and RESTART

1. Stop accepting old-epoch chunk events and mark that epoch discarded before
   lowering `capture_ctrl`. Discard unsent descriptors and partial decoder state.
2. Hold `capture_ctrl` LOW. On detecting the falling request, the lifecycle
   controller asserts downstream pipeline reset and lowers the DVP gate.
3. Each running PCLK propagates the disabled gate, clears its active indication,
   and returns the pixel request toggle to zero. This does not wait for VSYNC.
4. After the inactive acknowledgments of all unmasked cameras return to
   SYSCLK, the controller releases pipeline reset and acknowledges with
   `capture_status` LOW. Without it within 10 ms the MCU completes the stop
   anyway and faults the epoch with `STOP_TIMEOUT`.
5. Clear pending reset-induced chunk events and reestablish the GPIO baseline.
   RESTART then performs the complete START sequence for a new epoch.

This is an abort, with no AHB drain handshake. Pending FIFO words, a stalled
AHB address/data transaction, partial packed bits, and an orphan halfword may
be discarded. A dummy or stale SRAM write during abort is accepted; the MCU
must ignore data from the discarded epoch. Status LOW does not certify that
every old AHB transaction completed. Row-buffer and FIFO RAM contents are not
scrubbed. Camera PCLKs and VSYNCs are assumed to keep running while capture is
disabled; a stopped PCLK can prevent the camera stop acknowledgment.

Only GPIO4 chunk bits generate chunk transport interrupts. The ISR stores
stream, slot, epoch, and sequence in per-stream SPSC queues; GPIO9 is no longer
a frame-snapshot source. The main loop owns the nonblocking CRC -> WRDMA ->
WR_DONE worker and checks `ahb_ovf`. Neither the ISR nor overflow handling can
derive frame metadata from the removed GPIO signals.

The existing worker uses SPI DMA channel 0 and CRC0 DMA channel 1. CRC0 takes
the 14 metadata bytes as byte DMA and a word-aligned payload as 32-bit DMA.
Software CRC remains the independent reference; control CRC-16 uses software. Its
CRC/DMA and SPI phase deadlines are 1 ms, and its STOP deadline is 10 ms.
These are firmware limits, not FPGA timing guarantees; START includes camera
VSYNC waiting. Timeout or peripheral error enters FAULT without unbounded
retry. The existing SPI policy completes an already-started record and WR_DONE
on STOP, discards CRC-only and queued jobs, and finishes old worker ownership
before SRAM slots are reused for the next epoch. This SPI policy does not
imply that FPGA AHB writes are drained. Old-epoch records remain discardable.

CRC-32 hardware settings and DMA byte order were qualified on the board in
bring-up stage 5: CRC0 matched the software CRC-32 on every record, and the C5
and the PC found no CRC error over millions of records in stages 5 and 6.
No fallback result counts as hardware CRC or throughput qualification.

## UDP record format

Each v2 C5 UDP payload is exactly 1,418 bytes, passed through without altering
the AG32 bytes:

| Offset | Size | Field |
| ---: | ---: | --- |
| 0 | 2 | magic, `0xC532`, little-endian |
| 2 | 1 | data protocol version, `2` |
| 3 | 1 | stream ID, 0–2 |
| 4 | 2 | capture epoch, little-endian |
| 6 | 2 | reserved flags, zero |
| 8 | 4 | per-stream sequence, little-endian |
| 12 | 2 | payload bytes, always 1,400 |
| 14 | 4 | CRC-32/ISO-HDLC of offsets 0–13 and payload |
| 18 | 1,400 | raw FPGA-produced payload |

CRC-32 parameters are reflected polynomial `0xEDB88320`, initial value
`0xffffffff`, and final xor `0xffffffff`.  The test vector for ASCII
`123456789` is `0xCBF43926`.

The FPGA supplies no frame ID, frame-end toggle, or chunk-level frame snapshot.
Version 2 removes the former fields at offsets 14–15 and places CRC there.
Receivers derive frame boundaries from the compressed payload. A new epoch
resets decoder state; sequence wrap within an epoch does not. There is no
capture-start chunk flag. Version 1 receivers must reject version 2 rather
than interpret the shifted fields as old metadata.

The C5 buffer policy is eight buffers with word-aligned storage, at least
four posted to SPI, and READY asserted only with at least two posted receive
descriptors. READY follows the SPI driver's receive callback in the SPI
interrupt, so a blocked task can never leave it high without buffers. The
received and forwarded record length is 1,418 bytes, even if its storage
allocation is rounded for alignment (1,440 bytes in the hw-test firmware).

Forward records without a copy: each receive buffer is the payload of a lwIP
`netbuf_alloc()` buffer, which reserves room in front for the UDP, IP and link
headers, and is sent with `netconn_sendto()` after trimming it to the received
length. lwIP writes the headers in place and the Wi-Fi netif hands the single
pbuf to the driver by reference (`esp_wifi_internal_tx_by_ref`). A `PBUF_REF`
pbuf or `netbuf_ref()` would make lwIP chain a separate header pbuf, which the
Wi-Fi netif copies. The sent netbuf is deleted at once and a fresh one posted;
the driver's reference frees the record after transmission.

When the driver has no free TX buffer the send waits and retries every
millisecond, so the receive buffers run out and READY back-pressures the AG32.
The AG32 queues cover only a short stall: 14 chunks per stream are 20 ms at
93 fps (about 700 records/s per stream). The C5 therefore waits 10 ms at most,
over all records together, and gets one millisecond of waiting back every 8 ms.
Beyond that it drops records and keeps READY high. A dropped record costs the
frames it belongs to; a queue overrun would end the epoch for every camera. The
same holds when the heap has no room for a new receive buffer: the record is
dropped and its buffer posted again. Until 2026-12-25 the C5 waited up to
100 ms per record instead, and a Wi-Fi stall of about 50 ms at 93 fps ended the
epoch.

LP RAM must stay out of the heap
(`CONFIG_ESP_SYSTEM_ALLOW_RTC_FAST_MEM_AS_HEAP=n`): lwIP allocates with plain
`malloc`, and the SPI DMA cannot reach LP RAM. The C5
hw-test firmware (the C5 repo, `feature/hw-test`) implements this path.

## COBS UART control messages

This section describes UART control version 1, for its history. The production
AG32 and C5 firmware implement version 2, specified in
[`../protocol/uart/CONTROL_UART.md`](../protocol/uart/CONTROL_UART.md), which
wins where the two differ: same framing, larger payloads, a richer `HELLO`, `CONFIGURE_CAPTURE`, and
unsolicited `LOG` and `EVENT` frames.

Each message is COBS-encoded and terminated with a `0x00` byte.  The decoded
message is:

| Offset | Size | Field |
| ---: | ---: | --- |
| 0 | 1 | version, `1` |
| 1 | 1 | type |
| 2 | 2 | transaction ID, little-endian |
| 4 | 2 | payload length, little-endian |
| 6 | N | payload |
| 6+N | 2 | CRC-16/CCITT-FALSE over offsets 0 through 5+N |

CRC-16/CCITT-FALSE uses polynomial `0x1021`, initial value `0xffff`, and no
final xor.  Its `123456789` vector is `0x29B1`.

Supported request types are `HELLO`, `STATUS`, `CONFIGURE_CAPTURE`,
`START_CAPTURE`, `STOP_CAPTURE`, and `RESTART_CAPTURE`.  State-changing
messages use a stop-and-wait contract with one outstanding state-changing
transaction. Duplicates of a pending or most recently completed command
return the same eventual/remembered response instead of starting another
epoch. Historical replay after a later state-changing command is not
supported. In version 1, `CONFIGURE_CAPTURE` returned NACK; version 2
implements it.
`START_CAPTURE`
and `RESTART_CAPTURE` reset all stream sequences and return `EPOCH_STARTED`
with the new epoch. The MCU implements the START/STOP handshake above and waits
for the appropriate FPGA acknowledgment.

The PC requests `RESTART_CAPTURE` via reliable UDP control on sustained loss; a
single missing, duplicate, or reordered record costs at most the affected frame.
C5 forwards the command
to UART1 and keeps forwarding meanwhile; READY stays under normal flow
control. The PC drops records of the old epoch and discards all old-epoch
decoder state. Firmware update is specified in
[`FIRMWARE_UPDATE.md`](FIRMWARE_UPDATE.md): the C5 updates itself and then
programs the AG32 over SWD; it needs no UART message.

## Firmware migration and verification status

The production MCU backend uses GPIO9.1 `capture_ctrl`, GPIO4.4
`capture_status`, GPIO9.2 `ahb_ovf` and GPIO9.3–5 `camera_mask0..2`. The service accepts early-camera chunks,
ignores reset-induced events during stop, waits for all-camera acknowledgment,
and prevents a restart until both the FPGA stop handshake and old SPI worker
ownership finish. FIFO overflow faults the epoch and is counted separately from
MCU queue overflow. Frame-snapshot sampling and frame descriptor fields are
removed; the protocol codec builds and validates v2 data records.

The MCU host tests cover lifecycle acknowledgment delays, reset baselines,
overflow/recovery, worker faults and ownership, v2 framing/CRC, and exact SPI
header phase lengths through fake SDK peripherals. Production debug/release
builds do not execute the peripherals.

Board bring-up (`docs/HW_TEST_BRINGUP.md`) has qualified the physical transport
with the hw-test firmware: CRC0 and its DMA, the WRDMA and WR_DONE framing,
READY flow control and the UART1 control link (stage 5), and the C5 forwarding
v2 records over 5 GHz Wi-Fi to a PC checker without loss (stage 6). The
production C5 firmware (PC control v2 handshake and session control, AG32
control forwarding) and the PC application's v2 data receiver have since been
implemented (`docs/PRODUCTION_FIRMWARE_PLAN.md`, M3 to M6).

The current FPGA functional verification covers the real lifecycle/DVP path,
continuous entropy streams, halfword pairing, AHB stalls/reset, and the SDK
SRAM model; see [pipeline functional verification](verification/pipeline_redesign_functional_20261012.md)
and [registered FIFO verification](verification/registered_fifo_20261013.md).
Neither FPGA simulation nor a passing fit proves
AG32 CRC0/DMA execution, C5 reception, or sustained physical transport; those
come from the bring-up stages above.
