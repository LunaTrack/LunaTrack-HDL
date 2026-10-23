#pragma once

#include <cstdint>

#include "clock/xclk_controller.hpp"

namespace ft::hw_test {

// Levels of the FPGA-to-MCU signals plus the C5 READY line, sampled together.
struct BoardSignals {
    bool         capture_status = false;
    bool         ahb_ovf = false;
    std::uint8_t cambuf_toggles = 0U; // GPIO4 bits 1-3, shifted down to bits 0-2.
    bool         c5_ready = false;

    bool operator==(const BoardSignals& other) const {
        return this->capture_status == other.capture_status && this->ahb_ovf == other.ahb_ovf
               && this->cambuf_toggles == other.cambuf_toggles && this->c5_ready == other.c5_ready;
    }

    bool operator!=(const BoardSignals& other) const {
        return !(*this == other);
    }
};

// Stage 1 board bring-up: the AG32 alone with the production bitstream loaded.
// Reports the reset cause and clock tree on UART0, configures the camera XCLK,
// holds capture stopped and prints a one-second heartbeat of the FPGA status lines.
class HwTest {
public:
    // Never returns: the heartbeat loop runs until reset.
    [[noreturn]] void run();

private:
    // Puts the FPGA status lines and the C5 READY line in input mode and drives
    // capture_ctrl LOW, so the FPGA pipeline stays stopped for the whole test.
    void configure_gpio();

    void report_reset_cause();
    void report_clocks();
    void report_signals(std::uint32_t uptime_s, const BoardSignals& signals);

    BoardSignals read_signals() const;

    clock::XclkController xclk_controller {};

    // Number of heartbeat samples whose signals differed from the previous sample.
    // With capture stopped every status line must stay constant, so this stays 0.
    std::uint32_t signal_changes = 0U;
};

} // namespace ft::hw_test
