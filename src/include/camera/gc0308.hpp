#pragma once

#include <cstddef>
#include <cstdint>

#include "camera/gc0308_types.hpp"
#include "camera/sccb_bus.hpp"

namespace ft::camera {

// Result of Gc0308::configure(). OK is the only success value.
enum class Gc0308Result : std::uint8_t {
    OK,
    SCCB_FAILED,  // A register write or the soft reset failed on the bus.
    VERIFY_FAILED // A format, sync, clock or window setting did not read back.
};

// GC0308 driver: soft reset, the esp32-camera default table, then the settings
// logic/rtl/dvp.sv needs (Y only, VSYNC and HREF active high, free-running PCLK,
// 224x224 output), with register read-back and a timing report in the log. Page
// switches change only bit 0 of 0xFE, as the mainline Linux driver does. The caller
// selects the camera's TCA9546A channel first.
class Gc0308 {
public:
    // 7-bit SCCB address (0x42 write / 0x43 read) and the page 0 register 0x00 ID.
    static constexpr std::uint8_t ADDRESS = 0x21U;
    static constexpr std::uint8_t CHIP_ID = 0x9BU;

    explicit Gc0308(SccbBus& bus) : bus(bus) {}

    // Reads page 0 register 0x00. A responding GC0308 returns CHIP_ID.
    SccbStatus read_chip_id(std::uint8_t& id);

    // Full initialization: soft reset, default table, our overrides and their
    // read-back. Register mismatches of the default table are logged but do not
    // fail it, because the AEC and AWB rewrite some of those registers.
    Gc0308Result configure();

    // Logs the format, sync, clock and window registers and the frame timing they
    // imply for the given sensor clock (XCLK).
    void report(std::uint32_t xclk_hz);

    // Register access on the current page, and page selection.
    SccbStatus write(std::uint8_t reg, std::uint8_t value);
    SccbStatus read(std::uint8_t reg, std::uint8_t& value);
    SccbStatus select_page(std::uint8_t page);

    // Writes one table entry. An entry for 0xFE goes through select_page(), so it
    // changes only the page bit.
    SccbStatus write_entry(const RegValue& entry);

private:
    bool write_table(const RegValue* table, std::size_t count);

    // Re-reads every table entry, following its page switches from start_page,
    // logs the first mismatches and returns how many there were.
    std::uint32_t verify_table(const RegValue* table, std::size_t count, std::uint8_t start_page);

    SccbBus& bus;
};

// The register work of Gc0308::configure() in steps of one register operation, for
// a camera that is set up again while the others capture. The caller selects the
// camera's TCA9546A channel before every step.
class Gc0308Setup {
public:
    enum class Progress : std::uint8_t {
        WORKING,
        DONE,
        SCCB_FAILED,  // A register access failed on the bus.
        VERIFY_FAILED // A format, sync, clock or window setting did not read back.
    };

    explicit Gc0308Setup(Gc0308& sensor) : sensor(sensor) {}

    // Begins again with the soft reset.
    void start();

    // Runs the next step. pause_ms is the time the sensor needs before the one after.
    Progress step(std::uint32_t& pause_ms);

private:
    Gc0308&     sensor;
    bool        reset_done = false;
    bool        page_selected = false;
    std::size_t section = 0U; // table being written or read back
    std::size_t index = 0U;   // entry in it
};

} // namespace ft::camera
