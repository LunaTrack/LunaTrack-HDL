#pragma once

#include <cstdint>

// SRAM flash loader interface (docs/FIRMWARE_UPDATE.md, "Flash loader").
//
// The C5 halts the AG32 hart, writes the loader image to LOADER_BASE through
// the debug system bus and resumes the hart at LOADER_BASE. The loader then
// serves commands through the mailbox below until the next reset. The C5
// repository mirrors these values in its swd_programmer component; keep both
// in step and bump MAILBOX_VERSION on any change.
//
// SRAM layout, all within the MCU half of SRAM (the upper 64 KiB from
// 0x20010000 belongs to the FPGA writer and is never touched):
//   0x20000000  loader image (code, data, bss), at most 8 KiB
//   0x20002000  mailbox
//   0x20003000  data buffer, BUFFER_BYTES
//   0x20005000  top of the loader stack (grows down to 0x20004000)

namespace ft::loader {

constexpr std::uint32_t LOADER_BASE = 0x20000000U;
constexpr std::uint32_t LOADER_MAX_BYTES = 0x2000U;
constexpr std::uint32_t MAILBOX_ADDRESS = 0x20002000U;
constexpr std::uint32_t BUFFER_ADDRESS = 0x20003000U;
constexpr std::uint32_t BUFFER_BYTES = 0x1000U;
constexpr std::uint32_t STACK_TOP = 0x20005000U;

// "FV2L" in memory order, written to Mailbox::ready once the loader polls.
constexpr std::uint32_t READY_MAGIC = 0x4C325646U;
constexpr std::uint32_t MAILBOX_VERSION = 1U;

// The flash range commands may touch: the 1 MiB main flash. The option bytes
// at 0x81000000 are outside it, so no command can reach them.
constexpr std::uint32_t FLASH_BASE = 0x80000000U;
constexpr std::uint32_t FLASH_BYTES = 0x100000U;
constexpr std::uint32_t SECTOR_BYTES = 0x1000U;

// Mailbox words are 32-bit, so the enums are too.
enum Command : std::uint32_t { // NOLINT(performance-enum-size)
    COMMAND_NONE = 0U,
    // Erase every 4 KiB sector that [address, address + length) touches.
    COMMAND_ERASE = 1U,
    // Program length bytes from the data buffer to address. address and length
    // are multiples of 4; length is at most BUFFER_BYTES. The range must be
    // erased.
    COMMAND_PROGRAM = 2U,
    // CRC-32 (IEEE 802.3: reflected 0xEDB88320, initial and final value
    // 0xFFFFFFFF) of [address, address + length) into result.
    COMMAND_CRC32 = 3U,
};

enum Status : std::uint32_t { // NOLINT(performance-enum-size)
    STATUS_OK = 0U,
    STATUS_BAD_COMMAND = 1U,
    STATUS_BAD_RANGE = 2U,
    STATUS_FLASH_ERROR = 3U, // PGERR or WRPRTERR; result holds the FLASH->SR value
    STATUS_PENDING = 0xFFFFFFFFU,
};

// The C5 writes address, length and status = STATUS_PENDING, then command
// last. The loader runs the command, writes result and status, then clears
// command; the C5 polls command until it reads COMMAND_NONE.
struct Mailbox {
    std::uint32_t ready;   // READY_MAGIC once the loader serves commands
    std::uint32_t version; // MAILBOX_VERSION
    std::uint32_t command;
    std::uint32_t status;
    std::uint32_t address;
    std::uint32_t length;
    std::uint32_t result;
};

static_assert(sizeof(Mailbox) == 28U, "the C5 relies on the mailbox layout");

} // namespace ft::loader
