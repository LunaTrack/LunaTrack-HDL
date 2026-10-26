#include "app/build_identity.hpp"

#include <array>
#include <cstdint>
#include <cstdio>

#include "app/version.hpp"

// The flash image as the .bin holds it (linker/sram_fpga_reserved.ld).
// NOLINTBEGIN(bugprone-reserved-identifier, readability-identifier-naming): linker symbol names
extern "C" const std::uint8_t __boot_addr[];
extern "C" const std::uint8_t __flash_image_end[];
// NOLINTEND(bugprone-reserved-identifier, readability-identifier-naming)

namespace ft::app {

namespace {

// CRC-32 (IEEE 802.3, as zlib.crc32), table driven.
constexpr std::uint32_t CRC32_POLYNOMIAL = 0xEDB88320U;
constexpr std::uint32_t CRC32_INITIAL = 0xFFFFFFFFU;

constexpr std::array<std::uint32_t, 256> make_crc32_table() {
    std::array<std::uint32_t, 256> table {};
    for (std::uint32_t index = 0U; index < table.size(); index++) {
        std::uint32_t value = index;
        for (int bit = 0; bit < 8; bit++) value = (value & 1U) != 0U ? (value >> 1U) ^ CRC32_POLYNOMIAL : value >> 1U;
        table[index] = value;
    }
    return table;
}

constexpr std::array<std::uint32_t, 256> CRC32_TABLE = make_crc32_table();

std::uint32_t image_crc32() {
    std::uint32_t crc = CRC32_INITIAL;
    for (const std::uint8_t* byte = __boot_addr; byte < __flash_image_end; byte++)
        crc = CRC32_TABLE[(crc ^ *byte) & 0xFFU] ^ (crc >> 8U);
    return crc ^ CRC32_INITIAL;
}

} // namespace

const char* firmware_identity() {
    static char identity[FIRMWARE_IDENTITY_MAX_BYTES + 1U] = {};

    if (identity[0] == '\0')
        std::snprintf(identity, sizeof(identity), "%s.%08lx", FT_FIRMWARE_VERSION, (unsigned long) image_crc32());
    return identity;
}

} // namespace ft::app
