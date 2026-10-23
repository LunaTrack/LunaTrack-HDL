# Archived: USB-UART bridge

The first s3-dbg-tool function, used on 2026-10-23 to flash the AG32 through its
ROM UART bootloader while SWD was down (see `docs/HW_TEST_BRINGUP.md`). It is not
built: the IDF project compiles only `main/`.

The native (OTG) USB port enumerates as two CDC-ACM ports. The first is a bridge
to UART1 (GPIO17 TX to J1 pin 6, GPIO18 RX from J1 pin 4) that follows the host's
baud rate and parity, including the 8E1 the AG32 ROM needs. The second prints byte
counts, the last 16 bytes in each direction, UART error counts and the RX pin level
once a second.

To restore it, copy the three files back:

- `main.c` to `main/main.c`
- `idf_component.yml` to `main/idf_component.yml` (adds `espressif/esp_tinyusb`)
- `sdkconfig.defaults` to the project root (enables two TinyUSB CDC ports)

Then delete the generated `sdkconfig` so the defaults apply, and rebuild.
