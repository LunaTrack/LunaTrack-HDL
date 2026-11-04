# Production firmware plan: specification and milestones

**Status (2026-11-02):** M1 to M9 are done and merged to main in all three
repositories, so no firmware milestone is open. Of the open issues after M6,
only the PC UI (issue 5) is left. Part A below is the summary; the normative texts are `protocol/v2/CONTROL_UDP.md`,
`protocol/v2/CONFIG_PARAMS.md`, `protocol/v2/DATA_RECORD.md`,
`protocol/uart/CONTROL_UART.md`, `docs/FIRMWARE_UPDATE.md` and, in the C5
repository, `docs/SUPERVISOR.md`. Where they differ from this plan, they win.

## Context

Board bring-up passed stages 0–7. When this plan was written, the production
firmware still had the gaps below; the milestones closed them.

- The AG32 ran with the transport disabled.
- The C5 `main/` was only a skeleton.
- `CONFIGURE_CAPTURE` returned NACK.
- Several features the product needs were unspecified: camera tuning, generic device configuration, wireless update of both chips, a setup mode with fault fallback, optional encryption of camera data, and access to AG32 logs.

This plan settles those specifications first, then implements them in milestones across the three repos.

Decisions already made:
- PC control v2 is **amended in place**. Nothing deployed spoke it at the time; only the PC crate and simulator did.
- Camera data uses **AES-128-CTR** (confidentiality only, size unchanged).
- The setup SoftAP uses **WPA2 with the device key as the password**. The device key is a random word passphrase.

Hardware facts that shape the design (netlist and bring-up doc):
- The C5 reaches the AG32 debug port through SWDIO on GPIO0, SWCLK on GPIO1 and nRST on GPIO9.
- BOOT0 and BOOT1 are jumper-only, so SWD is the only path the C5 can use to program the AG32.
- The AG32 debug port is a RISC-V Debug Module behind an ARM ADI SWJ-DP (`agrv2k.cfg`: `riscv -dap`, sysbus/progbuf memory access).
- AG32 flash is 1 MB, with 256 B pages and 4 KB sectors. The program sits at `0x80000000`; the bitstream sits in the last 100 KB, or the last 48 KB when compressed.
- The status LED is D2, an SK6812 on C5 GPIO25 behind a level shifter.
- The IR LEDs are driven by the AG32:

  | AG32 pin | Signal | Camera |
  |---|---|---|
  | 16 | `PWM_F` | face (DVP2) |
  | 17 | `PWM_E0` | DVP0 |
  | 18 | `PWM_E1` | DVP1 |

  M2b mapped the three pins in `board.ve`.
- XCLK is one PLL output shared by all three cameras through a buffer, so it is a global setting. Changing it rewrites the PLL and briefly moves SYSCLK onto HSI.
- The AG32 log goes only to UART0 on J1, not to the C5. The C5 can see AG32 logs only over UART1.
- The C5 module is an ESP32-C5-WROOM-1U. Its flash size was unknown at first; all boards are N16R8, with 16 MB (A5).
- The C5 BOOT button SW3 is on GPIO28 and can be read as an input after boot.

## Part A — Specifications (written as docs before any code)

### A1. Configuration model

There is one parameter model and two commands.

**Encoding.** Every configure request body after `conn_id` is:

- `op` (u8): `0` GET, `1` SET (apply now, volatile), `2` SAVE (persist the current values as boot defaults), `3` RESET (restore the factory defaults).
- A list of entries, each 6 bytes: `param` (u8), `target` (u8), `value` (i32 LE).
  - `target` is a camera index 0–2 for per-camera parameters, or `0xFF` for a global parameter.
  - A GET with no entries means "all".

The ACK echoes the entries with their **applied** values. For example, the achieved XCLK comes back after rounding. Unknown param, a bad target or an out-of-range value gets `NACK INVALID_PARAM` naming the first bad entry. A structural parameter changed while capture is not STOPPED gets `NACK INVALID_STATE`; the PC stops, sets, then restarts.

**Ownership and persistence.**
- The C5 owns all configuration, in NVS. The AG32 is stateless and boots with compiled defaults.
- On every AG32 boot (a new `boot_id` in HELLO) the C5 pushes the saved capture profile before it allows START.
- SET never writes flash, so a tuning slider doesn't wear NVS. SAVE writes flash.

