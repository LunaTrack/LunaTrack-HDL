# AG32 ↔ ESP32-C5 Transport Contract

This repository implements the AG32 master side.  ESP32-C5 firmware belongs
in its separate repository and must implement this contract before the two
boards are connected.

## Electrical and peripheral contract

- AG32 FlashSPI1 is the master at 20 MHz (`SYSCLK / 8`) and uses QIO data
  phases.  SPI0 is not part of this transport.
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
  enough for the 20 MHz edge rate. Place optional 22--33 ohm source-series
  damping footprints at the AG32 end of SCK and the four QIO outputs, and a
  22--47 ohm option on CSN. Keep the bus away from camera PCLK and the XCLK
  buffer outputs; do not route it across a split reference plane. UART1 and
  READY are low-speed control signals and can use ordinary GPIO routing.
- GPIO4 carries only `cambuf_int0..2` on bits 1..3.  GPIO9 carries
  `cam_frame_end0..2` on bits 0..2 and drives `cam_stabilized` on bit 3.
  GPIO4.7 remains reserved for FlashSPI1 SCK.
- `PLL_CLKOUT4` is bonded to the single `dvp0_xclk` output (package pin 88)
  as the input to a PCB clock buffer.  `dvp1_xclk` and `dvp2_xclk` are left
  unassigned in the FPGA package map; the external buffer fans the clock out
  to all three cameras.  There is no RTL XCLK fanout, and the runtime divider
  control remains in `src/example.c`.
- Place the XCLK buffer close to PIN_88, use a short source trace into the
  buffer, and fan out its three outputs with a continuous ground reference and
  approximately matched lengths. Add footprints for output damping if the
  selected buffer or camera-module interconnect requires it.

## SPI record transaction

For each completed 1,400-byte FPGA ring chunk, AG32 executes:

1. single-line command phase: `0xA3` (`Wrdma` QIO write command);
2. one-byte QIO address phase: `0x00` (required by the C5 slave protocol);
3. five QIO register-TX phases containing the 20-byte transport header;
4. one QIO DMA-TX phase containing the original 1,400-byte SRAM chunk;
5. a separate single-line `0x07` (`WR_DONE`) transaction.

The payload is read directly from these existing FPGA-written SRAM regions:

| Stream | Base | Region bytes | Ring chunks |
| --- | ---: | ---: | ---: |
| 0 | `0x20010000` | 21,000 | 15 |
| 1 | `0x20015208` | 21,000 | 15 |
| 2 | `0x2001A410` | 21,000 | 15 |

The AG32 worker observes `cambuf_int0..2` toggles on GPIO4 bits 1–3, queues
completed chunks, and selects pending streams round-robin.  A queue reaching
15 chunks is a source overrun and stops the logical capture state rather than
transmitting overwritten data.

## UDP record format

Each C5 UDP payload is exactly 1,420 bytes, passed through without altering
the AG32 bytes:

| Offset | Size | Field |
| ---: | ---: | --- |
| 0 | 2 | magic, `0xC532`, little-endian |
| 2 | 1 | protocol version, `1` |
| 3 | 1 | stream ID, 0–2 |
| 4 | 2 | capture epoch, little-endian |
| 6 | 2 | flags, currently zero |
| 8 | 4 | per-stream sequence, little-endian |
| 12 | 2 | payload bytes, always 1,400 |
| 14 | 1 | frame ID of the frame occupying the start of this chunk |
| 15 | 1 | chunk flags: bit 0 = frame end occurred in this chunk; bit 1 = first chunk after capture epoch start |
| 16 | 4 | CRC-32/ISO-HDLC of offsets 0–15 and payload |
| 20 | 1,400 | raw FPGA-produced payload |

CRC-32 parameters are reflected polynomial `0xEDB88320`, initial value
`0xffffffff`, and final xor `0xffffffff`.  The test vector for ASCII
`123456789` is `0xCBF43926`.

The frame ID is incremented after a chunk whose sampled `frame_end` toggle
changed has been transmitted.  It therefore identifies the frame occupying
the beginning of the chunk.  A chunk may contain the end of one frame and the
beginning of the next frame; the MCU cannot know that byte offset from the
GPIO level alone.  The C5/PC decoder must parse the Rice stream, consume the
known frame's fixed symbol count, and assign any remaining bits in that chunk
to the next frame.  The decoder can then derive the frame-relative chunk
ordinal exactly.  Do not interpret the end flag as proof that the next frame
starts at byte zero or that it starts somewhere in the same chunk.

The C5 starts with eight word-aligned 1,420-byte internal DMA buffers.  Keep
at least four posted to SPI and keep READY asserted only with at least two
usable receive descriptors.  Forward records through custom LwIP pbufs that
reference the DMA buffer; the Wi-Fi driver's one internal TX copy is accepted.
Return a buffer to the SPI pool only from the custom pbuf free callback.

## COBS UART control messages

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
messages are transaction-ID idempotent: the AG32 returns the remembered
response to a duplicate instead of starting another epoch.  `START_CAPTURE`
and `RESTART_CAPTURE` reset all stream sequences and return `EPOCH_STARTED`
with the new epoch.

The PC must request `RESTART_CAPTURE` via reliable UDP control when it detects
a missing, duplicate, or reordered data sequence.  C5 forwards the command
to UART1, deasserts READY while recovering, and does not resume forwarding
until it receives `EPOCH_STARTED`.  The PC discards all old-epoch decoder
state.  OTA control IDs are reserved but intentionally unimplemented.
