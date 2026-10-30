// AG32 SRAM flash loader (docs/FIRMWARE_UPDATE.md). The C5 loads this image
// over SWD and drives it through the mailbox in loader/flash_loader_mailbox.hpp.
//
// It is freestanding: no SDK, no interrupts, no clock setup. The hart is halted
// out of reset, so the system runs on HSI and nothing else uses the flash
// controller. The register sequences follow the SDK flash.c.

#include "loader/flash_loader_mailbox.hpp"

#include <cstdint>

namespace {

using namespace ft::loader;

// Flash controller (SDK flash.h).
constexpr std::uint32_t FLASH_REGS = 0x40001000U;
constexpr std::uint32_t FLASH_KEYR = FLASH_REGS + 0x04U;
constexpr std::uint32_t FLASH_SR = FLASH_REGS + 0x0CU;
constexpr std::uint32_t FLASH_CR = FLASH_REGS + 0x10U;
constexpr std::uint32_t FLASH_AR = FLASH_REGS + 0x14U;
constexpr std::uint32_t FLASH_READ_CTRL = FLASH_REGS + 0x2CU;

// SDK FLASH_FlexRead encoding: cmd 7:0, data bytes 15:8, dummy bytes 23:16,
// has address bit 31.
constexpr std::uint32_t READ_CTRL_SFDP = 0x8001045AU;
constexpr std::uint32_t SFDP_ADDRESS = 0x34U;

constexpr std::uint32_t SR_BSY = 1U << 0U;
constexpr std::uint32_t SR_PGERR = 1U << 2U;
constexpr std::uint32_t SR_WRPRTERR = 1U << 4U;
constexpr std::uint32_t SR_EOP = 1U << 5U;
constexpr std::uint32_t SR_ERRORS = SR_PGERR | SR_WRPRTERR;

constexpr std::uint32_t CR_PG = 1U << 0U;
constexpr std::uint32_t CR_SER = 1U << 1U;
constexpr std::uint32_t CR_STRT = 1U << 6U;
constexpr std::uint32_t CR_LOCK = 1U << 7U;
constexpr std::uint32_t CR_READ = 1U << 14U;
constexpr std::uint32_t CR_FASTPG = 1U << 15U;

constexpr std::uint32_t KEY1 = 0x45670123U;
constexpr std::uint32_t KEY2 = 0xCDEF89ABU;

// System clock control (SDK system.h): the high SCLK divider sets how long
// FLASH_Start waits before STRT.
constexpr std::uint32_t SYS_CLK_CNTL = 0x0300000CU;

volatile std::uint32_t& reg(std::uint32_t address) {
    return *reinterpret_cast<volatile std::uint32_t*>(address);
}

volatile Mailbox& mailbox() {
    return *reinterpret_cast<volatile Mailbox*>(MAILBOX_ADDRESS);
}

std::uint32_t mcycle() {
    std::uint32_t value = 0U;
    asm volatile("csrr %0, mcycle" : "=r"(value));
    return value;
}

void wait_not_busy() {
    while ((reg(FLASH_SR) & SR_BSY) != 0U) {
    }
}

// SDK FLASH_Start: let the flash go idle before STRT. The SDK aligns it to 64
// bytes so the STRT store is not fetched mid-access; kept for the same reason.
__attribute__((aligned(64), noinline)) void flash_start() {
    const std::uint32_t divider = (reg(SYS_CLK_CNTL) >> 8U) & 0xFU;
    const std::uint32_t start = mcycle();
    while (mcycle() - start < divider * 256U) {
    }
    reg(FLASH_CR) |= CR_STRT;
}

bool in_flash(std::uint32_t address, std::uint32_t length) {
    return address >= FLASH_BASE && length <= FLASH_BYTES && address - FLASH_BASE <= FLASH_BYTES - length;
}

// Takes the error flags and clears them (write 1 to clear).
std::uint32_t take_errors() {
    const std::uint32_t errors = reg(FLASH_SR) & SR_ERRORS;
    reg(FLASH_SR) = errors | SR_EOP;
    return errors;
}

Status erase(std::uint32_t address, std::uint32_t length) {
    if (length == 0U || !in_flash(address, length)) return STATUS_BAD_RANGE;

    const std::uint32_t first = address & ~(SECTOR_BYTES - 1U);
    const std::uint32_t end = address + length;
    for (std::uint32_t sector = first; sector < end; sector += SECTOR_BYTES) {
        reg(FLASH_AR) = sector;
        reg(FLASH_CR) |= CR_SER;
        flash_start();
        wait_not_busy();
        reg(FLASH_CR) &= ~CR_SER;
    }
    return take_errors() == 0U ? STATUS_OK : STATUS_FLASH_ERROR;
}

Status program(std::uint32_t address, std::uint32_t length) {
    if (length == 0U || length > BUFFER_BYTES || ((address | length) & 3U) != 0U || !in_flash(address, length))
        return STATUS_BAD_RANGE;

    // SDK FLASH_FastProgram: in fast program mode the controller takes words
    // back to back; BSY is checked only after FASTPG is cleared.
    const auto* source = reinterpret_cast<const volatile std::uint32_t*>(BUFFER_ADDRESS);
    auto*       target = reinterpret_cast<volatile std::uint32_t*>(address);
    reg(FLASH_CR) |= CR_PG | CR_FASTPG;
    for (std::uint32_t word = 0U; word < length / 4U; word++) target[word] = source[word];
    reg(FLASH_CR) &= ~(CR_PG | CR_FASTPG);
    wait_not_busy();

    return take_errors() == 0U ? STATUS_OK : STATUS_FLASH_ERROR;
}

Status crc32(std::uint32_t address, std::uint32_t length, std::uint32_t& result) {
    if (!in_flash(address, length)) return STATUS_BAD_RANGE;

    const auto*   data = reinterpret_cast<const volatile std::uint8_t*>(address);
    std::uint32_t crc = 0xFFFFFFFFU;
    for (std::uint32_t index = 0U; index < length; index++) {
        crc ^= data[index];
        for (int bit = 0; bit < 8; bit++) crc = (crc >> 1U) ^ (0xEDB88320U & (0U - (crc & 1U)));
    }
    result = ~crc;
    return STATUS_OK;
}

void serve(volatile Mailbox& box) {
    const std::uint32_t command = box.command;
    const std::uint32_t address = box.address;
    const std::uint32_t length = box.length;
    std::uint32_t       result = 0U;
    Status              status = STATUS_BAD_COMMAND;

    switch (command) {
    case COMMAND_ERASE:
        status = erase(address, length);
        break;
    case COMMAND_PROGRAM:
        status = program(address, length);
        break;
    case COMMAND_CRC32:
        status = crc32(address, length, result);
        break;
    default:
        break;
    }
    if (status == STATUS_FLASH_ERROR) result = reg(FLASH_SR);

    box.result = result;
    box.status = status;
    // The C5 polls command, so it is cleared last.
    asm volatile("fence" ::: "memory");
    box.command = COMMAND_NONE;
}

} // namespace

extern "C" [[noreturn]] void loader_main() {
    volatile Mailbox& box = mailbox();

    // FLASH_Unlock: the key sequence only works while the controller is locked.
    if ((reg(FLASH_CR) & CR_LOCK) != 0U) {
        reg(FLASH_KEYR) = KEY1;
        reg(FLASH_KEYR) = KEY2;
    }
    take_errors();

    // The hart stopped before the boot ROM ran, and the ROM is what normally
    // sets up the flash interface. The same set-up as AGaMEMnon's SWD flash
    // path (docs/flashboot/flash_controller.md there): a flex read of the
    // SFDP parameter at 0x34 (command 0x5A, 4 data bytes, 1 dummy byte).
    reg(FLASH_READ_CTRL) = READ_CTRL_SFDP;
    reg(FLASH_AR) = SFDP_ADDRESS;
    reg(FLASH_CR) |= CR_READ;
    flash_start();
    wait_not_busy();
    reg(FLASH_CR) &= ~CR_READ;
    take_errors();

    box.command = COMMAND_NONE;
    box.version = MAILBOX_VERSION;
    asm volatile("fence" ::: "memory");
    box.ready = READY_MAGIC;

    while (true) {
        if (box.command != COMMAND_NONE) serve(box);
    }
}
