#pragma once

#include <cstddef>
#include <cstdint>

#include "hw_test/gc0308_types.hpp"
#include "hw_test/sccb_bus.hpp"

namespace ft::hw_test {

// GC0308 bring-up driver: soft reset, the esp32-camera default table, then the
// settings logic/rtl/dvp.sv needs (Y only, VSYNC and HREF active high, free-running
// PCLK, 224x224 output), with register read-back and a timing report on UART0.
// Page switches change only bit 0 of 0xFE, as the mainline Linux driver does.
class Gc0308 {
public:
    // 7-bit SCCB address (0x42 write / 0x43 read) and the page 0 register 0x00 ID.
    static constexpr std::uint8_t ADDRESS = 0x21U;
    static constexpr std::uint8_t CHIP_ID = 0x9BU;

    explicit Gc0308(SccbBus& bus) : bus(bus) {}

    // Reads page 0 register 0x00. A responding GC0308 returns CHIP_ID.
    SccbStatus read_chip_id(std::uint8_t& id);

    // Full initialization. Returns false on the first SCCB failure; register
    // mismatches after write are reported but do not fail the call, because some
    // registers read back differently by design.
    bool configure();

    // Prints the format, sync, clock and window registers and the frame timing
    // they imply for the given sensor clock (XCLK).
    void report(std::uint32_t xclk_hz);

private:
    SccbStatus write(std::uint8_t reg, std::uint8_t value);
    SccbStatus read(std::uint8_t reg, std::uint8_t& value);
    SccbStatus select_page(std::uint8_t page);

    bool write_table(const RegValue* table, std::size_t count);

    // Re-reads every table entry, following its page switches from start_page,
    // prints the first mismatches and returns how many there were.
    std::uint32_t verify_table(const RegValue* table, std::size_t count, std::uint8_t start_page);

    SccbBus& bus;
};

} // namespace ft::hw_test
