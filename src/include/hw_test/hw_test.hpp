#pragma once

#include <cstdint>

#include "clock/xclk_controller.hpp"
#include "hw_test/capture_test.hpp"
#include "hw_test/console.hpp"
#include "hw_test/link_test.hpp"
#include "hw_test/sccb_bus.hpp"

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

// Board bring-up with the production bitstream loaded. Stage 1 reports the reset
// cause and clock tree on UART0 and configures the camera XCLK. Stage 2 brings up
// SCCB and every GC0308 found on DVP0..2. Capture stays stopped except while the
// console's stage 3 capture command runs, and a one-second heartbeat of the FPGA
// status lines follows.
class HwTest {
public:
    // Captures copy DVP2 (FPC1, TCA9546A channel 2) until the console selects
    // another stream, and the mux is left on its channel.
    static constexpr std::uint8_t CAMERA_STREAM = 2U;

    // Never returns: the heartbeat loop runs until reset.
    [[noreturn]] void run();

private:
    // Puts the FPGA status lines and the C5 READY line in input mode and drives
    // capture_ctrl LOW, so the FPGA pipeline stays stopped until a capture command.
    void configure_gpio();

    // Stage 2: releases JTDI, checks the TCA9546A mux, probes each mux channel for a
    // GC0308 and configures every one found, with register read-back.
    void run_camera_stage();

    void report_reset_cause();
    void report_clocks();
    void report_signals(std::uint32_t uptime_s, const BoardSignals& signals);

    BoardSignals read_signals() const;

    clock::XclkController xclk_controller {};
    SccbBus               sccb {};
    CaptureTest           capture { CAMERA_STREAM };
    LinkTest              link {};
    Console               console { this->sccb, this->capture, this->link };

    // Number of heartbeat samples whose signals differed from the previous sample.
    // With capture stopped every status line must stay constant, so this stays 0.
    std::uint32_t signal_changes = 0U;
};

} // namespace ft::hw_test