**`CONFIGURE_CAPTURE` (0x03)** is forwarded to the AG32 and applied over SCCB or by timers. The table lists logical parameters; the GC0308 register mapping is worked out from the datasheet during M2.

| Param | Target | Live? | Meaning |
|---|---|---|---|
| `XCLK_KHZ` | global | stopped | Requested XCLK. The reply gives the achieved value (320 MHz / N). Limited so PCLK = XCLK/2 ≤ 14 MHz. |
| `LED_PWM_HZ` | global | live | IR PWM frequency, within the MT9284 EN-dimming range. |
| `LED_POLICY` | global | live | 0 off, 1 on only while capturing (default), 2 always. |
| `LED_DUTY` | cam | live | 0–1000 ‰ on that camera's IR channel (cam0→E0, cam1→E1, cam2→F). Clamped by a compile-time eye-safety cap. |
| `FLIP_X`, `FLIP_Y` | cam | live | Mirror and flip. |
| `ROI_SCALE` | cam | stopped | 0 = 1/2 subsample (the 224×224 crop comes from 320×240), 1 = full resolution (the crop comes from 640×480, about 2× zoom). |
| `ROI_X`, `ROI_Y` | cam | live | Crop origin, range-checked against the scale. The output stays 224×224, as the FPGA requires. |
| `AEC_ENABLE` | cam | live | Auto exposure on or off. |
| `AEC_TARGET` | cam | live | Target mean luma for AEC. |
| `EXPOSURE_US` | cam | live | Manual exposure, used while AEC is off. The reply gives the value rounded to whole rows. |
| `GAIN` | cam | live | Manual global gain while AEC is off, or the AGC ceiling while it is on. |
| `BRIGHTNESS`, `CONTRAST`, `SHARPNESS` | cam | live | Y offset, contrast, and edge-enhancement level. |
| `DENOISE` | cam | live | Noise-filter level. |
| `ANTI_BANDING` | cam | live | 0 off, 50 Hz, 60 Hz. |
| `VBLANK_ROWS` | cam | stopped | Vertical blanking: the frame-rate limiter, to save bandwidth. |
| `HBLANK_PIXELS` | cam | stopped | Horizontal blanking: row time, and with it the frame rate and the exposure step. The AG32 refuses values that would break the dvp.sv timing. |
| `TEST_PATTERN` | cam | live | Sensor test image, for diagnostics. |
| `RAW_REG` | cam | live | Debug escape hatch: value = page<<16 \| reg<<8 \| val. GET reads the register. Refused unless the device setting `DEBUG_ENABLE` = 1. |

Live parameters are applied on the AG32 one SCCB transaction per main-loop pass. The SCCB driver is polled at 100 kHz, and the ring gives only about 60 ms of slack per stream, so a long SCCB burst would stall the transport worker.

**`CONFIGURE_DEVICE` (new 0x07)** is handled by the C5 alone, using the same encoding.

| Param | Meaning |
|---|---|
| `DATA_ENCRYPTION` | 0 off, 1 the PC may request it, 2 required. |
| `LOG_FORWARD` | Bitmask: C5 logs, AG32 logs, to the PC LOG stream. |
| `LOG_LEVEL_C5`, `LOG_LEVEL_AG32` | Error, warn, info, debug. The AG32 level is pushed over UART. |
| `DISCOVERY_ENABLE` | Whether the C5 broadcasts DISCOVERY. |
| `WIFI_TX_POWER` | In dBm. |
| `WIFI_BAND` | STA band: 0 5 GHz only (default, as in bring-up), 1 2.4 GHz only, 2 both (prefer 5 GHz). Takes effect at the next reconnect; the C5 replies first, then reconnects. Also on the setup page. |
| `STATUS_LED_BRIGHTNESS` | 0–255 for D2. |
| `STATUS_LED_CAPTURE_OFF` | 1 = D2 is off while capture is RUNNING, so it can't light the scene. Applies only to the idle and streaming colours; booting, STA connecting, updating, setup mode and failsafe always show at full brightness. |
| `DEBUG_ENABLE` | Allows `RAW_REG`. |
| `DEVICE_NAME` | Not an i32; it goes in its own string entry form (`param`, `0xFE`, len, bytes). |

