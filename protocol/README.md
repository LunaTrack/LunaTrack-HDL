# Shared Protocol

`v1/` retains the original shared contract and unchanged control framing.
[`v2/DATA_RECORD.md`](v2/DATA_RECORD.md) defines the current AG32 data format:
18-byte header, 1,400-byte payload, no frame ID or chunk frame flags. UART and
reliable UDP control remain version 1. C5 and PC data implementations still
use v1 and require a separate migration before connecting to the new MCU.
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
