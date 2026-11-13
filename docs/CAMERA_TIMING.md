# Camera timing and turbo mode

How the AG32 sets up the GC0308 readout for a frame rate. The code is
`src/camera/camera_timing.cpp` (the plan), `src/camera/capture_config.cpp` (its
registers) and `src/app/capture_control.cpp` (when it is applied). The host
test `tests/mcu/test_capture_config.cpp` checks every rule below and writes
`testdata/camera_timing_vectors.json` for the PC simulator.

The sensor facts come from a bench study of one GC0308 module at room
temperature (the GC0308 high-fps guide, kept outside this repository) and were
checked on this board in turbo mode milestone T0. Sections of that guide are
cited as "guide §n".

## Why the Standard readout is slow

The esp32-camera table reads the whole 648 × 488 array; the ISP subsampler and
crop then cut the 224 × 224 output. Subsampling and cropping save bandwidth
but no time (guide §2), so every scale runs at the same 24.6 fps. Only a shorter
sensor window, shorter blanking or skipped rows make frames faster.

## Timing formula

Units are PCLK = XCLK / 2 (Y-only output, `clk_div_mode` 0).

- Row length = Hb + Sh_delay + window width + 4. In even-skip it is
  Hb + Sh_delay + width / 2 + 3.5 (guide §11 Q3), so the code keeps row lengths
  doubled (`row_pclks_x2`).
- Frame = row length × (VB + window height).
- The output is the window minus 8 in each direction (4 dummy rows and columns
  on each side): Zoom 232 → 224, Wide 456 / 2 → 224 (ISP 1:2), even-skip height
  464 / 2 − 8 = 224.

Hard limits (guide §3, §14): Sh_delay ≥ 32, VB ≥ 4 and VB > St + Et, Hb ≥ 141
with stock analog pulses, Hb ≥ 54 with the shortened pulses, PCLK ≤ 14 MHz
(FPGA constraint), pad drive `0x1F` = `0x15`, `P1:0x53` = `0x83`.

## Readout modes

| Mode | Window (w × h) | Start (row, col) | Row length | Readout regs | `P1:0x54` | Crop `0x46` |
| --- | --- | --- | --- | --- | --- | --- |
| Standard (`READOUT_MODE` 0) | 648 × 488 | 0, 0 | Hb + 42 + 652 | `0x15` = `0x0A`, St/Et 2/2, Sh 42 | Wide `0x22`, Zoom `0x11` | on, at the ROI |
| Turbo Zoom (1) | 232 × 232 | `ROI_Y`, `ROI_X` | Hb + 32 + 236 | `0x15` = `0x0A`, St/Et 0, Sh 32 | `0x11` | off |
| Turbo Wide normal (1) | 456 × 456 | 2·`ROI_Y`, 2·`ROI_X` | Hb + 32 + 460 | as Zoom | `0x22` | off |
| Turbo Wide even-skip (2) | 456 × 464 | 4·⌊min(`ROI_Y`, 12) / 2⌋, 2·`ROI_X` | Hb + 32 + 231.5 | `0x15` = `0x4A` | `0x12` | off |

A camera is Standard while `TURBO_ENABLE` is 0 or its `FPS_TARGET` is 0. Its Hb
and VB are `HBLANK_PIXELS` and `VBLANK_ROWS`. Under turbo's faster clock a
Standard camera gets VB = round((VB + 488) × PCLK_turbo / PCLK_standard) − 488,
so it keeps the rate it has at `XCLK_KHZ` (24.6 fps by default).

## Choosing a turbo plan

1. The target is `FPS_TARGET`, at most 60 without `FPS_UNLOCK`.
2. The first shape that reaches the target with Hb at its floor and VB 4 wins,
   else the last (fastest) one: Zoom stock, then (unlocked) Zoom shortened; Wide
   normal stock, then even-skip stock, then (unlocked) even-skip shortened. So
   Wide 30 and 45 read normally, Wide 60 uses even-skip, and the shortened pulses
   (`0x10` = `0x24`, `0x11` = `0x0C`) appear only in the danger zone.
3. Hb-first padding: Hb = the largest Hb that still reaches the target with VB 4,
   at most 306 and at least the floor; then the watchdog margin is added.
4. VB fills the rest: frame rows = ⌊PCLK / (target × row)⌋, VB = max(4, rows −
   height). The rate in effect, PCLK / (row × (VB + height)), is never below the
   target unless the target is out of reach.

