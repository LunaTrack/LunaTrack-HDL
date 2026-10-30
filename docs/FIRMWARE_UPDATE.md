# Wireless firmware update

One update image covers both chips. The C5 receives it, boots it, and then
programs the AG32 through SWD from the copy it carries. This document is the
specification; the production plan is in
[`PRODUCTION_FIRMWARE_PLAN.md`](PRODUCTION_FIRMWARE_PLAN.md) (milestone M5).

## Update image

The update image is an ordinary ESP-IDF application image for the C5. Its
read-only data embeds the matching AG32 images, so the C5 and AG32 firmware
are always paired and no separate staging partition exists:

| Embedded item | Source |
| --- | --- |
| AG32 MCU program | the PlatformIO `release` build of `src/` |
| AG32 bitstream | the promoted `logic/board.bin` |
| AG32 RAM flash loader | the `ag32-loader` PlatformIO environment (below) |
| Manifest | version strings, sizes, flash addresses and SHA-256 of each item |

The C5 build takes these from a release directory that
`scripts/ag32_release.sh` writes (`build/ag32_release`: `ag32_firmware.bin`,
`ag32_bitstream.bin`, `ag32_loader.bin`, `manifest.json`), so the C5
repository holds no generated AG32 binaries. The C5 component `ag32_images`
reads the directory named by the `AG32_RELEASE_DIR` environment variable; it
has no default, so neither repository assumes where the other is checked out.
The build fails without it, and when the manifest does not match the images. The AG32 items are about 180 KB together.

The script refuses a bitstream whose SHA-256 differs from the one compiled
into the firmware. The firmware version in the manifest is the identity the
AG32 reports in `HELLO` (`protocol/uart/CONTROL_UART.md`): the build version
from `git describe --dirty`, a dot, and the CRC-32 of the flash image, which
the AG32 computes at boot and the script computes from the `.bin`. Any change
of the binary therefore triggers programming, committed or not. The script
checks that the linker's `__flash_image_end` ends the `.bin` exactly.

The manifest records, for each AG32 item, the flash address and length it
occupies, its SHA-256, and for the program the version string the firmware
reports in `HELLO`. The bitstream SHA-256 is the same value the AG32 firmware
embeds and reports, so the C5 can compare the running AG32 with its copy
without reading the AG32 flash.

## C5 partitions