**Authentication of `DATA_ENCRYPTION`** and every other setting:
- Every session request, `CONFIGURE_DEVICE` included, already carries the HMAC trailer keyed with `conn_key`. The C5 drops it unless it comes from the connected, paired PC. Without the device key or a session key, nobody can send one.
- **Downgrade protection:**
  - Lowering the policy (required → allowed or off) affects only **new** connections. The running connection stays encrypted.
  - Lowering it also needs a confirm value in the same request, as `FACTORY_RESET` does.
  - The C5 logs it and sends an `EVENT`.
  - The handshake's `data_flags` byte is inside the authenticated accepted response, so an attacker can't strip it in transit.
  - The PC stores "encryption required" per paired device and refuses a connection that comes up unencrypted. A downgrade then has to be made on purpose on the PC as well.

Wi-Fi credentials and the device key are **never** settable over PC control, because control is not encrypted. They change only on the setup page or with the provisioning tool.

### A2. PC control v2 amendments (`protocol/v2/CONTROL_UDP.md`)

- **Body limit** goes from 96 to 256 bytes. The C5 response cache holds the last 16 responses for 10 s.
- **New request types**, each answered with ACK carrying result bytes unless noted:

  | Type | Name | Purpose |
  |---|---|---|
  | `0x07` | `CONFIGURE_DEVICE` | Device settings (A1). |
  | `0x08` | `DEVICE_INFO` | Device id, name, versions (C5 app, AG32 firmware and git hash, bitstream SHA-256 prefix, UART protocol version), uptime, boot reason, last fault record. |
  | `0x09` | `DEVICE_ACTION` | Subcommands: `REBOOT`, `REBOOT_AG32`, `ENTER_SETUP`, `FACTORY_RESET` (needs a confirm value), `LIST_SESSIONS`, `REVOKE_SESSION` (by id, or all but the current one). |
  | `0x0A` | `UPDATE_BEGIN` | Image size, SHA-256 and version string. The reply gives a TCP port and a 16-byte update token. |
  | `0x0B` | `UPDATE_STATUS` | State, bytes received and the result. |

- **`STATUS` layout specified:**
  - capture state and epoch
  - C5 counters: records forwarded, dropped and retried
  - AG32 counters from `TransportStatus`
  - per-camera status: present, configured, faulted
  - Wi-Fi RSSI, channel and PHY
  - heap minimum
- **New unsolicited C5 → PC messages**, signed with the message trailer and sent to the PC control endpoint:
  - `0x83 LOG`: seq u32, source (C5 or AG32), level, timestamp in ms, text. Best effort, not retransmitted.
  - `0x84 EVENT`: AG32 rebooted, capture fault, camera fault, config changed, update progress.
  - Their txid comes from a C5 counter that runs per connection; the PC accepts only increasing values.
- **Encryption negotiation:**
  - The HANDSHAKE request flag bit 3 is `ENCRYPT_DATA`.
  - The accepted response gains a `data_flags` byte. The C5 turns encryption on when the PC asks and the policy allows it, or forces it when the policy says required. The PC must refuse the connection if it can't decrypt.
- **New reason codes:** 9 `INVALID_STATE`, 10 `INVALID_PARAM`, 11 `DENIED` (debug off, setup-only setting), 12 `UPDATE_ACTIVE`.
- **Device key rule** (it doubles as the WPA2 password): UTF-8, 16 to 63 bytes, at least 100 bits of entropy. The provisioning tool generates 8 words from the EFF large wordlist (7,776 words) in CamelCase and redraws until the result is 63 bytes or less, which gives about 103 bits.
- The golden vectors and `tests/proto/test_control_v2.js` are updated, and so is the PC repo's `spec/v2` copy.

### A3. Data record encryption (`protocol/v2/DATA_RECORD.md`)

