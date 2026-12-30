#pragma once

// The macros normally come from the command line, so the include cleaner never
// sees them used from here and calls every include of this header unused. The
// header must stay included for the host-build fallbacks.
// IWYU pragma: always_keep

// Build identity reported in the UART HELLO. scripts/cpp_build_flags.py defines both
// from git and from logic/board.bin.source.json; host builds get the fallbacks.

// Firmware version: the release number and the git commit, for example
// "1.0.0+g1a2b3c4" or "1.0.0+g1a2b3c4-dirty".
#ifndef FT_FIRMWARE_VERSION
#define FT_FIRMWARE_VERSION "1.0.0+unknown"
#endif

// SHA-256 of the promoted bitstream, as 64 hexadecimal digits; empty when unknown.
#ifndef FT_BITSTREAM_SHA256
#define FT_BITSTREAM_SHA256 ""
#endif
