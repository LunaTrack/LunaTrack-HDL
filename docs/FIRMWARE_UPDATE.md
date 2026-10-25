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

The C5 build takes these from a release directory produced by an hdl script,
so the C5 repository holds no generated AG32 binaries. The AG32 items are
roughly 100 to 250 KB together.

The manifest records, for each AG32 item, the flash address and length it
occupies, its SHA-256, and for the program the version string the firmware
reports in `HELLO`. The bitstream SHA-256 is the same value the AG32 firmware
embeds and reports, so the C5 can compare the running AG32 with its copy
without reading the AG32 flash.

## C5 partitions

The table fits a 4 MB flash; a larger flash only grows the application slots.

| Name | Type | Size | Contents |
| --- | --- | ---: | --- |
| `nvs` | data/nvs | 24 KB | settings, Wi-Fi credentials, device key, sessions, fault record |
| `otadata` | data/ota | 8 KB | which application slot boots |
| `phy_init` | data/phy | 4 KB | RF calibration |
| `ota_0` | app | about 1.9 MB | application slot |
| `ota_1` | app | about 1.9 MB | application slot |

The bootloader is built with application rollback
(`CONFIG_BOOTLOADER_APP_ROLLBACK_ENABLE`). A first flash over USB writes the
bootloader, the partition table, `ota_0` and the provisioning NVS image.

## Transfer

The PC sends the image with `UPDATE_BEGIN` and a TCP stream
([`../protocol/v2/CONTROL_UDP.md`](../protocol/v2/CONTROL_UDP.md#update_begin));
the setup page accepts the same file as an HTTP upload. In both cases the C5:

1. requires capture to be stopped and no other update to be running;
2. erases the inactive slot and streams the image into it with `esp_ota_write`
   while hashing it;
3. checks the length, the SHA-256 against the authenticated `UPDATE_BEGIN`
   value (the setup page, already protected by WPA2, supplies none), and the
   ESP image header and its own checksum through `esp_ota_end`;
4. checks the manifest: present, well formed, and the embedded AG32 items
   match their recorded SHA-256;
5. sets the new slot as the boot partition and reports `ready`.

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
   no `HELLO` after programming is *AG32 unreachable*. Both enter setup mode.

After an update the new C5 application stays in the
`ESP_OTA_IMG_PENDING_VERIFY` state until the AG32 matches and the device has
run for 60 s in normal operation, then marks itself valid. A restart before
that, for example a crash, makes the bootloader roll back to the previous
slot, whose own embedded AG32 images then reprogram the AG32 on its next
boot. A rollback is recorded and reported through `DEVICE_INFO`.

## Programming the AG32 over SWD

### Link

- SWDIO is C5 GPIO0 and SWCLK is C5 GPIO1; AG32 package pins 72 and 76. The
  external debug connector J1 shares both lines and nRST.
- The C5 bit-bangs SWD at 1 to 4 MHz. Outside programming it keeps both pins
  and nRST as high-impedance inputs, so an external probe can be used.
- SWD needs only pins 72 and 76; the AG32 firmware releases the other JTAG
  pins (77 is DVP0 PCLK) but never these two.

### Debug path

The AG32 exposes a RISC-V Debug Module behind an ARM ADIv5 SWJ-DP, as the
vendor OpenOCD configuration `agrv2k.cfg` shows (`swj_newdap`, `dap create`,
`target create cpu riscv -dap`, system-bus and program-buffer memory access).
The C5 programmer implements:

1. the SWD line reset and JTAG-to-SWD switch sequence, then a DP `IDCODE` read;
2. DP power-up and AP selection; the AP that reaches the Debug Module and the
   DM base address are taken from the vendor configuration in M5;
3. Debug Module access: `dmactive`, halt the hart, and system-bus memory
   writes and reads (`sbcs`, `sbaddress0`, `sbdata0`), with abstract
   commands as a fallback.

The device ID `0x40200001` that the vendor uploader checks is read and
compared before anything is written.

### Flash loader

The C5 does not drive the AG32 flash controller directly. It loads a small
flash loader into AG32 SRAM and lets it program the flash through the SDK
flash API. The vendor OpenOCD flash driver (`agrv`) is not needed.

1. Halt the hart with nRST held high, write the loader to the low SRAM region
   that the firmware linker script also uses, write its arguments into a
   mailbox structure in SRAM, and resume execution at the loader entry.
2. For each block of up to 4 KB the C5 writes the data into an SRAM buffer
   and sets the mailbox command: erase sectors, program, or compute a CRC-32
   over a flash range. The loader executes it and writes a status and result
   into the mailbox, which the C5 polls through the system bus.
3. After the last block the C5 compares the CRC-32 of every written range
   with its own and resets the AG32 through nRST.

The loader never touches the upper 64 KB of SRAM, which belongs to the FPGA
writer, or the option bytes at `0x81000000`.

### Flash layout

| Item | Region |
| --- | --- |
| MCU program | from `0x80000000`, erased in 4 KB sectors up to its length |
| Bitstream | the region `pio run -t logic` writes: the last 100 KB of the 1 MB flash uncompressed, or the last 48 KB compressed |

The exact bitstream address, any header the vendor tool prepends, and whether
the option bytes record the bitstream location are read from the vendor `oo`
script and builder in M5 and recorded in the manifest. Programming writes
exactly the regions the vendor `upload` and `logic` targets write and never
the option bytes (`batch_upload` writes them and erases the whole flash).

Programming the bitstream region first and the program last means an
interrupted attempt leaves an AG32 that fails `HELLO`, which the next boot
repairs.

## Failure behaviour

| Failure | Result |
| --- | --- |
| Transfer interrupted or timed out | Update `failed`; the running image is untouched. |
| SHA-256, image or manifest check fails | Update `failed`; the slot is not made bootable. |
| New C5 image crashes before it is marked valid | Bootloader rollback to the previous image. |
| AG32 programming interrupted (power loss) | The next boot finds a mismatch or no `HELLO` and programs again. |
| AG32 programming fails twice | Setup mode with fault *AG32 programming failed*; the setup page can retry. |

## Verification

The M5 bench tests are in
[`PRODUCTION_FIRMWARE_PLAN.md`](PRODUCTION_FIRMWARE_PLAN.md#verification):
an update that changes the AG32 build reprograms it, a power cut during
programming heals on the next boot, a corrupted image is rejected, a crashing
C5 image rolls back, and an external probe still connects while the C5 is
idle.
