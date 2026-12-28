# Board Bring-up with the hw-test Firmware

This is the staged bring-up of the assembled main PCB with every chip connected:
AG32 to C5 (QIO, UART1, READY, SWD, AG32 reset) and AG32 to the three GC0308
cameras (DVP, SCCB through the TCA9546A, buffered XCLK). Each stage adds one new
link and must pass before the next one starts. Record the results in the table at
the end of each stage.

The test firmware is built by `[env:hw-test]` from `src/hw_test/`. It links only
the services it exercises; `src/main.cpp` stays the production entry point.

Available instruments: a multimeter (V, Ω, A, continuity) and a spare ESP32-S3
used as a frequency counter (`tools/s3-dbg-tool/`). There is no oscilloscope, so frequencies come
from the S3 counter and from register read-back, and a clock that toggles at
50 % duty reads about half its supply on the DC voltage range.

## Board facts used by the tests

Taken from the KiCad netlist exported from `eda/main_pcb.kicad_sch`.

| Net | AG32 package pin | Other end | Rule during bring-up |
|---|---|---|---|
| SWDIO / SWCLK | 72 / 76 | C5 GPIO0 / GPIO1, J1 | C5 keeps both high-impedance |
| `AG32_nRST` | 14 | C5 GPIO9, SW4, J1 pin 9 | C5 keeps GPIO9 high-impedance |
| QIO IO0..IO3, SCK, CSN | 51..54, 55, 56 (AG32 outputs) | C5 GPIO7, 2, 5, 4, 6, 10 through 33 Ω / 22 Ω | C5 pins stay inputs |
| UART1 TX / RX | 40 / 42 | C5 GPIO23 / GPIO24 | |
| READY | 44 (input) | C5 GPIO8 | |
| UART0 TX / RX (console) | 68 / 69 | J1 pin 4 / pin 6 | 115200 8-N-1 |
| `PWM_F` / `PWM_E0` / `PWM_E1` | 16 / 17 / 18 | MT9284 EN and BSS138 gate, 47 kΩ to GND | Must stay below 0.3 V |
| I2C0 SCL / SDA | 30 / 34 | TCA9546A, 4.7 kΩ to +3V3 | Mux address 0x70 with JP4..JP6 open |
| XCLK | 88 | U15 buffer, TP13, then R35 / R33 / R32 (22 Ω) to DVP0 / DVP1 / DVP2 | |
| PCLK0 / PCLK1 / PCLK2 | 77 / 66 / 1 | TP21 / TP22 / TP24 | |

Mux channels 0, 1 and 2 serve DVP0, DVP1 and DVP2 (FPC1). Downstream SCCB pull-ups
are 4.7 kΩ to +2V8. The +2V8 regulator is U20 (ME6206A28); U19 is the TCA9546A.
`hardware/FIRST_POWER_UP.md` still calls the regulator U19.

The face IR string (six XL-3216HIRC-850 LEDs, U7..U13, driven by U23) is soldered
on the main PCB, so it is connected whenever the board is powered. The eye IR LED
supplies run through the camera connectors `DVP0_CONN1` and `DVP1_CONN1`, so
plugging an eye camera also connects its IR LED. Do not plug in any camera until
stage 1 step 4 has passed, and check the face string with a phone camera (see
step 4) every time a new bitstream is flashed. Never look directly at the LEDs.

## Findings during bring-up

- The AG32 on this PCB was moved from the earlier breakout board. SWD worked on the
  breakout (probe 3V3 powering it, probe RST probably unwired). On this PCB the probe
  fails with `Error connecting DP: cannot read IDR` at 10 to 10000 kHz, with
  connect-under-reset on or off, with J1 pin 9 (RST) disconnected, with the C5 held
  in reset and with BOOT0 high. The probe's own SWCLK idles at about 0.6 V on a DC
  meter, so that reading is not a board fault.
- Root cause of the SWD failure: the AG32 pin 76 (SWCLK) lead was not soldered to
  its pad after the chip was moved. A trace-to-pin continuity check passed because
  the meter probe pressed the lead onto the pad. Reflowing pin 76 fixed SWD on
  2026-10-23. To check a joint without that trap, use the internal pulls: with the
  probe unplugged and the C5 in reset, 100 kΩ from TP14 to 3.3 V reads about 1 V
  when the AG32 pull-down is connected and 3.3 V when the lead is open (likewise
  100 kΩ from TP15 to GND reads about 2.3 V on a good SWDIO joint).
- With JP1 (BOOT0) closed and JP2 (BOOT1) open the old program stops printing, so
  the ROM boot path is active, but the ROM UART bootloader does not answer the
  serial loader (`I......` then "Failed to init device"). The probe's UART passes a
  TXD-RXD loopback and J1 pin 6 idles at 3.3 V. The ROM uses 8E1; whether the
  probe's CDC port honours even parity is unverified, so `tools/s3-dbg-tool` provides
  a parity-correct USB-UART bridge.
- Root cause of the silent bootloader: BOOT1 (package pin 37, JP2) read HIGH with
  JP2 open. Pin 37 is also a user IO with an internal pull-up (30 to 50 kΩ), which
  overrides the 47 kΩ pull-down R16, so BOOT0 = 1 selected a non-UART boot mode.
  Holding JP2 pin 1 to GND through 1 kΩ made the ROM answer at 460800 8E1 through
  the S3 bridge (device 0x40200001, booter version 0x20). Fix: replace R16 with
  4.7 kΩ (worst case 0.45 V against a 30 kΩ pull-up; 10 kΩ gives 0.83 V, too close
  to the logic-low limit).
- `upload_speed` is SWD kHz for `cmsis-dap-openocd` but the baud rate for `serial`.
  An env-level value overrides the shared one, so a SWD speed left in `[env:hw-test]`
  breaks serial upload with "Invalid baud rate".
- Pins 77 (JTDI, DVP0 PCLK), 89 (JTDO) and 90 (NJTRST) are dedicated JTAG pins
  until `SYS->SWJ_CNTL` releases them (reference manual §1.5). DVP0 PCLK is on JTDI,
  so the firmware must set the JTDI bit before capture, or the FPGA may never see
  PCLK0. SWD itself uses only pins 72 (JTMS/SWDIO) and 76 (JTCK/SWCLK).

Found during the production firmware bench test (2026-10-25, see the last
section):

- DVP0 camera never configured: a solder ball shorted RST and VSYNC on the DVP0
  FPC connector. Removing it fixed the camera. The firmware also had a mux
  bookkeeping bug that hid channel 0, and it now waits 200 ms after XCLK starts
  and retries each camera up to three times.
- Any face IR duty above 10 ‰ reset both chips and dropped the C5 USB link,
  and the face string voltage read negative: the diode on the face LED supply
  was soldered in reverse. Reversed, it now works.
