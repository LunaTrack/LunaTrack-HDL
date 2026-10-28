# Diagnostic logs

How the C5 keeps the logs of both chips so that a failing device in the field
can hand them to the developers. The wire formats are in
[`../protocol/v2/CONTROL_UDP.md`](../protocol/v2/CONTROL_UDP.md) (`LOG`,
`LOG_DATA`, `LOG_READ` and the log actions) and
[`../protocol/uart/CONTROL_UART.md`](../protocol/uart/CONTROL_UART.md) (the
AG32 `LOG` frame). This document covers what the C5 stores, where, for how
long, and what that costs in flash wear.

## Goals

- Every line of both chips is kept in RAM for the current boot and, after a
  software reset, for the boot before it. That covers a panic, a watchdog
  reset, a crash loop that ends in setup mode, and an update that rolls back.
- A failure that also loses RAM (a hang followed by a power cycle, a
  brownout, a power cut) is caught by an on-request flash recording of one
  whole boot.
- Every fault leaves a small record in flash, whatever else happens.
- Flash is written only for rare events, so wear does not limit the device
  life.
- Logs reach the PC without disturbing the camera stream, and the setup page
  can export them without a PC.

## Storage

| Store | Medium | Survives | Written |
| --- | --- | --- | --- |
| Boot log | PSRAM, about 2.2 MB in two slots | software resets, not power loss | always |
| Recording | flash partition `logs`, 1 MB | everything | during one armed boot |
| Fault history | flash NVS partition `diag`, last 32 faults | everything | once per fault |

The live `LOG` stream to the PC, the export file and the `LOG_DATA` stream
all read these stores.

### Line length

