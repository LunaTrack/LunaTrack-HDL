# Shared Protocol

`v1/` retains the original shared contract and is frozen.
[`v2/DATA_RECORD.md`](v2/DATA_RECORD.md) defines the current AG32 data format:
18-byte header, 1,400-byte payload, no frame ID or chunk frame flags.
[`v2/CONTROL_UDP.md`](v2/CONTROL_UDP.md) defines PC-to-C5 UDP control
version 2: discovery, key pairing with persistent sessions, HMAC-authenticated
control packets, ping/pong liveness and no CRC. Its vectors are in
[`v2/control_golden_vectors.json`](v2/control_golden_vectors.json). AG32 UART
control remains version 1. The C5 still implements v1 data and control and
requires a separate migration before connecting to the new MCU.
`src/include/transport/transport_types.hpp`,
`src/include/transport/protocol/protocol_codec.hpp`, and
`docs/AG32_ESP32C5_TRANSPORT.md` remain authoritative for current AG32 data
records and UART framing. The C++ headers expose the native firmware API;
the byte-level contract remains shared through the golden vectors. The MCU C++
protocol test consumes the independent `v2/golden_vectors.json` header vector.

The redesigned FPGA produces continuous MSB-first MED/Rice streams with
in-band frame delimiters, paired into 32-bit SRAM writes. Its codec parameters
come from `logic/rtl/common.sv` (currently `NEAR=3`, `K=1`, `FRAME_SIZE=224`).
See the [current transport contract](../docs/AG32_ESP32C5_TRANSPORT.md) for
halfword byte order, capture handshake, and v2 record layout.
`docs/SHARED_IMAGE_CODEC.md` describes the codec and stream format. The AG32
GPIO/lifecycle implementation follows the redesigned FPGA; record validation in
the PC crate does not yet implement image decoding.

For a wire-format change, create a new version for incompatible layouts and
update that version's golden vectors and consuming tests. Keep frozen older
versions intact. C5/PC migration must add v2 golden-vector coverage to their
Node/C/Rust checks. Hardware drivers must not redefine layouts locally.