Every board carries an ESP32-C5 N16R8 with 16 MB of flash. The first five
partitions fill the first 4 MB; the diagnostic partitions follow
([`DIAGNOSTIC_LOGS.md`](DIAGNOSTIC_LOGS.md#partitions)).

| Name | Type | Size | Contents |
| --- | --- | ---: | --- |
| `nvs` | data/nvs | 24 KB | settings, Wi-Fi credentials, device key, sessions, fault record |
| `otadata` | data/ota | 8 KB | which application slot boots |
| `phy_init` | data/phy | 4 KB | RF calibration |
| `ota_0` | app | about 1.9 MB | application slot |
| `ota_1` | app | about 1.9 MB | application slot |
| `diag` | data/nvs | 24 KB | boot number, log recording flag, delivered marks, fault history |
| `logs` | data/`0x40` | 1 MB | log recording of one boot |

The bootloader is built with application rollback
(`CONFIG_BOOTLOADER_APP_ROLLBACK_ENABLE`). A first flash over USB writes the
bootloader, the partition table, `ota_0` and the provisioning NVS image.

## Transfer

The PC sends the image with `UPDATE_BEGIN` and a TCP stream
([`../protocol/v2/CONTROL_UDP.md`](../protocol/v2/CONTROL_UDP.md#update_begin));
the setup page accepts the same file as an HTTP upload. In both cases the C5:

1. requires capture to be stopped, no other update to be running, and the
   running image to be confirmed: while it waits for its healthy run
   (`ESP_OTA_IMG_PENDING_VERIFY`) the other slot holds the rollback image,
   which ESP-IDF refuses to overwrite. The C5 refuses such an update up front
   (`INVALID_STATE`; on the setup page `409`, and a restart rolls back first);
2. erases the inactive slot and streams the image into it with `esp_ota_write`
   while hashing it;
3. checks the length, the SHA-256 against the authenticated `UPDATE_BEGIN`
   value (the setup page, already protected by WPA2, supplies none), and the
   ESP image header and its own checksum through `esp_ota_end`;
4. sets the new slot as the boot partition and reports `ready`.

The embedded AG32 items are checked against the manifest when the new image
boots, before it programs anything: a damaged item stops the AG32
programming, so the image never becomes valid and the next restart rolls back
(below). The manifest itself is checked against the images at build time.

The new image boots at the next restart, which the PC requests with
`DEVICE_ACTION` `REBOOT`.

Secure boot and signed images are not used. Authenticity rests on the
authenticated control session or on the setup access point. ESP-IDF secure
boot v2 can be added later without changing this flow.

## Boot sequence

The C5 runs this on every boot, not only after an update, so it also heals an
AG32 whose flash was damaged or whose programming was interrupted.

1. Reset the AG32 by pulling nRST (C5 GPIO9) low for 10 ms, then release it.
2. Send `HELLO`, retrying as in
   [`../protocol/uart/CONTROL_UART.md`](../protocol/uart/CONTROL_UART.md).
3. If `HELLO` succeeds and both the firmware version and the bitstream
   SHA-256 match the manifest, continue with normal start-up.
4. Otherwise program the AG32 (below), reset it, and repeat `HELLO` and the
   comparison.
5. Two failed programming attempts are the fault *AG32 programming failed*;
   no `HELLO` after programming is *AG32 unreachable*. Both enter setup mode,
   except during the self-test of an updated image (below), which rolls back
   instead.

## Self-test

An updated C5 image boots in the `ESP_OTA_IMG_PENDING_VERIFY` state, on
trial. Instead of waiting for normal use it tests itself at once, decides
within 60 s, and either marks itself valid or rolls back. While it tests, the
product cannot be used: capture, configuration and `REBOOT_AG32` requests are
refused with `UPDATE_ACTIVE`, and D2 breathes purple. Handshake, `STATUS`,
`DEVICE_INFO` and `UPDATE_STATUS` still work, so the PC can follow it.

| Check | Passes when |
| --- | --- |
| AG32 images | every embedded AG32 item matches its SHA-256 |
| AG32 pairing | after the boot sequence above, `HELLO` reports the embedded firmware identity and bitstream |
| Camera 0, 1, 2 | `HELLO` reports the camera present and configured, without a fault |
| Stream 0, 1, 2 | a 2 s internal capture delivers at least one record on the stream with a valid header and CRC; no record reaches a PC. In normal operation the capture waits until the station has an address (at most 45 s): while it associates, the C5's record task can stall long enough for READY to drop and the AG32 to end the capture with `QUEUE_OVERRUN` |
| Wi-Fi | the station has an address (not made in setup mode, where the station does not run) |

**No regression.** A board may have a broken camera, or be updated from the
setup page because Wi-Fi does not work, and such a fault must not block every
update. So the old image records a **baseline** right before it restarts into
the verified update (`DEVICE_ACTION` `REBOOT`, or leaving setup mode after an
upload): the same checks, run on the old firmware, a few seconds. The new
image must pass every check the baseline passed. The AG32 images and the
pairing are always required, because they do not depend on the hardware.
The baseline carries a format number; a check the baseline does not contain,
or one written in another format, is reported but not required, so a new
image can change its self-test freely. Without any baseline (an image
restarted without `REBOOT`) only the always-required checks apply.

**Outcome.** Passing marks the image valid at once. Failing, or reaching the
60 s limit, records the reason and calls
`esp_ota_mark_app_invalid_rollback_and_reboot()`: the previous image boots in
normal operation (not setup mode), re-pairs the AG32 with its own embedded
images, and reports the rollback. A reset during the self-test, a crash or a
power cut, also rolls back, because the bootloader treats any restart of an
image on trial as a failure; the previous image finds the unfinished record
and reports it as *reset during self-test*. Faults recorded during the
self-test do not lead to setup mode; the self-test decides.

The record of the last update (its target C5 identity, the baseline, the
result, the state and the reason) is kept in NVS, so `UPDATE_STATUS` reports
the outcome after the reboot and after a rollback
([`../protocol/v2/CONTROL_UDP.md`](../protocol/v2/CONTROL_UDP.md#update_status-result)).
A PC reports an update as successful only once `UPDATE_STATUS` says
*confirmed* for its image's identity.

Flashing over USB (`idf.py flash`) writes an image without the trial state,
so it never self-tests or rolls back; that, with physical access, is the way
around a self-test that wrongly refuses a good image.

## Programming the AG32 over SWD

### Link

- SWDIO is C5 GPIO0 and SWCLK is C5 GPIO1; AG32 package pins 72 and 76. The
  external debug connector J1 shares both lines and nRST.
- The C5 bit-bangs SWD at 1 to 4 MHz. Outside programming it keeps both pins
  and nRST as high-impedance inputs, so an external probe can be used.
- While an external probe is in use the C5 also leaves the AG32 alone: its
  pulse counter counts SWCLK edges (a probe clocks thousands a second, the
  idle line none), and while any were seen within the last 10 s the AG32
  bring-up does not reset, poll into a reset, or program the AG32. Without
  this, a probe that halts the AG32 looks like a hang and gets reset mid-way.
  Ten seconds after the probe goes quiet, supervision resumes, and an AG32
  that the probe left with other images is programmed back.
- SWD needs only pins 72 and 76; the AG32 firmware releases the other JTAG
  pins (77 is DVP0 PCLK) but never these two.

### Debug path

The AG32 exposes a RISC-V Debug Module behind an ARM ADIv5 SWJ-DP, as the
vendor OpenOCD configuration `agrv2k.cfg` shows (`swj_newdap`, `dap create`,
`target create cpu riscv -dap`, system-bus and program-buffer memory access).
The C5 programmer implements:

1. the SWD line reset and JTAG-to-SWD switch sequence, then a DP `IDCODE` read;
2. DP power-up and AP 0. AP 0 is a MEM-AP whose address space is the Debug
   Module: DM register *n* is at byte address 4 × *n*, through TAR (AP
   `0x04`) and DRW (AP `0x0C`), as the patched OpenOCD `riscv -dap` target
   in AGaMEMnon accesses it (`mem_ap_write_u32(ap, 4 * n, value)`). Its CSW
   (AP `0x00`) comes out of reset as `0x23000040`, an 8-bit access size, so
   the programmer first sets the size to 32 bits; otherwise only the low byte
   of every DM register gets through. The first bench run failed exactly so:
   `haltreq` (bit 31) was lost and `dmstatus` read back only its low byte;
3. Debug Module access: with nRST held low `dmactive` and `setresethaltreq`,
   then nRST released, so the hart halts at its reset vector before any ROM
   or firmware code runs (the vendor connect-under-reset sequence); then
   `clrresethaltreq`; if the hart is not halted then, OpenOCD's `reset
   halt` (`haltreq` with `ndmreset`, then `haltreq` alone); system-bus memory
   writes and reads (`sbcs`,
   `sbaddress0`, `sbdata0`), and `dpc` set to the loader entry before
   `resumereq`. The Debug Module has no abstract CSR access (`cmderr` 2), so
   `dpc` is written as OpenOCD does: an abstract command puts the value into
   `s0`, and the 16-word program buffer runs `csrw dpc, s0; ebreak` after it.

The device ID `0x40200001` at `0x03000100` that the vendor uploader checks is
read and compared before anything is written, the flash read protection bit
(`FLASH` `OBR` bit 1) must be clear, and the independent watchdog is stopped
in debug mode (`0x0300001C |= 0xF`, as `agrv2k.cfg` does). Afterwards the
programmer clears the reset halt request and `dmactive`, pulses nRST and
returns all three pins to high-impedance inputs.

### Flash loader

The C5 does not drive the AG32 flash controller directly. It loads a small
flash loader into AG32 SRAM and lets it program the flash through the SDK
flash API. The vendor OpenOCD flash driver (`agrv`) is not needed.

The loader is the `ag32-loader` PlatformIO environment (`src/loader`,
`linker/ag32_loader.ld`): freestanding, without the SDK, interrupts or clock
setup, since the hart runs it straight out of reset on HSI. Because the boot
ROM has not run, the loader first sets up the flash interface the way
AGaMEMnon's SWD flash path does: a flex read of the SFDP parameter at `0x34`
(`READ_CTRL` `0x8001045a`, `AR` `0x34`, `CR` read and start). Its interface is
`src/include/loader/flash_loader_mailbox.hpp`, mirrored in the C5
`swd_programmer` component:

| Address | Contents |
| --- | --- |
| `0x20000000` | loader image, at most 8 KB, entry at its first byte |
| `0x20002000` | mailbox: `ready` (`FV2L` once serving), `version`, `command`, `status`, `address`, `length`, `result`, all u32 |
| `0x20003000` | 4 KB data buffer |
| `0x20005000` | top of the loader stack |

1. The C5 halts the hart out of reset, clears `ready`, writes the loader and
   reads it back, sets `dpc` to `0x20000000`, resumes the hart and waits for
   `ready`.
2. A command is `address` and `length`, `status` set to pending, then
   `command` last: `1` erase the 4 KB sectors of a range, `2` program up to
   4 KB from the buffer, `3` CRC-32 (IEEE) of a range into `result`. The
   loader clears `command` when done; the C5 polls it through the system bus.
   Ranges outside the 1 MB main flash are refused, so the loader cannot reach
   the option bytes.
3. For each item the C5 first compares the flash CRC-32 with the image and
   skips an item that already matches. Otherwise it erases the item's range,
   programs it in 4 KB blocks and compares the CRC-32 again.

The loader never touches the upper 64 KB of SRAM, which belongs to the FPGA
writer, or the option bytes at `0x81000000`.

### Flash layout

| Item | Region |
| --- | --- |
| MCU program | from `0x80000000`, erased in 4 KB sectors up to its length |
| Bitstream | `0x800E7000`, the last 100 KB of the 1 MB flash, where `pio run -t logic` writes the uncompressed `logic/board.bin` |

The vendor `logic` target runs `agrv write_fpga_config board.bin 0x800E7000`
through the `oo` OpenOCD wrapper; the boot ROM finds the bitstream through the
option bytes, which hold its address at `0x81000030` and the complement at
`0x81000034` (`0x81000038`/`0x8100003C` for a compressed one, SDK `flash.h`
`FLASH_OptionByteTypeDef`). The programmer never writes the option bytes. It
requires them to point at the manifest's bitstream address with no compressed
address set, which holds on every board programmed once with `pio run -t
logic`; a blank chip fails with the option-bytes error and needs that first
vendor programming. `write_fpga_config` stores `board.bin` unchanged: on the
first bench run (2026-10-26) the vendor-written bitstream matched the CRC-32
of `board.bin` and was skipped, and the run took 4.9 s with the firmware
written and verified.

Programming the bitstream region first and the program last means an
interrupted attempt leaves an AG32 that fails `HELLO`, which the next boot
repairs.

## Failure behaviour

| Failure | Result |
| --- | --- |
| Transfer interrupted or timed out | Update `failed`; the running image is untouched. |
| SHA-256, image or manifest check fails | Update `failed`; the slot is not made bootable. |
| New C5 image fails its self-test or exceeds 60 s | Rollback to the previous image in normal operation; `UPDATE_STATUS` *rolled back* with the reason. |
| New C5 image crashes, or power is lost, during its self-test | Bootloader rollback; *rolled back*, reason *reset during self-test*. |
| AG32 programming interrupted (power loss) | The next boot finds a mismatch or no `HELLO` and programs again; during a self-test the C5 rolls back first and the previous image programs its own AG32 images. |
| AG32 programming fails twice | During a self-test: rollback, reason *AG32 programming failed*. Otherwise setup mode with that fault; the setup page can retry. |

## Verification

The M5 bench tests are in
[`PRODUCTION_FIRMWARE_PLAN.md`](PRODUCTION_FIRMWARE_PLAN.md#verification):
an update that changes the AG32 build reprograms it and is confirmed by its
self-test, a power cut during programming heals on the next boot, a corrupted
image is rejected, a failing self-test rolls back with its reason, and an
external probe still connects while the C5 is idle.