- Flag bit 0 at header offset 6, `ENCRYPTED`, is set by the C5. The other bits stay zero.
- When the flag is set, bytes 14..1417 (the CRC and the payload) are AES-128-CTR encrypted. The record stays 1,418 bytes.
- `data_key = HMAC(conn_key, "FV2DK")[:16]`.
- The counter block is: stream_id (1), epoch (2 LE), sequence (4 LE), 5 zero bytes, block index (4 BE, starting at 0).
- A key is used for one connection only. The C5 ends the connection before the epoch would repeat inside it.
- The CRC is computed by the AG32 with the flags at zero. The PC decrypts, clears bit 0, then checks the CRC.
- Documented limitation: there is no authenticity, because CTR plus a linear CRC can be forged.
- On the C5, the payload is encrypted in place in the netbuf just before `netconn_sendto`. The buffer is DMA-capable internal RAM, and mbedtls uses the hardware AES.

### A4. UART control v2, C5 ↔ AG32 (new `protocol/uart/CONTROL_UART.md`)

This moves the UART section out of the transport doc.

- The framing stays COBS plus CRC-16, with version byte `2`.
- Max payload goes from 48 to 240 bytes.
- **`HELLO` reply** gives the protocol version, firmware version and git hash, bitstream SHA-256 prefix, a random `boot_id` (u32), reset cause, the achieved XCLK, and per-camera probe results (chip ID, SCCB status).
- **`CONFIGURE_CAPTURE`** carries the A1 entries. The reply gives the applied values.
- **New `SET_LOG_LEVEL`.**
- **Unsolicited AG32 → C5 frames** (txid 0):
  - `LOG` (0x83): seq, level, ms timestamp, text.
  - `EVENT` (0x84): fault, camera state, overflow.
- The C5 link becomes asynchronous: a reader task demultiplexes replies from LOG and EVENT frames. It no longer flushes the input before each exchange. Replies have priority over LOG on the AG32 TX side.
- **AG32 logger:** a nonblocking ring of about 2 KB, drop-oldest, with a dropped-line counter. It drains over UART1 when idle and can mirror to UART0 in debug builds. Blocking `printf` leaves the production loop.

### A5. Firmware update (new `docs/FIRMWARE_UPDATE.md`)

**One image.** The C5 app image **embeds** the AG32 MCU binary and the bitstream, along with their SHA-256 and version. The C5 and AG32 versions are therefore always paired, and no extra staging partition is needed. The AG32 images are about 100–250 KB together.

**Partitions** (16 MB, all boards are N16R8): nvs, otadata, phy, `ota_0` and `ota_1` (about 1.9 MB each) in the first 4 MB, then `diag` and `logs` for the diagnostic logs (M7), and nvs_keys if NVS encryption is wanted later. Bootloader app rollback is enabled.

**Transfer:**
1. The PC sends the authenticated `UPDATE_BEGIN` with the size and SHA-256.
2. The PC opens TCP to the given port, sends the token, then the image.
3. The C5 streams it into the inactive OTA slot with `esp_ota_write`.
4. The C5 checks the SHA-256 against the authenticated value and the ESP image header, sets the boot partition, reports through `UPDATE_STATUS` and `EVENT`, and reboots.

The setup page accepts the same image by HTTP upload.

**Boot after an update, and on every boot:**
1. Reset the AG32 with nRST, then send HELLO.
2. If the AG32 doesn't answer, or its firmware or bitstream hash differs from the embedded one, program it over SWD. Then reset it, HELLO again, and verify the hashes.
3. Mark the new C5 app valid only after the AG32 matches and a 60 s healthy run. Otherwise, rollback or setup mode applies (A6).

A power loss during AG32 programming heals on the next boot, because the C5 still holds the image.

**SWD programmer** (a C5 component):
- Bit-banged SWD at 1–4 MHz on GPIO0 and GPIO1. The pins are high-impedance whenever idle, so an external probe can still attach.
- ADIv5 DP/AP access, then the RISC-V Debug Module: halt, then system-bus memory access.
- Flashing uses a small **RAM flash loader**: an AG32 PlatformIO env built in the hdl repo, embedded in the C5 image.
  1. The C5 writes the loader into AG32 SRAM.
  2. The C5 starts it.
  3. The loader erases and programs from an SRAM buffer through the SDK flash API.
  4. The C5 sets a mailbox and polls it.
  5. The C5 verifies by CRC readback.
