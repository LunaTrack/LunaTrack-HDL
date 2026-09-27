# Shared Protocol

`v1/` freezes interfaces shared by AG32, ESP32-C5, and Windows receiver. `src/transport_protocol.h` and `docs/AG32_ESP32C5_TRANSPORT.md` remain authoritative for current AG32 data records and UART framing.

The active image payload uses the custom MED/Rice codec described in
[`docs/SHARED_IMAGE_CODEC.md`](../docs/SHARED_IMAGE_CODEC.md), currently NEAR=2.
Record validation in the PC crate does not yet implement image decoding.

For a wire-format change: update `v1/golden_vectors.json`, make Node/C/Rust tests consume it, and create a new version for incompatible changes. Hardware drivers must not redefine layouts locally.
