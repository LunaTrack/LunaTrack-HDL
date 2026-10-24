# s3-dbg-tool functions

The IDF project builds only `main/` and the root `sdkconfig.defaults`. Each
function keeps exactly those three files; swap them to change function, then
delete the generated `sdkconfig` so the defaults apply, and rebuild.

## USB-UART bridge (active)

`main/main.c`, `main/idf_component.yml` (adds `espressif/esp_tinyusb`) and the
root `sdkconfig.defaults` (two TinyUSB CDC ports).

The native (OTG) USB port enumerates as two CDC-ACM ports. The first is a bridge
to UART1 (GPIO17 TX to J1 pin 6, GPIO18 RX from J1 pin 4) that follows the host's
baud rate and parity, including the 8E1 the AG32 ROM needs. The second prints byte
counts, the last 16 bytes in each direction, UART error counts and the RX pin level
once a second.

Uses: flashing the AG32 through its ROM UART bootloader while SWD was down
(2026-10-23), and the AG32 console in stage 5, with only TX, RX and GND wired so
the board can run from the C5's USB at the same time (see
`docs/HW_TEST_BRINGUP.md`).

## Frequency counter (archived in `freq_counter/`)

PCNT counter on GPIO4..GPIO6 with a 10 MHz self-test on GPIO7, results on the
UART0 console. Used for the XCLK and PCLK measurements of stages 1 and 2. To
restore it, copy `freq_counter/main.c` and `freq_counter/idf_component.yml` to
`main/` and `freq_counter/sdkconfig.defaults` to the project root (and archive
the bridge's three files here first).