- The loader avoids reverse-engineering the vendor OpenOCD `agrv` flash driver.
- Write the same regions that `pio -t logic` and `pio -t upload` write, and **never the option bytes**. The exact logic address and header come from reading the vendor `oo` and builder scripts in M5.

### A6. Supervisor, fault policy, setup mode (C5 repo, `docs/SUPERVISOR.md`)

**Boot path:**
- An RTC_NOINIT boot counter counts boots that never reached "healthy" (60 s in RUN). 3 in a row means SETUP (crash loop).
- No Wi-Fi credentials in NVS means SETUP.
- Then the AG32 bring-up (A5), the capture-profile push, the Wi-Fi STA, and RUN.

**Unrecoverable faults that send the C5 to SETUP**, with the cause persisted in NVS:

| Fault | Condition |
|---|---|
| Crash loop | 3 boots without reaching healthy. |
| STA failure | No IP within 120 s with stored credentials, or 3 × AUTH_FAIL. |
| AG32 unreachable | No HELLO after 3 resets and a re-flash. |
| AG32 programming failed | SWD programming fails twice. |
| Camera fault | No camera ready (chip ID missing or SCCB failing on every camera) after 3 AG32 resets. One or two bad cameras are not a fault: since the camera mask (M7) the AG32 leaves them out of capture and the C5 only warns. The FPGA lifecycle once needed all three cameras to arm, which is why any bad camera used to count. |
| Capture fault loop | 5 AG32 FAULTs within 60 s, or START never acknowledged 3 times. |

Single panics, Wi-Fi drops, one-off FAULTs and PC loss stay recoverable: restart the AG32 or reconnect.

**SETUP mode:**
- SoftAP on 2.4 GHz for phone compatibility. SSID `<device name>-Setup`, `LunaTrack-XXXX-Setup` with no stored name (from the device_id), WPA2 with the device key as the password. Captive-portal DNS, and an HTTP server at 192.168.4.1 serving an embedded, gzipped HTML page plus a JSON API.
- **Pages:** status and fault cause, versions, boot history; Wi-Fi (scan list of both bands, SSID and password, STA band, test connect); device (name, show or regenerate the key — regenerating revokes every session and changes the AP password); logs (C5 and AG32 ring, polled); firmware upload; reboot to normal; factory reset.
- **Entry:** a fault, no credentials, the `DEVICE_ACTION ENTER_SETUP` command, or SW3 (GPIO28) held 3 s.
- **Timeout:** if the cause was transient (STA failure with stored credentials, or an AG32 or camera fault) and no client has joined for 10 min, reboot and try normal mode again.
- **Failsafe:** if the SoftAP or the HTTP server fails to start, show a red blink code on D2 (N blinks = cause class, repeating), keep logging to the console, and stay there.

**Status LED** (D2, RMT `led_strip`; GPIO25 straps only the unused SDIO edge mode, so it is safe to drive):

| State | Colour |
|---|---|
| Booting | white |
| STA connecting | blue blink |
| Idle, no PC | dim green |
| Streaming | green |
| Updating | purple |
| Setup mode | amber pulse |
| Failsafe | red blink code |

`STATUS_LED_BRIGHTNESS` scales the idle and streaming colours only, and `STATUS_LED_CAPTURE_OFF` blanks them while capture is RUNNING. The other states ignore both settings.

**Device key provisioning:**
- `tools/provision.py` in the C5 repo generates the word key and optional Wi-Fi credentials, builds an NVS partition image with `nvs_partition_gen`, flashes it, and prints the key once for a label.
- If the key is missing, the C5 generates one on-device from an embedded wordlist and prints it on the console.
- `secrets.hpp` stops holding production credentials. It can remain only as an optional dev seed for the provisioning tool, and stays git-ignored.

## Part B — Implementation milestones

Each milestone ends with a build, a bench test, and a report of what needs flashing.