At PCLK 13.913 MHz (XCLK 640 / 23) the presets give:

| Scale | Target | Mode | Hb | VB | fps |
| --- | ---: | --- | ---: | ---: | ---: |
| Zoom | 30 | window | 306 | 575 | 30.03 |
| Zoom | 45 | window | 306 | 306 | 45.05 |
| Zoom | 60 | window | 306 | 171 | 60.14 |
| Wide | 30 | window | 306 | 125 | 30.00 |
| Wide | 45 | window | 180 | 4 | 45.00 |
| Wide | 60 | even-skip | 231 | 4 | 60.11 |

Maxima (`FRAME_RATE_MAX`): Zoom 144.1 (unlocked 183.1), Wide 73.5 (unlocked
93.6).

## Window position, CFA and lens shading

- CFA phase `0x14[5:4]` = 0b01 XOR (row start odd << 1) XOR (column start odd),
  a masked write that keeps the flip bits (guide §11 Q2). Only Zoom can start on
  an odd row or column.
- Lens shading runs in window coordinates (guide §13): centre row = 240 − row
  start, column = 320 − column start, written in ~4 px units to `0x91` and
  `0x92`. `0x91` takes 0–`0x7F` and `0x92` 0–`0xFF`, no negative values; outside
  that the AG32 turns lens shading off for the camera (`0x20` bit 0). That
  happens only in Zoom, for windows right of or below the centre.
- A live ROI move of a turbo camera writes only the window start, CFA and lens
  shading: the plan's registers are compared one by one with the previous plan
  and only changed ones are written. The start latches at the next frame (guide
  §11 Q1).

## Exposure and AEC

- Manual exposure rows ≤ frame rows (12-bit register); in even-skip the rows,
  the anti-flicker step and the AEC levels are rounded down to even (guide §13:
  odd exposures break the Bayer phase).
- With anti-banding the step is half a mains period in rows and the levels the
  largest multiple that fits the frame. Without it the table's levels are
  clamped to the frame rows, so a short turbo frame never stretches. `0xEC`
  stays `0x20` (level 3 = level 4).

## Changes take effect while stopped

`TURBO_ENABLE`, `FPS_TARGET`, `FPS_UNLOCK`, `ROI_SCALE`, `HBLANK_PIXELS`,
`VBLANK_ROWS` and `XCLK_KHZ` are *stopped* parameters, so the transitional
frames of a window or subsampler change (guide §11) never reach a capture.
Turbo cameras keep `HBLANK_PIXELS` and `VBLANK_ROWS`, and turbo keeps
`XCLK_KHZ`, without using them; `RAW_REG` can still write the registers.

## Frame integrity

A frame with any sensor line of the wrong length ends with the long delimiter
and the PC drops it ([`SHARED_IMAGE_CODEC.md`](SHARED_IMAGE_CODEC.md#frame-integrity)).

## Drift watchdog

With Hb only a few PCLKs above its minimum, the GC0308 image slowly turns white
and stops following the exposure after 90–250 s (guide §14). The black-level
readings `0x33`–`0x35` creep up for a minute before it shows. Any real change of
Hb or VB resets it. Stock Hb 84 drifted on both units tested; Hb 90–141 and the
shortened pulses at Hb 54 stayed clean for 6–15 minutes. Presets run at Hb
180–306, far from the edge; only high Custom and danger-zone targets run near
the floor.

The AG32 watches every camera (`DriftWatchdog`, `CaptureControl::poll_watchdog`):

- It reads `0x33`–`0x35`, the exposure and the AEC luma `0xD4` once per second,
  one register per main-loop pass and only while no register batch runs.
- 10 s after the camera's last timing change it takes the median of five
  readings as the baseline. Baselines differ per unit (`0x31`–`0x33` and
  `0x3E`–`0x41` were seen).
- It triggers when any of the three is 8 or more above its baseline on two
  readings in a row. The registers read 0 with the shortened pulses, so with an
  all-zero baseline it instead triggers on a white image: AEC on, exposure at the
  anti-flicker step or below and luma ≥ `0xF0`, twice in a row.
- On a trigger it adds 32 to the camera's Hb (VB shrinks to keep the target where
  it can; otherwise the rate drops and `FRAME_RATE` shows it), keeps the margin
  until reboot, starts a new baseline and sends the UART `EVENT`
  `CAMERA_TIMING_MARGIN` (camera, Hb, steps), which the C5 forwards to the PC.
  After three steps only the event is sent.
