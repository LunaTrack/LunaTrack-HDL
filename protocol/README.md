# Shared Protocol

`v1/` retains the original shared contract and is frozen.
[`v2/DATA_RECORD.md`](v2/DATA_RECORD.md) defines the current AG32 data format:
18-byte header, 1,400-byte payload, no frame ID or chunk frame flags.
[`v2/CONTROL_UDP.md`](v2/CONTROL_UDP.md) defines PC-to-C5 UDP control
version 2: discovery, key pairing with persistent sessions, HMAC-authenticated
control packets, ping/pong liveness and no CRC. Its vectors are in
[`v2/control_golden_vectors.json`](v2/control_golden_vectors.json). The
2026-10-25 amendment of v2 adds device and camera configuration
([`v2/CONFIG_PARAMS.md`](v2/CONFIG_PARAMS.md)), device information and
actions, firmware update, log and event forwarding, and optional AES-CTR
encryption of data records. [`uart/CONTROL_UART.md`](uart/CONTROL_UART.md)
defines C5-to-AG32 UART control version 2, with vectors in
[`uart/uart_golden_vectors.json`](uart/uart_golden_vectors.json). The C5 and
AG32 firmware implement both version 2 control protocols; UART version 1 is
described in `docs/AG32_ESP32C5_TRANSPORT.md` for its history only.
`npm run test:protocol` checks every vector file.
`src/include/transport/transport_types.hpp`,
`src/include/transport/protocol/protocol_codec.hpp`, and
`docs/AG32_ESP32C5_TRANSPORT.md` remain authoritative for current AG32 data
records. The C++ headers expose the native firmware API;
the byte-level contract remains shared through the golden vectors. The MCU C++
protocol test consumes the independent `v2/golden_vectors.json` header vector.

The redesigned FPGA produces continuous MSB-first MED/Rice streams with
in-band frame delimiters, paired into 32-bit SRAM writes. Its codec parameters
come from `logic/rtl/common.sv` (currently the nu3357 quantizer with `NEAR=3`, `K=0`, `FRAME_SIZE=224`).
See the [current transport contract](../docs/AG32_ESP32C5_TRANSPORT.md) for
halfword byte order, capture handshake, and v2 record layout.
`docs/SHARED_IMAGE_CODEC.md` describes the codec and stream format. The AG32
GPIO/lifecycle implementation follows the redesigned FPGA. The PC application
validates the records in its `protocol` crate and decodes the images in its
`codec` crate.

For a wire-format change, create a new version for incompatible layouts and
update that version's golden vectors and consuming tests. Keep frozen older
versions intact. The other repositories check themselves against the v2 vectors
too, so update them with it: the PC application tests its own copies of these
files, and the C5 has a self-test and `tools/fv2ctl.py --selftest`. Hardware
drivers must not redefine layouts locally.
