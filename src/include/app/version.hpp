#pragma once

// Build identity reported in the UART HELLO. scripts/cpp_build_flags.py defines both
// from git and from logic/board.bin.source.json; host builds get the fallbacks.

// Firmware version: the release number and the git commit, for example
// "0.1.0+g1a2b3c4" or "0.1.0+g1a2b3c4-dirty".
#ifndef FT_FIRMWARE_VERSION
#define FT_FIRMWARE_VERSION "0.1.0+unknown"
#endif

// SHA-256 of the promoted bitstream, as 64 hexadecimal digits; empty when unknown.
#ifndef FT_BITSTREAM_SHA256
#define FT_BITSTREAM_SHA256 ""
#endif