| # | Repo / branch | Work |
|---|---|---|
| M1 | hdl `feature/production-spec` | **Done** (2026-10-25). Write A1–A6 docs; amend CONTROL_UDP v2 and DATA_RECORD; add `protocol/uart/CONTROL_UART.md`; update golden vectors and the JS tests; mark stale text in `AG32_ESP32C5_TRANSPORT.md`. **User review before code.** |
| M2 | hdl `feature/production-firmware` | **Done** (2026-10-25). Move SCCB, TCA9546A and GC0308 from `src/hw_test` into a production `src/camera/` with the parameter API (hw_test reuses it). UART control v2 in `ControlChannel` (HELLO info, CONFIGURE, LOG and EVENT, bigger buffers). Ring logger. Version and bitstream-hash embedding. Enable `TransportService` in `src/app/application.cpp`. Extend the host tests in `scripts/test/test_mcu_transport.sh`. |
| M2b | hdl, same branch | **Done** (2026-10-25). IR PWM: map pins 16–18 to GPTIMER channels in `board.ve`, then run `prepare_logic.sh`, `map_logic.sh` and the batch fit `fit_batch.sh` to find the best image, and inspect its `fmax.rpt` (AGENTS.md). Then promote the new `board.bin` and add a PWM driver honouring `LED_POLICY` and the duty cap. |
| M3 | c5 `feature/production-firmware` | **Done** (2026-10-25). Read the flash size with `esptool flash_id` and set the partition table. Add components: `config_store` (NVS), `ag32_link` (async UART v2, replaces `ControlLink::exchange`), `control_server` (v2 handshake, sessions, HMAC, replay window, response cache, CONFIGURE and STATUS forwarding), forwarder AES-CTR, `log_ring` (an `esp_log_set_vprintf` hook plus AG32 lines), LOG and EVENT to the PC, `status_led`, and the supervisor RUN path. `wifi_link` reads its credentials from NVS. |
| M4 | c5, same branch | **Done** (2026-10-25). Supervisor fault escalation, `setup_portal` (SoftAP, DNS, HTTP, HTML, JSON), failsafe blink code, SW3 entry, `tools/provision.py`, and the on-device key generator. |
| M4b | c5, done | **Done:** the page is `http://lunatrack.local/` (mDNS plus the captive DNS), connectivity probes get a redirect with a body, and DHCP option 114 is no longer offered. The automatic portal sheet stays a won't-fix: a Samsung phone receives the redirect but shows no sheet. Original scope: Captive portal polish for the setup access point, which stays WPA2 with the device key and adds no second sign-in: the page should open by itself once a phone has joined. The M4 baseline already has the DNS answering every name, the DHCP captive-portal URI (RFC 8910) and the 302 redirect for unknown paths. Left to do: answer the Android, Apple and Windows connectivity probes (`/generate_204`, `/hotspot-detect.html`, `/connecttest.txt` and similar) so that each OS reliably shows its portal sheet, and verify that on real phones. Also serve the page under a readable name (for example `http://setup.facial-v2/`) in the DNS answers, the redirect target and the DHCP URI, instead of `192.168.4.1`. |
| M5 | hdl and c5 | **Done** (2026-10-27): bench-passed, see `FIRMWARE_UPDATE.md`; the update self-test replaces the 60 s healthy-run confirmation. AG32 RAM flash loader env (hdl). C5 `swd_programmer`, the embedded AG32 images via the CMake `EMBED_FILES`, the boot-time version pairing, the OTA TCP receiver, and app rollback. |
| M6 | pc `feature/control-v2-amendment` | **Done** (2026-10-27), bench-checked against the C5 (see Open issues after M6): the protocol crate, the client and the simulator follow the amended v2 (typed configure, device info and actions, update, `LOG`/`EVENT`, record encryption, which the client asks for by default). UI for the new requests is a later PC milestone. `tools/fv2ctl.py` in the C5 repo remains the bench tool. |
| M7 | hdl, c5, pc | **Done** (2026-10-31), bench-passed: a 10 min stream on cameras 0 and 2 with a stored recording pushed, against one without, both at about 450 records/s and 5.1 Mbps with `CONFIG_SPIRAM` on, 0 lost and no dropped, retry, READY-low or UART link-error count. No M3 throughput figures were written down, so these are the reference. The pushed recording was 19.7 KB, not 1 MB: the C5 build compiles out debug lines (`CONFIG_LOG_MAXIMUM_LEVEL` is info), so `log_level_c5=3` adds nothing. Also in M7: the camera mask (a dead camera is left out of capture) and the PC leaving it out of stall detection. Diagnostic logs ([`DIAGNOSTIC_LOGS.md`](DIAGNOSTIC_LOGS.md), the second `CONTROL_UDP.md` amendment): `LOG` parts for lines up to 512 bytes; the boot log in PSRAM (enable `CONFIG_SPIRAM`, two noinit slots); the 16 MB flash setting and the `diag` and `logs` partitions; the one-shot flash recording; the fault history with the panic hook; `LOG_DATA` push on connection with pacing, `LOG_READ`, the log actions and the `DEVICE_INFO` fields; the setup page export. PC: the protocol crate and client (joining parts, receiving and saving areas). AG32: the `...` marker for cut lines. |
| M8 | hdl, c5, pc | **Done** (2026-11-01), bench-passed. Connection lifecycle, the third `CONTROL_UDP.md` amendment: `DISCONNECT` (`0x0D`) ends a connection at once, a held device refuses another PC's handshake with `IN_USE` (13, naming the holder only to a PC whose proof verified) unless it sets the `TAKEOVER` flag, the same session reclaims its own connection without the flag, no takeover during an update (`UPDATE_ACTIVE`), and `EVENT` `CONNECTION_ENDING` tells the ended PC why (taken over, restart, rekey, idle, replaced by the same session elsewhere). A restarting action keeps the connection until the restart. The C5 `control_server` and `fv2ctl.py`, and the PC protocol crate, client, simulator, Tauri `connect(takeover)` and UI (take-over confirmation, "taken over by" notice) implement it. |
| M9 | hdl, c5, pc | **Done** (2026-11-02), bench-passed. `SAVE` names what it persists, the fourth `CONTROL_UDP.md` amendment: a target or single parameters, with the other saved values kept, and the ROI parameters always together. `fv2ctl.py` and the PC simulator implement it; the PC UI uses it from its milestone U2. |
| M10 | hdl, c5, pc | **Implemented** (2026-11-04) on `feature/session-names`, not yet bench-tested. Stored sessions keep the `pc_name` of their last handshake, the fifth `CONTROL_UDP.md` amendment: `LIST_SESSIONS` reports the name and answers in pages, since eight full names do not fit one response. Sessions stored before this keep working and show no name until their next handshake. |