- IR dimming cut out below about 300 ‰ and stayed off until the duty went to
  0. Cause: `PWM_F`/`PWM_E*` drives both the MT9284 EN and the BSS138 in the LED
  return, whose source is the FB node. At 20 kHz to 1 MHz the MT9284 treats EN
  as a dimming signal and keeps running (datasheet, EN pin), so every PWM-low
  phase disconnects the string while the boost converter raises its output
  until the 28 V over-voltage protection latches. Each reconnection also dumps
  the over-charged output capacitor into the LEDs. Rework on this board: Q2
  (face) removed and drain bridged to source; Q3 and Q4 (eyes) replaced by a
  510 Ω 1206 resistor from drain pad to source pad. The resistor keeps the
  passive VBUS path through four eye LEDs at about 1 mA even at 5.5 V, adds
  about 5 V at 10 mA (well below the over-voltage limit) and dissipates about
  55 mW. The six-LED face string cannot conduct from VBUS, so it needs no
  resistor.
- Second rework, 2026-12-29: the eye channels get 1.24 kΩ (two 620 Ω in series)
  in front of the LEDs instead of 510 Ω behind them. Behind the LEDs, a short
  from the LED wiring to GND bypasses the resistor and nothing limits the
  current. If the output goes to 28 V because FB or the MT9284 fails, 510 Ω lets
  about 45 mA through (the LEDs are rated for 30 mA) and dissipates about 1.1 W;
  1.24 kΩ limits it to about 19 mA at 0.43 W, or 0.22 W for each resistor. The
  regulated current stays at 10 mA, because R28 and R40 alone set it.
  - Main PCB: Q3 and Q4 become 0 Ω like Q2. Do not keep the 510 Ω as well: both
    together need up to about 26 V, too close to the 28 V limit.
  - Receiver board: two 620 Ω, 1206, 0.25 W, in series from `TP1` (`LED_VDD`)
    to the anode of the first LED. In series, a short of one still leaves
    620 Ω (about 37 mA); in parallel it would leave nothing. One larger chip
    resistor is no substitute in a wire: its rating counts on the heat going
    into a board. For the same reason, do not wrap them in several layers.
  - Then measure: about 6 V on average across both at `LED_DUTY` 500 ‰
    (5 mA), and about 12 V at `TP1`, never above 20 V.
  - Measured on the prototype on 2026-12-29 at 500 ‰, with a low-cost
    multimeter: 6.1 V across both (4.9 mA) and 12.3 V at `TP1`, the same for
    both eyes and as calculated. The fault cases above are calculated only.
  - Next revision: a direct connection in place of all three BSS138s, and the
    two 620 Ω on the main PCB between the output capacitor (C39, C44) and the
    camera connector. The OV pin of the MT9284 stays on the capacitor side.
- The camera module on DVP1 answers SCCB but produces no frame data; it is the
  module that failed stage 7 and needs replacing.

## Stage 0 — Electrical check, nothing plugged in

1. With power off, measure resistance to GND on VBUS_RAW, +3V3, VDD_AG32 and +2V8.
   None may read as a short.
2. Power through a current-limited supply. Record the input current with the C5
   running its hello world and the AG32 idle.
3. Confirm the C5 hello world does not configure any pin from the table above as an
   output. Check the ESP32-C5 datasheet for which of GPIO2, GPIO7, GPIO8, GPIO9 and
   GPIO23..GPIO25 are boot strapping pins; stage 1 step 5 tests them under load.

## Stage 1 — AG32 alone with the production bitstream

Cameras and LED connectors stay unplugged.

### Flash

The production bitstream is `logic/board.bin` (SHA-256
`ee49ede8…c136f1e0`, provenance in `logic/board.bin.source.json`). Flash the logic
first, then the MCU program. Do not use `batch_upload`: the batch image includes
option bytes and erases the whole flash.

```bash
pio run -e hw-test -t logic
```

```bash
pio run -e hw-test -t upload
```

SWD works since the pin 76 reflow. The fallback is the ROM UART bootloader through
the S3 bridge (`tools/s3-dbg-tool`): set `upload_protocol = serial`, close JP1 (BOOT0 high), hold BOOT1 low (JP2 pin 1 to GND through 1 kΩ
until R16 is replaced), press SW4, and pass the bridge's COM port with
`--upload-port`. Both targets verified at 460800 8E1 on 2026-10-23. Open JP1 and
press SW4 afterwards to run the program.

If the `logic` step prints "Generating LOGIC netlist" or "Compiling LOGIC netlist",
stop it: it is regenerating the bitstream instead of flashing the promoted one.

### Expected console output (UART0, 115200)

```
===== facial_v2 hw-test: stage 1 (AG32 + production bitstream) =====
Reset cause (RST_CNTL 0x........): POR
HSE: 12000000 Hz, PLL: 160000000 Hz, SYSCLK: 160000000 Hz, PCLK: ...
===== XCLK Frequency Set =====
    ...
    Actual XCLK: 20.000MHz
SYSCLK after XCLK setup: 160000000 Hz
capture_ctrl held LOW. Expect every status line at 0 and no changes.
[    0s] capture_status=0 ahb_ovf=0 cambuf=000 c5_ready=0 changes=0
```

### Steps and pass criteria

1. The banner is readable at 115200. A readable console proves SYSCLK is within a
   few percent of the reported value.
2. SYSCLK reports 160 MHz before and after XCLK setup. The XCLK report shows
   20.000 MHz.
3. The heartbeat shows `capture_status=0`, `ahb_ovf=0`, `cambuf=000` and
   `changes=0` for at least one minute. `c5_ready` shows whatever the C5 hello world
   drives on GPIO8; it is 0 when the pin is not driven.
