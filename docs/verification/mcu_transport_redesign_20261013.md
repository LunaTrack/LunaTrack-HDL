# Production MCU transport migration — 2026-10-13

The production AG32 C++ transport now follows the redesigned FPGA GPIO and
capture lifecycle.
The default application still leaves transport disabled.

## Changes

- GPIO9.1 drives `capture_ctrl`; GPIO4.4 reads `capture_status`; GPIO9.2 reads
  sticky FPGA FIFO overflow. GPIO9 frame-snapshot sampling is removed.
- START waits for all-camera status HIGH while retaining early-camera chunk
  events. STOP during arming waits for HIGH before issuing LOW, preserving one
  outstanding FPGA request. Reset-induced chunk edges are ignored during stop.
- STOP aborts the FPGA epoch without an AHB drain requirement. An already-started
  SPI record retains its descriptor through WR_DONE; restart waits for both
  worker ownership release and FPGA status LOW before reusing SRAM slots.
- FPGA FIFO overflow faults the epoch, increments source-overrun accounting
  once, and requires explicit restart. MCU queue overflow remains distinct.
- Data protocol version 2 removes frame ID and chunk frame flags: header 18
  bytes, metadata 14 bytes, CRC at offset 14, payload at offset 18, total record
  1,418 bytes. UART control remains version 1. Frame boundaries come from Rice.
- FlashSPI transmits four 4-byte header phases and one 2-byte phase. CRC DMA
  retains its byte-wide metadata/payload feed. SRAM payload DMA is unchanged.
- Transport constants and private members follow the C++ naming guide; private
  accesses use `this->`. Modified transport files were formatted with the
  repository's clang-format configuration.

## Validation

Run from the repository root in the configured MSYS2 environment:

```sh
bash scripts/test/test_mcu_transport.sh
pio run -e debug -e release
```

Both commands passed. The focused host script runs production protocol,
transport service, and SDK backend checks;.
Lifecycle coverage includes delayed acknowledgment, early-camera events,
STOP during arming, reset baselines, late stop acknowledgment and timeout,
overflow/recovery, UART reply timing, sequence/epoch wrap, and SPI ownership.
SDK stubs check exact GPIO masks, all 18 header bytes and phase lengths, and
CRC CPU/DMA/cancellation behavior with the current metadata length.

`protocol/v2/golden_vectors.json` was generated independently with Python
`struct` and `zlib`; the C++ record test consumes its header bytes. It also
rejects v1 and nonzero reserved flags even with a valid CRC. The golden CRC was
independently rechecked after writing the fixture.

Clang-tidy ran on all six production transport implementations using the
repository configuration, C++17, and the fake SDK host configuration. It
reported no errors or identifier-naming diagnostics. Seven remaining warnings
concern existing swappable API parameter lists and integer-to-pointer casts
for SRAM addresses; they were not suppressed. Host checks do not qualify the
real peripheral hardware.

Evidence is under `logic/build/mcu_architecture_20261013/`, including
`host_tests.log`, `firmware_build.log`, `clang_tidy.log`, and the source baseline.

## Remaining integration

C5 and PC data implementations still consume v1 and require v2 migration,
including their golden-vector tests. No application activation, FPGA synthesis, image
promotion, upload, or physical transport test was performed.