Reuse: `components/udp_forwarder` (`send_discovery`, zero-copy `forward`), `components/spi_receiver` (`RecordSink`), `components/ag32_control/control_codec.*` (COBS/CRC, bumped to v2), `test_apps/hw_test/main/stream_server.cpp` (DISCOVERY timing pattern), AG32 `src/hw_test/gc0308.cpp` and `sccb_bus.cpp`, `src/clock/xclk_controller.cpp`, and `transport/control/control_channel.cpp` (dedupe and deferred replies).

## Open issues after M6

Found on 2026-10-27 when the PC app first ran against the C5. None blocked M6.
Issues 1 to 4 are closed; issue 5 is open.

1. **Long log lines are cut at 200 bytes.** Done in M7: a `LOG` line of
   up to 512 bytes goes out in parts of up to 242 bytes, and the PC joins
   them. AG32 lines stay within one 233-byte UART frame and show a cut with
   `...`.
2. **Persistent boot and warning logs.** Done in M7
   ([`DIAGNOSTIC_LOGS.md`](DIAGNOSTIC_LOGS.md)): every line stays in PSRAM for
   this boot and the previous one, flash is written only for faults and for a
   one-shot recording of a boot the user arms, and the C5 pushes undelivered
   stored logs to the PC on connection at a pace that leaves the camera
   stream alone.
