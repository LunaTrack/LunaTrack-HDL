# Shared Protocol

`v1/` freezes interfaces shared by AG32, ESP32-C5, and Windows receiver. `src/transport_protocol.h` and `docs/AG32_ESP32C5_TRANSPORT.md` remain authoritative for current AG32 data records and UART framing.

For a wire-format change: update `v1/golden_vectors.json`, make Node/C/Rust tests consume it, and create a new version for incompatible changes. Hardware drivers must not redefine layouts locally.