A C5 line is at most 512 bytes of text; the `esp_log` hook formats into a
static buffer of that size under a mutex rather than on the caller's stack,
which may be a Wi-Fi or timer task with little room. An AG32 line is at most
233 bytes ([`CONTROL_UART.md`](../protocol/uart/CONTROL_UART.md#log)). A
longer line is cut at a UTF-8 character boundary and ends with `...`, so a
cut is visible. Stores keep whole lines; only the live `LOG` message splits a
line into parts, because a datagram body holds at most 256 bytes.

### Record format

All stores, the `LOG_DATA` stream and `LOG_READ` use one byte stream of
records. Every record starts with a 4-byte header; all fields are
little-endian.

| Offset | Bytes | Field |
| ---: | ---: | --- |
| 0 | 2 | `length` of the whole record, header included |
| 2 | 1 | `kind` |
| 3 | 1 | Zero |

| `kind` | Record | Body after the header |
| ---: | --- | --- |
| 1 | `LINE` | `uptime_ms` u32, `source` u8 (0 C5, 1 AG32), `level` u8 (0 error to 3 debug), `dropped` u16 (lines the source lost before this one), text |
| 2 | `BOOT` | `boot_number` u32, C5 reset reason u8 (`esp_reset_reason_t`), `flags` u8 (bit 0 this boot is recorded to flash), zero u16, C5 firmware identity (string), AG32 firmware identity (string, empty until the first `HELLO`), device id (8 bytes) |
| 3 | `FAULT` | `boot_number` u32, `uptime_ms` u32, fault code u8 ([fault codes](../protocol/v2/CONTROL_UDP.md#fault-codes), or 8 panic, 9 watchdog, 10 brownout), C5 reset reason u8, zero u16, `pc` u32, `cause` u32, `value` u32 (panic: the program counter, `mcause` and `mtval`; otherwise zero), C5 firmware identity (string) |
| 4 | `GAP` | `lines` u32, `bytes` u32: what was lost at this point because the recording writer fell behind |

Strings are a 1-byte length and UTF-8 bytes, as in the protocol. A reader
skips a record of an unknown `kind` by its `length`, so new kinds can be
added. A `LINE` record is at most 12 + 512 bytes.

`boot_number` counts C5 boots and never restarts, not on `CLEAR_LOGS` and
not on a factory reset, which leaves the `diag` partition alone. So a
`boot_number` names one boot of one device for good, and the PC can file
what it received under it. It is kept in the `diag` NVS and written once per
boot, before Wi-Fi starts.

### Areas and offsets

The protocol names a store by its area:

| Area | Name | Generation | Contents |
| ---: | --- | --- | --- |
| 0 | `FAULTS` | number of faults recorded so far | up to 32 `FAULT` records, oldest first |
| 1 | `RECORDING` | `boot_number` of the recorded boot, 0 if none | `BOOT`, then `LINE` and `GAP` records |
| 2 | `PREVIOUS_BOOT` | its `boot_number`, 0 if none | the boot log of the boot before this one |
| 3 | `CURRENT_BOOT` | this `boot_number` | the boot log so far |

An offset is a byte position in an area's stream. Areas 0 and 1 are read
from offset 0. In areas 2 and 3 offsets count from the start of that boot and
only grow: the oldest bytes of the ring are overwritten, so a read below the
oldest kept byte starts at that byte instead, and the reply says where. The
ring drops whole records, so the oldest kept byte always starts a record; a
reader that starts there, or at offset 0, and joins chunks in offset order
gets whole records.

## Boot log in PSRAM

The C5 has 8 MB of PSRAM. The firmware enables `CONFIG_SPIRAM` and
`CONFIG_SPIRAM_ALLOW_NOINIT_SEG_EXTERNAL_MEMORY` and places two slots in
`EXT_RAM_NOINIT_ATTR` memory, which ESP-IDF neither clears nor overwrites with
its start-up memory test. PSRAM runs at 40 MHz: above that, ESP-IDF tunes the
bus timing at every start-up by writing a test pattern at PSRAM offset 1 MB,
which lies inside the slots. The PSRAM driver also writes a test word at
PSRAM address 0 at every start-up, where the noinit section begins, so the
slots start 64 bytes later. Each slot has:

- a 64-byte header: magic, `boot_number`, the byte positions below, and a
  CRC-32 of the header;
- a 64 KB pinned area: every record from reset until the supervisor first
  reaches RUN or SETUP and 5 s more, or until it is full;
- a 1 MB ring for everything after that. When it wraps, the oldest records go;
  a reader sees the jump in offsets.

At boot the C5 looks for a slot with a valid header. If one exists, it
becomes `PREVIOUS_BOOT`, frozen, and the other slot is reset for this boot.
After a power cycle neither header is valid and `PREVIOUS_BOOT` is empty.
The `BOOT` record follows the first few lines of start-up, once the `diag`
partition gave the boot number, and before Wi-Fi starts. Its AG32 identity is
empty: the AG32 answers `HELLO` later, and its identity line is in the log.

The PSRAM log keeps every line that passes the level settings
(`LOG_LEVEL_C5`, `LOG_LEVEL_AG32`). Lines are copied in under a spinlock;
PSRAM is fast enough that this does not slow the logging tasks noticeably.
The `esp_log` hook formats into one shared buffer; a C5 line that cannot get
it within 50 ms, or is logged where waiting is not allowed, reaches only the
console and counts in the `dropped` field of the next C5 line.

The C5 caches PSRAM and does not write the cache back on a reset. So each
append writes its record and the slot header back at once
(`esp_cache_msync`), and a reset of any kind finds the slot as it was; the
panic handler need not write anything back.

Lines the C5 prints before PSRAM is up, from the ROM and the bootloader, are
not captured. The `BOOT` record carries what they would say that matters.

## Recording

The user arms a recording on the setup page or with `DEVICE_ACTION`
`RECORD_NEXT_BOOT` from the PC. The setting is one-shot:

1. Arming needs capture stopped and no update running. The C5 saves the
   armed flag in the `diag` NVS and erases the `logs` partition in the
   background, so the recording boot never erases. This takes a few seconds;
   `DEVICE_INFO` reports it.
2. At the next boot, after PSRAM is up, the C5 clears the armed flag and
   starts recording. A crash in the recording boot therefore does not record
   the boot after it.
3. The recording boot writes every record it adds to its PSRAM log to the
   partition as well, from the `BOOT` record on, until the partition is full.
   A writer task of low priority does the writes, so the logging tasks never
   wait for flash.

If the partition was not completely erased when the recording boot starts,
because the device was reset during the erase, the C5 finishes the erase
before Wi-Fi starts.

### Flash format

The partition is written front to back in chunks:

| Offset | Bytes | Field |
| ---: | ---: | --- |
| 0 | 2 | Data bytes `n`, 1 to 1,020; `0xFFFF` marks erased flash, `0x0000` that the rest of this sector is unused |
| 2 | 2 | CRC-16/CCITT-FALSE of the data |
| 4 | n | Record stream bytes |
| 4+n | 0–3 | `0xFF` padding to a multiple of 4 |

A chunk never crosses a 4 KB sector and holds whole records only. When the
next record does not fit the rest of a sector, the writer marks it unused
and continues in the next one. The writer writes a chunk once 240 bytes are
waiting or 500 ms after the oldest waiting byte. Every write programs only
erased bytes. A reader walks the chunks from the start, skips to the next
sector at a `0x0000` length, and stops at the first erased length or bad CRC,
so a power cut loses at most the last unwritten half-second. If the PSRAM
ring ever overwrites lines before the writer got to them, the writer records
a `GAP` with the lost bytes.

### Streaming

Programming a page stalls the C5 for well under a millisecond, which the SPI
receiver absorbs. Erasing a 4 KB sector stalls it for about 50 ms, which would
overrun the AG32 queues during capture. Erasing therefore happens only when
arming and on `CLEAR_LOGS`, both of which require capture to be stopped.
`CONFIG_SPI_FLASH_AUTO_SUSPEND` stays off.

## Fault history

When the C5 records a fault (the codes of `DEVICE_INFO`), it writes a `FAULT`
record into the `diag` NVS: a blob of the last 32 records. A panic or a
watchdog reset cannot write flash, so the panic handler (wrapped with the
linker's `--wrap=esp_panic_handler`) stores the program counter, `mcause` and
`mtval` in `RTC_NOINIT_ATTR` memory, and the next boot turns them into a
`FAULT` record. A brownout or watchdog reset without a stored panic still
yields a record, from the reset reason.

ESP-IDF's memory protection (`CONFIG_ESP_SYSTEM_MEMPROT`, the PMP split of RAM
into code and data) is off. With it on, a panic froze the C5 for good on the
bench: the panic vector's first register store faulted again, the CPU locked
up, and after the CPU-only lockup reset the ROM hung waiting for a peripheral,
so no watchdog fired and only a power cycle recovered it, which also erases
the panic note and the PSRAM boot log. With it off, a panic reboots and is
recorded. The cost is that writes into code, execution of data and loads
through a null pointer no longer trap. The C5's `sdkconfig.defaults` records
the findings; turn it back on once an ESP-IDF release fixes the panic path,
and check it with `TEST_FAULT`.

## Delivery to the PC

### On connection

After an accepted handshake the C5 pushes the stored logs the PC has not
received yet with unsolicited `LOG_DATA` messages, in this order:

1. `FAULTS`, if its generation is newer than the delivered one;
2. `PREVIOUS_BOOT`, if the previous boot ended in a panic, a watchdog reset
   or a brownout, and it is not delivered;
3. `RECORDING`, if a recording of an earlier boot exists and is not delivered.

The PC writes each area to disk as it arrives, fetches lost chunks with
`LOG_READ`, and once it holds the whole area sends `DEVICE_ACTION`
`LOG_DELIVERED` with the area and generation. The C5 stores that mark in the
`diag` NVS and does not push the area again; it can still be read. A
connection that ends during a push starts that area again at offset 0 next
time.

### Pacing

The push must not compete with the camera stream:

- It starts 2 s after the handshake.
- The C5 sends at most one `LOG_DATA` every 20 ms, about 12 KB/s or 0.1 Mbps
  next to the 40 Mbps of the camera stream. The recording takes about 90 s.
- It pauses for 200 ms after any sign of back-pressure: a data send retry, a
  dropped record or a READY-low event.
- Every `LOG_DATA` datagram fits one 256-byte body, like every control
  message, so it needs no IP fragmentation.

`LOG_READ` replies are not paced: the PC sends one request at a time.

### Live `LOG`

The live stream starts at the connection and follows `LOG_FORWARD` and the
levels. A line longer than one `LOG` body is sent as up to three parts with a
part index and a "more follows" flag, and the PC joins them. The PSRAM log
keeps the line whole.

## Export

The setup page offers:

- **Download logs**: `GET /logs.txt`, the text rendering of all four areas,
  each with a heading.
- **Record next boot** and its state.
- **Clear logs**, which asks for confirmation.

The PC app saves the same text from the areas it received. One `LINE`
renders as

```
[#12 +123.456] C5   W wifi: beacon timeout
```

with the boot number, the uptime in seconds, the source, the level letter
(`E`, `W`, `I`, `D`) and the text. `BOOT`, `FAULT` and `GAP` records render as
lines starting with `==`.

## Partitions

All production boards carry an ESP32-C5 N16R8: 16 MB flash, 8 MB PSRAM. The
build selects 16 MB (`CONFIG_ESPTOOLPY_FLASHSIZE_16MB`) and the partition
table adds two partitions after the existing ones, which keep their offsets:

| Name | Type | Offset | Size | Contents |
| --- | --- | ---: | ---: | --- |
| `diag` | data/nvs | `0x400000` | 24 KB | boot number, armed flag, delivered marks, fault history |
| `logs` | data/`0x40` | `0x410000` | 1 MB | the recording |

A partition table change needs one full USB flash; OTA does not change it.

## Flash wear

Flash sectors last about 100,000 erase cycles.

| Writer | Rate | Wear |
| --- | --- | --- |
| Recording | one erase of each `logs` sector per arming | 100,000 recordings |
| `diag` NVS | one entry per boot, per fault, per delivered area | NVS spreads entries over its pages: 5 usable 4 KB pages of 126 entries erase each page once every about 630 writes, so about 60 million writes, or 60 million boots |
| PSRAM log | none | — |

A crash loop writes one boot entry per boot, and the M4 fault escalation
stops the loop in setup mode after three boots.
