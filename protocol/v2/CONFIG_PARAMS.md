# Configuration parameters

This file lists the parameters of the two configure requests in
[`CONTROL_UDP.md`](CONTROL_UDP.md#configure-requests): `CONFIGURE_CAPTURE`
(capture domain) and `CONFIGURE_DEVICE` (device domain). The capture domain
also travels over the UART in `CONFIGURE_CAPTURE` frames
([`../uart/CONTROL_UART.md`](../uart/CONTROL_UART.md)) with the same entry
encoding and parameter numbers.

## Ownership and persistence

- The C5 owns all configuration and keeps it in NVS. The AG32 has no
  persistent settings: it boots with the factory defaults below and is
  configured by the C5.
- On every AG32 boot (a new `boot_id` in `HELLO`) the C5 sends the saved
  capture profile with `SET` before it allows `START_CAPTURE`.
- `SET` and `RESET` change only the values in effect. `SAVE` writes them to
  NVS as the boot defaults, so a tuning slider never wears the flash. It can
  name a target or single parameters and then leaves every other saved value
  alone ([configure requests](CONTROL_UDP.md#configure-requests)).
- A factory reset (`DEVICE_ACTION` `FACTORY_RESET`) erases the saved values
  of both domains.

## Conventions

- Parameter number `0x00` is reserved. `0xFF` is the wildcard of `GET`, `SAVE` and
  `RESET` entries and is not a parameter.
- **Target** is *global* (`0xFF`), *camera* (0–2) or *string* (`0xFE`, string
  form, global).
- **When** is *live* (can change during capture) or *stopped* (a change needs
  capture `STOPPED`, otherwise `INVALID_STATE`). Setting a *stopped*
  parameter to its current value is always allowed.
- **R/O** parameters answer `GET` only; `SET` gets `INVALID_PARAM`. They are
  not saved and wildcard `GET` includes them.
- Values are i32. The reply carries the value in effect; when the hardware
  rounds, the reply shows the rounded value.
- A parameter marked *provisional* keeps its number and meaning, but its range
  or default may still change after bench tests.

Cameras 0, 1 and 2 are DVP0, DVP1 and DVP2. DVP0 and DVP1 are the eye
cameras; DVP2 is the face camera.

## Capture domain (`CONFIGURE_CAPTURE`)

The AG32 validates and applies capture parameters. The C5 refuses `RAW_REG`
with `DENIED` unless `DEBUG_ENABLE` is 1, and handles `SAVE` itself.

### Global

| Param | Name | When | Range | Default | Meaning |
| ---: | --- | --- | --- | --- | --- |
| `0x01` | `XCLK_KHZ` | stopped | 10,000–28,000 | 24,615 | Camera clock request. The AG32 programs the PLL CLKOUT4 divider (640 MHz / N, rounded to the nearest N), so the reply gives the achieved clock, for example 24,615 for 24,615 (N = 26) and 23,704 for 24,000 (N = 27). PCLK is XCLK / 2 and must stay at or below the 14 MHz FPGA constraint, so a divider that would give more than 28 MHz is raised by one. One clock feeds all three cameras. Changing it reprograms the PLL, which runs SYSCLK from HSI for a moment. While `TURBO_ENABLE` is 1 the value is kept but not used. |
| `0x02` | `LED_PWM_HZ` | live | 20,000–100,000 | 20,000 | Frequency of the three IR LED PWM channels. The MT9284 datasheet allows 20 kHz to 1 MHz of PWM on its EN pin; the firmware caps it at 100 kHz to keep a fine duty resolution. |
| `0x03` | `LED_POLICY` | live | 0–2 | 1 | 0 = IR LEDs always off, 1 = on only while capture is `STARTING` or `RUNNING`, 2 = always on at their duty. |
| `0x04` | `TURBO_ENABLE` | stopped | 0–1 | 0 | Turbo mode. 1 runs XCLK at 640 MHz / 23 = 27,826 kHz (PCLK 13.9 MHz) whatever `XCLK_KHZ` says, and each camera with a `FPS_TARGET` reads only its ROI with blanking chosen for that rate ([`../../docs/CAMERA_TIMING.md`](../../docs/CAMERA_TIMING.md)). Cameras left at `FPS_TARGET` 0 keep their Standard rate. Turbo draws more power and sends more data. |

### Per camera

| Param | Name | When | Range | Default | Meaning |
| ---: | --- | --- | --- | --- | --- |
| `0x10` | `LED_DUTY` | live | 0–1,000 ‰ | 0 | Duty of this camera's IR channel: camera 0 → `PWM_E0`, camera 1 → `PWM_E1`, camera 2 → `PWM_F` (face string). The AG32 clamps it to a compile-time eye-safety limit, currently 500 ‰, and replies with the clamped value. |
| `0x11` | `FLIP_X` | live | 0–1 | 0 | Horizontal mirror. |
| `0x12` | `FLIP_Y` | live | 0–1 | 0 | Vertical flip. |
| `0x13` | `ROI_SCALE` | stopped | 0–1 | 0 | 0 = the sensor subsamples by 2 and the 224 × 224 output is cropped from 320 × 240 (wide view). 1 = no subsampling; the crop comes from 640 × 480 (about 2× zoom). |
| `0x14` | `ROI_X` | live | 0–96 at scale 0, 0–416 at scale 1 | centred: 48 or 208 | Left column of the crop window. Changing `ROI_SCALE` re-centres the window unless the same request also sets `ROI_X` and `ROI_Y`; the range check uses the scale in effect after the request. On a turbo camera it moves the sensor window instead of the crop; in `READOUT_MODE` 2 the window top follows `ROI_Y` only up to 12, rounded down to even. |
| `0x15` | `ROI_Y` | live | 0–16 at scale 0, 0–256 at scale 1 | centred: 8 or 128 | Top row of the crop window. |
| `0x16` | `AEC_ENABLE` | live | 0–1 | 1 | Automatic exposure and gain control. |
| `0x17` | `AEC_TARGET` | live | 0–255 | 72 | Target mean luma of the automatic exposure (`AEC_target_Y`, P0 `0xD3`). |
| `0x18` | `EXPOSURE_US` | live | 1–1,000,000 | 10,000 | Manual exposure time, used while `AEC_ENABLE` is 0. The reply and `GET` give the time rounded to whole rows (81 µs each at the default timing) and limited to the frame length. |
| `0x19` | `GAIN` | live | 16–63 (1/16 steps: 16 = 1×) | 20 | Global gain (P0 `0x50`, 2.4 fixed point). The automatic control adds its own pre and post gains on top while `AEC_ENABLE` is 1. |
| `0x1A` | `BRIGHTNESS` | live | −64 to 64 | 0 | Offset added to the output luma (`Luma_offset`, P0 `0xB5`). |
| `0x1B` | `CONTRAST` | live | 0–200 % | 100 | Luma contrast around mid grey (`luma_contrast`, P0 `0xB3`, 0x40 = 100 %). |
| `0x1C` | `SHARPNESS` | live | 0–15 | 3 | Edge enhancement level (`Edge1 effect`, P0 `0x77` bits 7–4); 0 is off. |
| `0x1D` | `DENOISE` | live | 0–7 | 1 | Noise filter strength (`DN_bilat_b_base`, P0 `0x62` = 8 × level). 0 switches the filter off (`Block_enable_1`, P0 `0x20` bit 2) and leaves the base alone: a base of 0 with the filter running fills the picture with noise. The effect of each level is still to be judged on images. |
| `0x1E` | `ANTI_BANDING` | live | 0, 50, 60 | 0 | Exposure steps of half a mains period that avoid flicker under 50 Hz or 60 Hz lighting; 0 restores the table's steps. Takes effect only with `AEC_ENABLE` 1. |
| `0x1F` | `VBLANK_ROWS` | stopped | 5–4,095 | 12 | Vertical blanking in rows. Raising it lowers the frame rate, for example to save bandwidth. The default gives 500-row frames, 24.6 fps at the default XCLK. The minimum keeps VB above the sensor's start and end rows (2 + 2). A turbo camera keeps the value but does not use it. |
| `0x20` | `HBLANK_PIXELS` | stopped | 84–4,095 | 306 | Horizontal blanking in pixel clocks. It sets the row time (blanking + 694 PCLKs, 1,000 by default), and with it the frame rate and the exposure step. The minimum is the sensor's shortest row with the stock analog pulses plus a small margin. Below about 100 the sensor image slowly drifts to white over minutes ([`../../docs/CAMERA_TIMING.md`](../../docs/CAMERA_TIMING.md)); the drift watchdog then lengthens the row. A turbo camera keeps the value but does not use it. |
| `0x21` | `TEST_PATTERN` | live | 0–1 | 0 | 1 = the sensor outputs its built-in test image instead of the scene (`Debug_mode2`, P0 `0x2E` bit 0). |
| `0x22` | `FPS_TARGET` | stopped | 0, 30–200 | 0 | Frame rate in turbo mode. 0 = Standard (the full-array readout of `HBLANK_PIXELS` and `VBLANK_ROWS`). 30–60 is allowed always, 61–200 only with `FPS_UNLOCK` 1 in effect after the request, else `INVALID_PARAM`. Without `TURBO_ENABLE` it is kept but not used. A target the camera cannot reach runs at its maximum; `FRAME_RATE` gives the rate in effect. |
| `0x23` | `FPS_UNLOCK` | stopped | 0–1 | 0 | Allows `FPS_TARGET` above 60, and lets the camera use shortened analog pulses for targets the stock pulses cannot reach. Above 60 fps frames may be corrupted or dropped and Wi-Fi may not keep up. |
| `0x30` | `RAW_REG` | live | see below | — | Debug access to one sensor register. |
| `0x40` | `ACTUAL_EXPOSURE_US` | R/O | — | — | Exposure time in effect, including the automatic control's choice. |
| `0x41` | `ACTUAL_GAIN` | R/O | — | — | Gain in effect, in 1/16 steps: global gain × AEC pre gain × AEC post gain. |
| `0x42` | `CHIP_ID` | R/O | — | — | Sensor chip ID read at the last probe (`0x9B` for the GC0308), −1 if the sensor did not answer. |
| `0x43` | `FRAME_RATE` | R/O | — | — | Frame rate in effect, in 1/100 fps, from the sensor timing (Standard cameras too). |
| `0x44` | `FRAME_RATE_MAX` | R/O | — | — | Highest frame rate in 1/100 fps that the camera's scale reaches in turbo mode with its current `FPS_UNLOCK` (a locked camera's target still stops at 60). |
| `0x45` | `READOUT_MODE` | R/O | — | — | 0 full array (Standard), 1 window (turbo), 2 window with even-row skipping (turbo Wide above about 48 fps). |

`RAW_REG` packs a register access into the value: bit 16 is the register
page, bits 15–8 the register address and bits 7–0 the value. `SET` writes the
value; `GET` reads the register named by bits 16–8 (bits 7–0 of the request
are ignored) and returns it in bits 7–0. `RAW_REG` writes bypass the
parameter model: they are not saved, a later `SET` of a parameter that uses
the same register overwrites them, and wildcard `GET` and `RESET` skip
`RAW_REG`. It needs `DEBUG_ENABLE`.

## Device domain (`CONFIGURE_DEVICE`)

The C5 handles device parameters alone. All are global except the string.

| Param | Name | Target | Range | Default | Meaning |
| ---: | --- | --- | --- | --- | --- |
| `0x01` | `DATA_ENCRYPTION` | global | 0–2 | 1 | Data record encryption policy: 0 off, 1 the PC may ask for it, 2 always. See [Data encryption](CONTROL_UDP.md#data-encryption). Lowering it with `SET` needs `CONFIRM` and affects only later connections. `RESET` never lowers it: it keeps the current value when the default is lower. |
| `0x02` | `LOG_FORWARD` | global | bitmask 0–3 | 0 | Sources sent to the PC as `LOG`: bit 0 C5, bit 1 AG32. |
| `0x03` | `LOG_LEVEL_C5` | global | 0–3 | 2 | Lowest C5 level kept: 0 error, 1 warning, 2 info, 3 debug. Applies to the console, the log ring and `LOG`. |
| `0x04` | `LOG_LEVEL_AG32` | global | 0–3 | 2 | Lowest AG32 level kept; the C5 sends it to the AG32 with `SET_LOG_LEVEL`. |
| `0x05` | `DISCOVERY_ENABLE` | global | 0–1 | 1 | Broadcast `DISCOVERY` while no PC is connected. With 0 a PC finds the C5 only by `PROBE`. |
| `0x06` | `WIFI_TX_POWER` | global | 2–19 dBm | 18 | Maximum station transmit power: at most 19 dBm when `WIFI_BAND` is 2.4 GHz only, and 18 dBm otherwise. A higher value within the range, or a band change that puts the value above the limit, is lowered to the limit. The driver rounds it; the reply gives the value in effect, and after a band change a `GET` does. |
| `0x07` | `WIFI_BAND` | global | 0–2 | 0 | Station band: 0 5 GHz only, 1 2.4 GHz only, 2 both (5 GHz preferred). The C5 replies first and then reconnects, so the PC sees the connection drop and reconnects with `PROBE`. Without an address on the new band within 30 s, the C5 returns to the previous band, so the network stays reachable when it does not exist on the new one; a `GET` after reconnecting shows the band in effect. |
| `0x08` | `STATUS_LED_BRIGHTNESS` | global | 0–255 | 32 | Brightness of the status LED in its idle and streaming states. |
| `0x09` | `STATUS_LED_CAPTURE_OFF` | global | 0–1 | 0 | 1 = the status LED is dark while capture is `RUNNING`, so it does not light the scene. Booting, connecting, update, setup mode and failsafe indications ignore this setting and the brightness. |
| `0x0A` | `DEBUG_ENABLE` | global | 0–1 | 0 | Allows `RAW_REG` and `DEVICE_ACTION` `TEST_FAULT`. |
| `0x20` | `DEVICE_NAME` | string | 1–32 UTF-8 bytes | `LunaTrack-XXXX` | Name in `DISCOVERY`; `XXXX` is the last two `device_id` bytes in hexadecimal. |
| `0x7F` | `CONFIRM` | global | `0x4D524643` | — | Confirmation entry, not a setting. It must appear in a `SET` that lowers `DATA_ENCRYPTION`; it is ignored otherwise, also with another value, and is not echoed. |

Wi-Fi credentials and the device key are deliberately absent: control is not
encrypted, so they are changed only on the setup page or with the
provisioning tool. The STA band is in both places.

## Examples

Set camera 2 to manual exposure of 8 ms with gain 2×, as a
`CONFIGURE_CAPTURE` body after `conn_id`:

```
01 03                      op SET, 3 entries
16 02 00 00 00 00          AEC_ENABLE    camera 2 = 0
18 02 40 1F 00 00          EXPOSURE_US   camera 2 = 8000
19 02 20 00 00 00          GAIN          camera 2 = 32
```

Read everything of camera 0: `00 01 FF 00 00 00 00 00`.

Make the settings of camera 2 and the window of camera 1 boot defaults, leaving
everything else as saved: `02 02 FF 02 00 00 00 00 14 01 00 00 00 00` (`ROI_X`
also persists `ROI_SCALE` and `ROI_Y` of camera 1).

Require encryption from now on and save only that, as two `CONFIGURE_DEVICE`
requests: `01 01 01 FF 02 00 00 00` (raising needs no confirmation), then
`02 01 01 FF 00 00 00 00`.
