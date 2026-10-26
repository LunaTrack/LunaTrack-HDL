#pragma once

#include <cstddef>
#include <cstdint>

namespace ft::app {

// The firmware identity reported in the UART HELLO: the build version
// (app/version.hpp) and the CRC-32 of the flash image as 8 lower-case
// hexadecimal digits, for example "0.1.1+gffbadfb-dirty.9d7bb1d7". The C5
// compares it with the identity of the image it carries, so any change of the
// binary shows, also between builds of one modified tree. The image cannot
// carry its own hash, so the CRC is taken at run time. scripts/ag32_release.sh
// computes the same string from the .bin.
//
// The first call hashes the image (about 80 KB, a few milliseconds); later
// calls return the same string.
const char* firmware_identity();

// At most VERSION_MAX_BYTES of the HELLO version field.
constexpr std::size_t FIRMWARE_IDENTITY_MAX_BYTES = 32U;

} // namespace ft::app