4. Measure pins 16, 17 and 18 (`PWM_F`, `PWM_E0`, `PWM_E1`) with the multimeter.
   Each must be below 0.3 V. Also point a phone camera (the front camera usually
   has the weakest IR filter) at the face LEDs U7..U13: they must show no glow.
   This is the go/no-go check for plugging in any camera. The AG32 reference manual documents unconfigured MCU IOs as
   floating inputs after reset (§17.2), with internal pulls of about 40 kΩ when
   enabled, but it does not state the level of a package pin missing from the FPGA
   pin map. A reading near mid-rail therefore means a weak pull-up is fighting the
   47 kΩ pull-down. The fix is to map the three pins in `board.ve` and drive them
   LOW or give them a pull-down (`CFG_KEEP` 2'b01 in `board.asf`). That is a pin-map
   change, so it needs the full prepare, map and fit flow before it can be flashed.
5. Press the C5 reset button (SW2) while the AG32 runs and drives the QIO lines. The
   C5 must still boot its hello world normally. `AG32_nRST` (TP7) must stay at
   +3V3 while the C5 boots, and the AG32 console must not restart.
6. Press the AG32 reset button (SW4) at least five times. Each restart prints the
   banner with reset cause `PIN` or `EXT` and the same clock values.
7. XCLK on the multimeter's DC range: TP13 reads about 1.65 V, and the camera side
   of R35, R33 and R32 reads about 1.4 V. A reading of 0 V or the full rail means
   the clock is stuck.
8. XCLK with the S3 counter at TP13 and at the camera side of R35, R33 and R32:
   each reads 20 MHz ±0.1 %. The counter (`tools/s3-dbg-tool`) prints CH0..CH2
   (GPIO4..GPIO6) and a 10 MHz self-test once a second on its UART0 console; wire
   each input through 100..330 Ω with GND close to the probed point.
9. Record the input current increase over stage 0.

| Step | Result | Notes |
|---|---|---|
| 1 Console | Pass | Banner readable at 115200 (2026-10-23) |
| 2 Clocks | Pass | HSE 12 MHz, PLL and SYSCLK 160 MHz before and after XCLK setup; XCLK 20.000 MHz (divider 16 from 320 MHz) |
| 3 Status lines | Pass | All 0, `changes=0` for over 100 s |
| 4 Pins 16 / 17 / 18 | Pass | 0 V on all three; no glow on the phone camera |
| 5 C5 reset | Pass | C5 restarts, AG32 keeps running |
| 6 AG32 reset ×5 | Pass | Dozens of SW4 resets, each with reset cause `PIN` and identical clocks |
| 7 XCLK DC level | Pass | TP13 1.42 V (43 % of 3.3 V), R35 / R33 / R32 camera side 1.31 V (47 % of 2.8 V): toggling, not stuck |
| 8 XCLK frequency | Pass | S3 counter through 270 Ω: TP13 19.999643, R35 19.999641, R33 19.999641, R32 19.999638 MHz; self-test 10.000066 MHz (+6.6 ppm gate error), so XCLK is about −24 ppm, within crystal tolerance |
| 9 Current | | |

## Stage 2 — GC0308 on DVP2, IR off

Only the DVP2 camera (FPC1, mux channel 2) is available, so stage 2 runs on DVP2.
DVP2 has no IR LED connector. Its RESET and PWDN pins are strapped on the board
(RESET through R42/C50 to +2V8, PWDN through R46 to GND), so the firmware does not
control them.

The `hw-test` firmware runs stage 2 after the stage 1 clock report:

1. Releases JTDI (pin 77) to user IO for DVP0 PCLK. SWD keeps working because it
   uses only JTMS and JTCK.
2. Starts I2C0 at 100 kHz and checks the TCA9546A at 0x70: writing 0x00 must ACK
   and read back 0x00.
3. Selects mux channels 0, 1 and 2 in turn and reads the GC0308 ID (P0:0x00) at
   0x21. Channels 0 and 1 have no camera and must report NACK; channel 2 must read
   0x9B.
4. On channel 2: soft reset (0xFE = 0xF0), the esp32-camera default table
   (`src/include/hw_test/gc0308_default_regs.hpp`, 239 writes), then the settings
   `logic/rtl/dvp.sv` needs, each read back immediately and again after 300 ms:
   - 0x24 = 0xB1: only Y, one byte per pixel.
   - 0x25 = 0x0F: data, PCLK, HSYNC and VSYNC outputs enabled.
   - 0x26 = 0x32: HSYNC high valid, VSYNC low valid, PCLK running around the syncs
     and in blanking. "Valid" is the level during the frame. dvp.sv treats VSYNC
     high as blanking, where it resets its counters and arms capture on PCLK edges.
     The first setting, 0x33 (VSYNC high valid), kept VSYNC high for the whole frame
     (2.77 V average at pin 92; HREF 0.57 V), so stage 3 captured nothing.
     esp32-camera and Linux use 0x03, which also stops PCLK around the syncs.
   - 0x28 = 0x00: no clock division (as in Linux). PCLK measured a steady 10 MHz
     at TP24, one PCLK per two MCLK cycles; 0x11 gave 5 MHz.
   - 0x1F = 0x15: the datasheet default pad drive (sync 8 mA, data 6 mA, PCLK
     4 mA); the table writes 0x00. Before the stage 3 rework, PCLK2 was shorted to
     D0 at the AG32. The PCLK count then depended on which pin drove harder: 0x00
     read a wandering 1.7 to 2.8 MHz, 0x03 (PCLK 10 mA, data 4 mA) a steady 10 MHz,
     0x17 (stronger data) 3.9 to 7 MHz. After the short was removed, 0x15 reads a
     steady 10 MHz.
   - P1:0x53 = 0x83: PCLK gated on the pixels the subsampler skips (bit 7 set). The
     first setting, 0x03, left it running; see stage 3.
   - Output size as the mainline Linux driver does it: the sensor window stays
     648x488, the subsampler halves it (P1:0x54 = 0x22, P1:0x55 = 0x03,
     P1:0x56..0x59 = 0) and the crop window (0x46 = 0x80, y0 8, x0 48, 224x224)
     cuts the centre of the 320x240 result.
   - Page switches change only bit 0 of 0xFE (Linux regmap `selector_mask` 0x01).
     Writing the window registers 0x05..0x0C and raw 0xFE values 0x00/0x01 was tried
     first: the window registers kept their defaults and P1:0x54 reverted.
5. Prints the format, sync, clock, subsample and crop registers and the frame
   timing they imply. The datasheet does not say how a row-time unit maps to PCLK
   in Y-only mode, so the printed frame rate is an estimate; stage 3 measures it.
6. Leaves a UART0 console running (`r RR`, `w RR VV`, `p VV`, `d`, `m VV`, `q`,
   `h`; hex arguments) for trying register values while the S3 counter watches
   PCLK2 at TP24.

Pass criteria:

| Step | Pass | Result |
|---|---|---|
| Mux | write OK, read OK, control 0x00 | |
| ch0, ch1 | no camera (NACK) | |
| ch2 | GC0308 ID 0x9B (match) | |
| Default table | only a few registers differ on read-back (status or self-clearing registers); note which | |
| Settings | 0 differ on both pages, immediately and after 300 ms | |
| Report | 0x24=0xB1, 0x25=0x0F, 0x26=0x32, 0x28=0x00, sensor window 648x488, P1:0x54=0x22, crop on at x 48 y 8, 224x224 | |
| PCLK2 at TP24 | steady 10 MHz on the S3 counter, about 1.44 V DC, with P1:0x53 = 0x03 (`w` on page 1); the 0x83 default gates PCLK at 1/2 subsampling, so the count is lower | Pass (console test 2026-10-23, at 0x03) |
| +2V8 and current | +2V8 at 2.8 V with the camera running; note the input current increase | |

The S3 counter is a pessimistic receiver for the 2.8 V camera signals: its input
high threshold is about 2.5 V. The AG32 guarantees VIH at 1.5 V (reference manual,
electrical characteristics), so the FPGA inputs have far more margin. Stage 3
still checks the data lines with the sensor test pattern (P0:0x2E), because a
solder short already affected PCLK2 and D0.

The row length (224 bytes per HREF if only-Y really gives one byte per PCLK) and
the frame rate are checked in stage 3 from capture timing.

## Stage 3 — FPGA capture of DVP2

The production bitstream runs unchanged. `logic/rtl/lifecycle.sv` raises
`capture_status` only when all three DVP inputs are active (`&dvp_active`), so
with only DVP2 connected a capture is never acknowledged. The pipeline itself
does not need that acknowledgment: a rising `capture_ctrl` releases the pipeline
reset and opens every DVP gate, and the arbiter, codec and AHB writer handle each
camera on its own. Stage 3 therefore drives `capture_ctrl` and watches the DVP2
chunk toggle (GPIO4 bit 3) directly instead of using `TransportService`.

The console command `c` runs one capture:

1. Raises `capture_ctrl`. DVP2's gate opens at the next VSYNC, so the stream starts
   at the first pixel of a frame, and the pipeline reset that `capture_ctrl` LOW
   held has cleared the bit packer.
2. Busy-polls the toggle and copies each finished 1,400-byte chunk from the DVP2
   ring (`0x2001A410`, 15 slots) into a 28-chunk (39,200 byte) MCU buffer, with
   its arrival time. It stops when the buffer is full, or 1 s without a first
   chunk, or 500 ms without a later one.
3. Reads the sticky `ahb_ovf`, then drops `capture_ctrl`.
4. Decodes the copy in software (`src/hw_test/frame_decoder.cpp`, checked bit
   exact against `logic/sim/verilator/codec_reference.hpp` on gradient, bar and
   noise frames) and prints, for each frame up to the delimiter: pixel count as
   rows plus remainder, escapes, bits per pixel, Y min, mean and max, the largest
   difference from row 0 in the same column, and the frame period from the chunk
   arrival times.

`i N` prints frame N of the last capture as hex rows. `tools/hw-test/capture_frame.py`
turns that into a PNG, from a saved console log or by driving the port itself
(close the monitor first):

```
python tools/hw-test/capture_frame.py --port COM7 --capture --frame 0 -o frame.png
```

How to read the frame report:

- Each frame must be `complete` with 50176 pixels = 224 rows + 0. Rows shorter
  than 224 pixels, or fewer than 224 rows per VSYNC, never reach `frame_end`, so
  the first frame comes out `truncated` with no delimiter. More than 224 rows
  shows up from frame 1 on as extra rows: dvp.sv keeps counting rows past 223
  until VSYNC, and those rows are encoded at the start of the next frame.
- `CORRUPT` means a codeword the encoder cannot produce, so the stream copy or
  the AHB writes are broken, not the camera data.
- With the sensor test pattern on (`w 2E 01` or `w 2E 02` on page 0, `w 2E 00`
  to turn it off), a pattern of identical rows keeps the row 0 deviation within
  6 (twice the codec error of 3); larger values point to pixel errors on the
  camera flex. Test the pattern before judging a live image.
- Stage 2 configures every GC0308 that answers and gives the capture test the
  camera mask. `capture_status` must go HIGH exactly when all three cameras run,
  and a capture with the wrong level fails. Chunk toggles on a stream without a
  camera mean its PCLK input picks up noise and fail the capture; toggles of the
  other cameras are expected and only counted. `c S` and `s N S` capture stream
  S (DVP2 by default). An MCU poll after stop cannot catch the roughly 300 ns
  pulse LIFECYCLE gives while a gate closes, so only the rising acknowledgment
  is checked.
- Three cameras (2026-10-24): stage 2 reported cameras 0x7, `c 0`, `c 1` and
  `c 2` each saw `capture_status` go HIGH, and `s 10 0`, `s 10 1` and `s 10 2`
  ran without errors or `ahb_ovf`.
- If PCLK keeps running while the subsampler skips pixels (P1:0x53 bit 7 clear),
  each skipped pixel is also clocked in. The row fills after 112 output pixels,
  each followed by a skipped one, and the image shows the left half of the view
  stretched to twice its width. Bring-up ran this way with 0x03 and the visual
  check missed it; the PC app later showed it as a vertically squeezed, off-centre
  image at the wide `ROI_SCALE`. P1:0x53 is now 0x83.

Pass criteria:

| Step | Pass | Result |
|---|---|---|
| Chunks | 28 chunks, no timeout | Pass: 28 chunks, first after 40 ms, 272 KB/s (2026-10-23) |
| ahb_ovf | 0 | Pass |
| Other streams | 0 toggles | Pass |
| Frame size | every complete frame 50176 pixels (224 rows + 0) | Pass: frames 0 and 1 complete, frame 2 cut by the buffer end |
| Test pattern | complete frames, row 0 deviation <= 6 for a pattern of identical rows; PNG looks as expected | |
| Frame period | note the fps | 52 ms, about 19 fps (chunk-time estimate), 2.1 bits/pixel live |
| Live image | the PNG shows the scene, correct aspect, no stripes or tearing | |

The first capture timed out with no chunks because VSYNC was high valid (0x26 =
0x33); see stage 2. It passed after `w 26 32`, which is now the default. The test
pattern and the live image both decoded correctly (visual check, 2026-10-23).

The 19 fps follows from the esp32-camera table timing at a 20 MHz XCLK. One row
is Hb (0x0F low nibble and 0x01: 0x132 = 306) + Sh_delay (0x12: 42) + 652 = 1000
PCLK, and a frame is about VB (12) + 488 rows, so 50 ms at 10 MHz PCLK; subsample
and crop do not shorten it. Blanking will be reduced later.

After stage 3 the XCLK request moved to 24 MHz in both `hw-test` and the
production application. CLKOUT4 divides the 320 MHz PLL by an integer, so 24 MHz
becomes 320 / 13 = 24.615 MHz and PCLK about 12.3 MHz, for about 24 fps with the
table blanking. hw-test prints the achieved XCLK; stage 4 measured 24 fps. For an overclock option, 320 / 12 = 26.667 MHz (PCLK 13.3
MHz) is the fastest divider under the 14 MHz PCLK limit; 28 MHz would round to
320 / 11 = 29.091 MHz (PCLK 14.5 MHz, over the limit). Exact 24 or 28 MHz needs a
different PLL frequency, which is a bitstream change.

## Stage 4 — Codec on hardware

Stage 3 already shows the codec output is well formed: frames decode to exactly
224 x 224 pixels and end at the delimiter, with no invalid codewords, and the
images look right. Stage 4 adds three checks the hardware has not had yet. It
uses the same DVP2 capture, so all three cameras are not needed.

- **Determinism.** Every complete frame now has an FNV-1a hash of its decoded
  pixels (`c` prints it, `src/hw_test/frame_decoder.cpp` computes it). A static
  input must decode to the same pixels every time. The GC0308 test pattern is the
  static input; if it still varies, the sensor's own processing (AEC, AWB)
  changes the pattern rather than the codec.
- **Repeated start and stop.** `s N` (hex, default 16) runs N captures back to
  back. Each restarts the pipeline from reset, so each must again start at a frame
  boundary. One line per capture shows chunks, complete frames, the frame 0 hash
  and how many frames differ from frame 0 of the first capture, plus any
  `TIMEOUT`, `AHB_OVF`, `OTHER STREAMS`, `WRONG SIZE` or `CORRUPT`. A summary line
  closes the soak.
- **Content.** Bits per pixel and escapes from `c` across scenes: the test pattern,
  a covered lens, a bright light, a high-detail scene. No scene may give a
  `CORRUPT` frame or `ahb_ovf`. With one camera the AHB writer has plenty of
  headroom (worst case 16 bits per pixel at about 12 Mpixel/s during HREF, against
  about 390 Mbps); the three-camera worst case is a stage 7 item.

Procedure (hw-test firmware with XCLK 24 MHz):

1. Check the boot log: `XCLK requested 24 MHz, set to 24615384 Hz`. Run `c` and
   note the frame period (about 24 fps expected).
2. Test pattern: `p 00`, `w 2E 01`, `c`. Every complete frame must show the same
   hash. Then `s 20` (32 captures): every line clean, 0 differ.
3. Live scene: `w 2E 00`, `s 20`. Every line clean; hashes differ, which is
   expected.
4. `c` with the lens covered, at a bright light and at a detailed scene: note bits
   per pixel and escapes.

Pass criteria:

| Step | Pass | Result |
|---|---|---|
| XCLK 24 MHz | 24615384 Hz reported; frame period noted | Pass: 24 fps (2026-10-23) |
| Pattern determinism | same hash in every frame of a capture | Pass |
| Pattern soak | 32 of 32 captures clean, 0 differ | Pass: 0 differ |
| Live soak | 32 of 32 captures clean | Pass |
| Content | no CORRUPT, no ahb_ovf; note bits per pixel and escapes per scene | Pass: no CORRUPT, no ahb_ovf |

## Stage 5 — AG32 to C5 link

Stage 5 checks the three AG32-to-C5 connections with the production AG32
transport code: UART1 control, the READY line and SPI1 QIO records. The C5 runs
the hw-test app of the C5 repo (ESP-IDF 6.0), in
`test_apps/hw_test` on `main`.

The debugger and the C5's USB both supply the board, so they cannot be connected
at once. Flash the AG32 with the debugger, then unplug it and run the board from
the C5's USB. The AG32 console then goes through the ESP32-S3 UART bridge
(`tools/s3-dbg-tool`) on J1 (TX, RX and GND only), so both logs can be watched.
The AG32 also runs the link test by itself, so the C5 log alone can judge it.

AG32 side (`src/hw_test/link_test.cpp`): hw-test initializes the production
`TransportService` after stage 2. The service stays STOPPED, so it never raises
`capture_ctrl`; its control channel answers the C5's HELLO and STATUS requests.
The main loop polls without sleeping. (The UART1 RX FIFO holds only 16 bytes,
about 170 us at 921600 baud; since 2026-12-25 an interrupt empties it.)
While READY is high, the AG32 sends bursts
of 1000 records on stream 2, each burst a new epoch, with 50 ms between bursts.
Each record goes through the record sender's backend calls: CRC0 by DMA,
WAIT_READY, WRDMA (command 0xA3, one quad address byte, the 18-byte header in
five quad phases, the payload by DMA) and WR_DONE (0x07). Payload byte i is
i + sequence, filled a word at a time. The CRC0 result goes on the wire, as in
production. Console commands:

- `a` turns the bursts off and on (turn them off for stages 3 and 4). The
  bursts skip the software CRC check, since the C5 checks every CRC.
- `t [N]` (hex, default 1000) sends one burst and also compares CRC0 with a
  software CRC-32 on the AG32 (about 1.2 ms per record). `f [N]` sends without
  that check, at the production rate.
- Both print records per second and Mbps, the average time per stage (poll,
  fill, CRC0, check, READY, WRDMA setup, wire, halt, WR_DONE, read from the
  mcycle counter), the production stages alone and the theoretical wire time.
- `k DD` sets the SPI1 clock to SYSCLK / DD until reset. Only even dividers
  are accepted: `k 5` measured exactly like `k 4`, so odd dividers appear to
  round down.
- `y` prints READY and the control channel's error counters.
- `c`, `s` and `i` do not poll the control channel, so the C5 counts a few
  control timeouts while they run.

hw-test builds at `-Os` like the release build. At the debug default `-Og` the
CPU-side stages took about five times longer (WRDMA setup 35 us instead of 5 us)
and did not represent the production record sender.

C5 side (`test_apps/hw_test` in the C5 repo, with the shared modules in
`components/` in the C5 repo): SPI2 half-duplex QIO slave in segment mode on
the IO_MUX pins (IO0..IO3 GPIO7, 2, 5, 4; SCK GPIO6; CSN GPIO10), eight 1,440-byte
DMA buffers, READY (GPIO8) high while at least two are posted. Each record is
checked for length 1,418, header fields, sequence continuity, the payload
pattern and, last, the CRC-32. A CRC failure on a record whose header and
payload are intact therefore points at the AG32's CRC0. The first two records
and the first failures are dumped in hex. UART1 (RX GPIO23, TX GPIO24) sends
HELLO and STATUS alternately every 500 ms. Every 10 s the C5 holds READY low for
one second and counts the records that still arrive: the AG32 checks READY
before each record, so at most the one already started may arrive. A report
line every second gives records per second, Mbps, every error counter, the
READY hold results and the control counters. During a hold the AG32's burst
stops with a READY timeout (100 ms) and the next burst starts a new epoch.

Findings so far (2026-10-23):

- UART1 control works both ways: HELLO and STATUS ACKs, round trip about 1 ms.
- READY works both ways: the AG32 reads it, and during a READY hold CS activity
  drops from about 1,070 to 1 edge per second (the C5 counts CS falling edges
  with a GPIO interrupt on GPIO10).
- CRC0 matches the software CRC-32 (0 mismatches). The 1,354 us first measured
  for CRC0 also held the test's own software CRC-32 check, now timed as the
  separate `check` stage. With the payload fed to CRC0 as 32-bit DMA words,
  CRC0 takes 34 us per record at `-Os`.
- Throughput (2026-10-24, `-Os`, `f 3E8`). Average per record:

  | SPI1 | poll | CRC0 | READY | WRDMA setup | wire (theory) | halt | WR_DONE | production stages | measured |
  |---|---|---|---|---|---|---|---|---|---|
  | 20 MHz | 7.4 | 33.7 | 0.6 | 4.8 | 142.8 (142.7) | 1.4 | 3.0 | 194.1 us, 58.4 Mbps | 52.5 Mbps |
  | 40 MHz | 7.5 | 33.7 | 30.1 | 4.8 | 71.5 (71.3) | 1.4 | 2.3 | 151.6 us, 74.8 Mbps | 65.3 Mbps |

  The measured rate also includes the test's payload fill (about 22 us). The
  wire time matches the SPI clock, so the payload DMA keeps SPI1 fed even at
  40 MHz. A DMA burst cannot help anyway: SPI1 has no TX FIFO, only the one
  32-bit PHASE_DATA register that the DMA refills after each word (manual
  section 21.2.3).
- At 40 MHz the C5 receives cleanly, about 104,000 records with no CRC, header,
  pattern or sequence error, but the hw-test C5 firmware's checker cannot keep
  up with 5,000 records/s: 971 of 1,000 records waited for READY, `behind`
  grew by about 4,870 per second and the C5 counted control timeouts during the
  bursts. Production kept 20 MHz at this point; stage 6 showed the limit was
  the C5 checker, and production moved to 26.7 MHz (see stage 6).
- Dummy clocks. The C5 slave latched command 0xA3 and address 0 but counted
  11,312 data bits, 1,414 bytes: the ESP32 slave half-duplex protocol puts 8
  dummy clocks after the address (ESP-IDF's master uses 8 in every line mode on
  the C5), and the production WRDMA had none, so 4 header bytes were lost. The
  production backend now sends the address and 4 dummy quad bytes.
- No record completed, because the C5 raised `cmd_err` on the bare WR_DONE
  opcode: its driver completes a receive buffer only on WR_DONE (CMD7). The RX
  FIFO overflow flag that came with it was a consequence: the unclosed buffer
  filled up with the next record. The C5 prints the slave's last command, address,
  data bit count and error flags (cleared after each print) whenever CS toggles
  without a record. The AG32 console command `o VV [N]` closes records with
  opcode VV and N zero bytes. `o 7 2`, the opcode then the address byte and 8
  dummy clocks on one line, completed records, and the production WR_DONE now
  sends exactly that (`o 7 0` reproduces the failure). `o 7 1`, `o A7 5` and
  `o A7 1` work as well, so the slave needs clocks after the opcode rather than a
  particular address and dummy pattern; production keeps the ESP-IDF form.
- With both fixes the first records arrived intact: header fields in order, the
  payload pattern from byte 0, and the CRC0 value correct, so the QIO byte and
  nibble order and the payload DMA are right.
- Records were lost only right after a C5 reset (1 of 10, or a gap of 4 in 1,000),
  never in later bursts. The C5 prints its first two records on the 115200 baud
  console, which blocks the receiver task for about 20 ms, and READY was updated
  only by that task: it stayed high while all 8 buffers filled, and the next
  records found no buffer. READY now follows the driver's receive callback in the
  SPI interrupt, which drops it as soon as fewer than two buffers remain. The
  production C5 firmware needs the same structure.

If records then complete, the dumps tell the rest: `magic found at byte N` means
N extra bytes in front, and a correct header with `bad pattern` at byte 0 to 3
points to byte or nibble order on the QIO lines.

Procedure:

1. Flash the AG32 hw-test with the debugger, then unplug the debugger.
2. Flash the C5 over USB (`idf.py -p <port> flash monitor` in
   `test_apps/hw_test` in the C5 repo)
   and keep the monitor open. Expect the CRC-32 self-test `0xCBF43926` and
   `SPI2 slave HD QIO ready`. The AG32 starts its bursts as soon as READY rises.
3. Read the first two record dumps for the framing, then let it run for a
   minute or more.

Pass criteria (all from the C5 log):

| Step | Pass | Result |
|---|---|---|
| C5 boot | CRC-32 self-test 0xCBF43926, SPI and UART started | Pass (2026-10-23) |
| Control | HELLO and STATUS ACKs, control timeouts and bad frames stay 0 | Pass: round trip about 1 to 2 ms, 0 bad frames. The one timeout per READY hold is the AG32 waiting out its 100 ms READY timeout without polling the control channel |
| Framing | first records 1,418 bytes, header and pattern correct | Pass after the WRDMA dummy clocks and the WR_DONE address and dummy clocks |
| Records | `len`, `hdr`, `seq`, `pat` stay 0 over 100,000 or more records | Pass (2026-10-24): about 147,000 records at 20 MHz and 104,000 at 40 MHz with no new error. `len 1` dates from before these runs and did not grow |
| CRC0 | `crc` stays 0 | Pass: 0 CRC errors, CRC0 matches the software CRC-32 |
| READY | every READY hold ok (at most one record while held) | Pass: 0 records while held, CS down to 2 edges per second |
| Throughput | note records/s and Mbps; the transport target is 40 Mbps sustained | Pass at 20 MHz: the C5 measured 42 to 44 Mbps sustained over the automatic bursts (including the 50 ms pauses), with READY never falling behind. A single burst runs at 52.5 Mbps, and the production stages alone take 194 us per record (58.4 Mbps) |

## Stage 6 — C5 to PC over Wi-Fi

The C5 hw-test app (`test_apps/hw_test` of the C5 repo) joins a 5 GHz
access point and forwards every AG32 record to the PC as one UDP datagram; the
PC checks them with `test_apps/hw_test/tools/stage6_receiver.py` in that
repository. The AG32
side is the unchanged stage 5 hw-test, which sends records whenever READY is
high. The runs below set SPI1 with `k`; the AG32 now boots at 26.7 MHz.

- Wi-Fi: station, 5 GHz only, up to 802.11ax (HE20 on the C5), power save off.
  The credentials live in the git-ignored `components/wifi_link/secrets.hpp`.
- Data path: each SPI receive buffer is the payload of a lwIP `netbuf_alloc()`
  buffer with room for the UDP, IP and link headers in front, so
  `netconn_sendto()` hands the record to the Wi-Fi driver by reference with no
  copy. When the driver has no free TX buffer the send retries every 1 ms for
  up to 100 ms; the receiver's buffers run out meanwhile and READY drops, so
  the AG32 waits instead of losing records.
- Discovery: the C5 broadcasts the control v2 `DISCOVERY` every second on UDP
  port 47530 while no PC streams. The PC asks for the records with a hw-test
  `STREAM` request to port 47531, repeated every second; the C5 stops after
  5 s without one. The v2 handshake and session control are not part of this
  stage.
- While a PC streams, the C5 counts the records and checks only their length;
  without a PC it checks each record as in stage 5. The C5 now builds with -O2
  (`sdkconfig.defaults`); stage 5 ran at -Og.

Procedure:

1. Flash the AG32 hw-test as in stage 5 and power the board from the C5 USB.
2. Copy `components/wifi_link/secrets.hpp.example` to `secrets.hpp` next to it
   in the C5 repo and fill in the SSID and password, then, in
   `test_apps/hw_test`, delete `sdkconfig` (it is generated from
   `sdkconfig.defaults`) and run `idf.py -p <port> flash monitor`. Expect
   `Wi-Fi: got address` and, every 10 s, the channel, PHY mode and RSSI.
3. On the PC, on the same network, from the C5 repo root:
   `python test_apps/hw_test/tools/stage6_receiver.py`. Allow
   Python through the Windows firewall for UDP; without the broadcast, pass the
   C5 address with `--c5`. The C5 prints `UDP: streaming records to`.
4. Let it run for a few minutes, then repeat with `k 06` (26.7 MHz) and `k 04`
   (40 MHz) on the AG32.

Results (2026-10-25), end to end at the PC, over the AG32 automatic bursts:

| SPI1 | PC Mbps | rec/s | C5 `retry` / `drop` | C5 `behind` | Control timeouts | C5 heap free / minimum / largest |
|---|---|---|---|---|---|---|
| 20 MHz (`k 08`) | 43.4 | 3,822 | 0 / 0 | 77 | 0 | 121 / 31.6 / 111 KB |
| 26.7 MHz (`k 06`) | 48 to 50 | 4,200 to 4,500 | 232 / 0 | about 530 | 0 | 138 / 34.9 / 102 KB, fresh boot |
| 40 MHz (`k 04`) | 56 to 57 | 4,900 to 5,000 | 1,147 / 0 | 746,820 | 1 of 1,011, at the start | 63 / 29.7 / 22.5 KB |

- No record was lost, reordered or corrupted at any speed: 676,000 records at
  20 MHz, 2.39 million at 40 MHz and 390,000 at 26.7 MHz, all with 0 `lost`,
  `order`, `len`, `hdr`, `crc` and `pat` on the PC. `epochs` counts the AG32
  bursts, each of which starts a new epoch.
- The link stayed clean with deliberate interference near the antenna at
  -62 dBm.
- At 40 MHz Wi-Fi is the limit: the SPI link outruns the radio, the Wi-Fi
  driver keeps most of its 64 TX buffers queued, `retry` and `behind` count the
  resulting READY back-pressure (no loss), and the heap's largest free block
  shrinks to 22.5 KB. At 26.7 MHz the radio keeps up with only occasional
  retries.
- The many control timeouts of stage 5 at 40 MHz came from the C5 checker at
  -Og; with the forwarding firmware at -O2 there is at most one, at startup.
- Decision (2026-10-25): production SPI1 moves from 20 MHz (SYSCLK / 8) to
  26.7 MHz (SYSCLK / 6), about 25 % above the 40 Mbps target without saturating
  Wi-Fi. 40 MHz adds only about 7 Mbps and keeps the radio and the C5 heap at
  their limit.
- For production, `CONFIG_ESP_WIFI_DYNAMIC_TX_BUFFER_NUM` of about 32 would
  halve the worst-case heap held by queued frames.

Pass criteria:

| Step | Pass | Result |
|---|---|---|
| Wi-Fi | associates on 5 GHz (HE20 or VHT20), RSSI noted | Pass: channel 36, HE20, RSSI -32 to -47 dBm, 0 disconnects |
| Discovery | the PC tool prints the `DISCOVERY` and starts streaming | Pass |
| Records | `len`, `hdr`, `crc`, `pat` stay 0 on the PC over 100,000 or more records | Pass at all three speeds |
| Loss | `lost` and `order` stay 0, C5 `drop` stays 0 | Pass at all three speeds |
| Throughput | PC Mbps; the transport target is 40 Mbps sustained | Pass: 43.4 Mbps at 20 MHz, 48 to 50 at 26.7 MHz, 56 to 57 at 40 MHz |
| 40 MHz | as above with `k 04`; note C5 `retry`, `behind` and control timeouts | Pass, Wi-Fi limited (see above) |

## Stage 7 — End to end: three cameras to decoded images on the PC

Real camera data over the whole production path: GC0308 → DVP → FPGA codec →
SRAM rings → AG32 `TransportService` (chunk interrupts, queues, CRC0, WRDMA,
WR_DONE) → C5 → Wi-Fi → PC, where every stream is decoded and frames are saved
as PNG.

- AG32 hw-test: the production service, already running for stage 5, starts
  the capture when the C5 sends `START_CAPTURE` over UART1 and sends the camera
  chunks itself. While it captures, the synthetic bursts, `t`, `f`, `c` and
  `s` are refused (they would share SPI1 or `capture_ctrl`), and the heartbeat
  line becomes a `capture:` line: state, epoch, records per second, the next
  sequence and pending chunks per stream, overruns (`ovr src` for `ahb_ovf` or
  queue, `q` for the queue alone) and CRC0, DMA and SPI errors.
- C5 hw-test: the hw-test `STREAM` request has a command 2, "stream and
  capture". While a PC streams with it, the C5 sends `START_CAPTURE` and waits
  for `EPOCH_STARTED`; when the stream ends it sends `STOP_CAPTURE`. A STATUS
  reply showing the capture inactive while it should run (the service latched
  FAULT) gets a `RESTART_CAPTURE`, which starts a new epoch. The C5 report line
  shows `capture on/off`, the epoch and the start, restart and refused counts.
- PC: `crates/hw-test-receiver` in the PC repo (on `main`), a standalone tool next to the application. It
  checks every record like `stage6_receiver.py`, feeds each stream to the
  shared `codec::StreamDecoder` (missing records become `mark_loss`, so the
  decoder hunts for the next delimiter), and reports per camera the records
  and frames per second and the decoder's discards by reason. Every 5 s it
  saves the latest frame of each stream and all three side by side
  (`stage7_frames/all_<time>.png`). `cargo run --release --example fake_c5`
  in that crate stands in for the C5 on loopback.

First run (2026-10-25): streams 0 and 2 decoded at 24 to 25 fps with no loss
or decode discard, about 7 Mbps for the three streams, but the epoch faulted
every 10 to 13 s with a CRC0, WRDMA or WR_DONE "timeout" and the C5 restarted
it. Cause: `TransportService::poll_sender()` checked the stage deadline before
polling the hardware, and the AG32 `capture:` line blocks the main loop for
about 9 ms, so a stage that had finished during the print was declared timed
out. The sender now polls the stage first and applies the deadline only while
the hardware is still busy (host test "main-loop stall"). That left CRC errors
about once a minute: the CRC stage chains its payload DMA in the first poll
after the stall and is still busy then. A poll gap longer than the deadline now
restarts the deadline; a real hang still times out once polling is regular. Stream 1 arrived at
about 170 records/s but never decoded a frame: no frame delimiter in its
stream (see below).

Second run, with the stall fix: one epoch for about 240 s with no fault. Streams
0 and 2 ran at 24 to 25 fps (about 220 records/s each), and their saved frames
look correct. The PC counted 0 `lost`, `order`, `len`, `hdr` and `crc` and no
decode discard; the AG32 counted no overrun and no CRC0, DMA or SPI error; the
C5 had no retry or drop, with the heap minimum at 124 KB. About 7.2 Mbps for
the three streams. With the second fix, a 660 s run stayed in epoch 1 with no
restart and no CRC0, DMA or SPI error: about 436,000 records, 0 lost, and
16,230 frames on each of streams 0 and 2 (24.6 fps), 7.5 Mbps average.

Camera 1 (DVP1) is a hardware fault, not a transport one. Its records arrive
intact (165 to 215 records/s, following the scene), but its stream carries no
frame delimiter: the AG32's own `c 1` decode, which reads SRAM without the
transport, shows frame 0 still unterminated after 143,536 pixels (a frame is
50,176). SCCB and configuration pass (`cameras configured: 0x7`) and
`capture_status` goes HIGH, so PCLK and VSYNC run. Swapping the camera modules
of DVP0 and DVP1 moved the fault to stream 0, so it travels with the camera
module (its sensor or FPC, most likely HREF), not with the main PCB or the
FPGA. Recheck with a replacement module.

Known hw-test limitation, won't fix (2026-10-25): when the PC stops the
receiver, the C5 hw-test returns to its stage 5 checker before its
`STOP_CAPTURE` (sent up to 100 ms later) has stopped the AG32. The checker then
reports the last camera records as `bad pattern` and dumps them on the 115200
baud console, which blocks the C5 receiver task long enough to hold READY low;
the AG32 queues overrun, the service latches FAULT and answers the STOP with
NACK. The records themselves are intact, so the test result is unaffected.
The service stays in FAULT, which refuses `START_CAPTURE` (only
`RESTART_CAPTURE` leaves it), and the C5 hw-test sends RESTART only while it
tracks a running capture: reset the AG32 before the next receiver run, or the
C5 keeps getting NACK for its START. Production firmware has no stage 5 checker;
the production C5 must still answer a refused START with RESTART.

Expected rates at 24 fps and about 2 bits/pixel (stage 4): about 240 records/s
and 2.7 Mbps per camera, 8 Mbps for three, well inside the 48 to 50 Mbps the
link sustains. The worst case is a high-detail or noisy scene: at 16 bits per
pixel three cameras would need about 58 Mbps, more than the link, and the AG32
queues would overrun (FAULT, then RESTART from the C5).

Procedure:

1. Flash the AG32 hw-test and the C5 hw-test, then power the board from the
   C5 USB. All three cameras configured (`cameras configured: 0x7`).
2. On the PC, in a PC repo checkout of `main`:
   `cargo run --release -p hw-test-receiver`
   (add `--c5 <address>` without the broadcast). The C5 prints
   `streaming records to ..., with camera capture` and
   `START_CAPTURE done ..., epoch N`; the AG32 prints `capture: RUNNING`.
3. Let it run for a few minutes, then open the PNG files.
4. Stop with Ctrl+C: the C5 sends `STOP_CAPTURE` and the AG32 returns to
   `STOPPED`. Start the receiver again: a new epoch, decoded from its first
   frame.
5. Worst case: point the cameras at a detailed, high-contrast scene and watch
   the record rate, the AG32 `pend` and `ovr` counters and the C5 `retry`.

Pass criteria:

| Step | Pass | Result |
|---|---|---|
| Start | `EPOCH_STARTED` on the C5, `capture: RUNNING` on the AG32, records on all three streams | Pass (2026-10-25) |
| Records | PC `lost`, `order`, `len`, `hdr`, `crc` stay 0; AG32 `ovr` and `err` stay 0 | Pass after both stall fixes, 660 s |
| Decode | about 24 fps on each stream, no discards | Streams 0 and 2 pass; stream 1 has no delimiter (faulty camera module, moves with it) |
| Images | the saved frames show the three camera views correctly | Streams 0 and 2 correct; stream 1 open |
| Stop and restart | STOP returns the AG32 to STOPPED; a new run starts a new epoch and decodes cleanly | hw-test limitation: the stop faults the AG32 (see the won't-fix note); reset it before the next run |
| Worst case | note Mbps, `pend` and any overrun or RESTART with a detailed scene | |

## Production firmware bench (milestone M2)

The production firmware (`pio run -e debug`, with the bitstream promoted from
`timing_batch_ir_pwm`, which maps the IR PWM pins) against the C5 hw-test, which
speaks UART control v2 and forwards camera parameters from
`test_apps/hw_test/tools/configure.py` (`protocol/v2/CONFIG_PARAMS.md`). Run on
2026-10-25 after the board fixes listed under the findings.

| Check | Result |
|---|---|
| HELLO, STATUS, AG32 log lines and events on the C5 console | Pass: UART control v2, bitstream hash and firmware version reported |
| Camera bring-up | Pass on DVP0 and DVP2 after the fixes; DVP1 module dead |
| Streaming to `hw-test-receiver` (stage 7) | Pass |
| `FLIP_X` | Pass; the sensor mirrors its whole image before the 224 × 224 crop |
| Manual exposure (`aec_enable=0`, `exposure_us`) | Pass on DVP2: P0:0xD2 bit 7 cleared, 0x03/0x04 hold the row count, image darker at 2 ms |
| Face IR dimming at 20 kHz | Pass after the rework: 0.8, 4.9 and 10 mA at 50, 250 and 500 ‰, 0 mA at 0 ‰ |
| Eye IR dimming | Not tested in this run; no eye LEDs attached. Later: about 10 mA with the 510 Ω rework (noted 2026-12-06), and 4.9 mA at 500 ‰ on both eyes with the 1.24 kΩ rework (2026-12-29). Other dimming steps are still open |