3. **Visible banding in the decoded images.** Banding from quantization is
   too visible. Options, possibly combined: a smaller quantization step
   (`NEAR` in `logic/rtl/common.sv`, currently 3; it costs bandwidth), a
   non-linear quantizer (finer steps near zero residual), and a deband or
   dither filter on the PC after decoding. Any change of the quantizer
   changes the shared codec in `docs/SHARED_IMAGE_CODEC.md`, the RTL, the
   C++ reference model and the PC `codec` crate together. Measure the
   bandwidth cost on the bench before choosing.

   Chosen on 2026-10-31 (branch `feature/less-banding-quant` in the hdl and
   PC repositories): the non-uniform `nu3357` quantizer with Rice K=0. Residual
   magnitudes 0-1, 2-4 and 5-9 get their own bins (errors at most 1, 1 and 2),
   then the 7-wide step resumes, so the maximum error stays 3 and the RTL keeps
   its seven candidates and four stages. On the sweep videos (seed 1) it
   needs 1.924 bpp, against 2.184 bpp for the old uniform quantizer with K=1.
   The specification is in `docs/SHARED_IMAGE_CODEC.md`; the golden vectors
   are `testdata/codec_golden_vectors.json`. Accepted on the bench on
   2026-10-31: banding is almost invisible and capture runs normally. No
   deband filter on the PC for now; it is added only if banding is found to
   hurt tracking.
4. **The PC restarts the epoch every second while one camera sends nothing.**
   The PC stall detector treated the silent DVP1 stream (its camera module is
   dead) as a stall and sent `RESTART_CAPTURE`. Done on 2026-10-30, after the
   camera mask let the AG32 capture without that camera: the PC leaves a
   stream out of its loss monitor when `EVENT` `CAMERA_FAULT` names the camera
   or the `STATUS` camera byte has the fault bit or lacks the configured bit,
   and logs one warning per camera. It reads `STATUS` when it connects, before
   every start and restart, and before a loss-driven restart, so a lost event
   costs nothing; an AG32 reboot makes it forget the cameras. A UI warning is
   left to the UI milestone.
5. **The PC app needs UI for the M6 backend:** a setting to turn data
   encryption off, camera configuration, device settings, device info,
   sessions, and firmware update, plus the warning for a camera left out of
   capture (issue 4). This is the PC plan's open UI item.

## Verification

- **M1:** `node tests/proto/test_control_v2.js` passes on the new vectors, and the PC crate's vector test passes once M6 lands.
- **M2:** MCU host tests (UART v2 codec, CONFIGURE, LOG drain priority) and the debug and release builds. On the bench, the C5 hw-test or `fv2ctl` sends HELLO, CONFIGURE and START, and the stage-7 receiver still decodes frames. A flip or exposure change shows in the decoded images (the user checks them visually). AG32 needs flashing.
- **M2b:** `fmax.rpt` meets SYSCLK ≥ 160 MHz and every PCLK ≥ 14 MHz; PWM duty measured on pins 16–18 with the multimeter (average voltage); the face string checked with a phone camera.
- **M3:**
  - Pair and session with `fv2ctl`, using the HMAC vectors.
  - A 10 min stream, encrypted and plain, with 0 lost.
  - Compare the C5 CPU load and throughput with and without AES.
  - LOG lines from both chips arrive at the PC.
  - C5 needs flashing, plus the NVS provisioning image.
- **M4:** force each fault (wrong Wi-Fi password, AG32 held in reset, a camera unplugged, a crash loop with a test panic) and confirm SETUP with the right cause. Join the AP with the device key, change the Wi-Fi settings, and return to RUN. Make the SoftAP fail on purpose and see the blink code.
- **M5:**
  - OTA a C5 image with a new AG32 build, and the AG32 gets re-flashed automatically.
  - Pull power mid-programming; the next boot heals it.
  - A corrupted image is rejected by the SHA check.
  - A bad C5 app rolls back.
  - The external probe still works when the C5 is idle.
- **M7:**
  - `node tests/proto/test_control_v2.js` passes on the new vectors, and so does the PC crate's vector test.
  - A 512-byte line arrives at the PC whole; a longer one ends with `...`.
  - A test panic and a test watchdog reset (`DEVICE_ACTION` `TEST_FAULT`, with `DEBUG_ENABLE` on): the next boot shows the `FAULT` record with the panic details and the previous boot log up to the crash, and pushes both to the PC.
  - Arm a recording, reboot, pull power during the recording boot: the recording survives up to the last half-second and is pushed on the next connection.
  - A 10 min stream while a 1 MB recording is pushed: 0 records lost, no READY-low change against a run without the push.
  - Streaming throughput with `CONFIG_SPIRAM` on matches the M3 figures.
  - C5 needs a full USB flash (partition table); AG32 needs flashing.
