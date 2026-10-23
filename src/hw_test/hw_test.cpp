#include "hw_test/hw_test.hpp"

#include <board.h>
#include <system.h>
#include <util.h>

#include <cstdio>

#include "assertions/assertion_handler.hpp"
#include "transport/transport_types.hpp"

namespace ft::hw_test {

namespace {

using transport::GPIO4_CAPTURE_STATUS;
using transport::GPIO4_CHUNK_MASK;
using transport::GPIO9_AHB_OVF;
using transport::GPIO9_CAPTURE_CTRL;

// The production application requests this XCLK; the test checks the same value.
constexpr std::uint32_t XCLK_MHZ = 20U;

// C5 READY is GPIO3 bit 0 (package pin 44), an input to the AG32.
constexpr std::uint8_t GPIO3_C5_READY = 0x01U;

constexpr std::uint32_t HEARTBEAT_MS = 1000U;

// Reset-cause flags in SYS->RST_CNTL, printed by report_reset_cause().
struct ResetFlag {
    std::uint32_t mask;
    const char*   name;
};

// The SDK flags are signed int shifts (LPWR is 1 << 31), so cast them to the register type.
constexpr ResetFlag RESET_FLAGS[] = {
    { (std::uint32_t) SYS_RSTF_POR, "POR" },   { (std::uint32_t) SYS_RSTF_PIN, "PIN" },
    { (std::uint32_t) SYS_RSTF_EXT, "EXT" },   { (std::uint32_t) SYS_RSTF_SFT, "SFT" },
    { (std::uint32_t) SYS_RSTF_IWDG, "IWDG" }, { (std::uint32_t) SYS_RSTF_WDOG, "WDOG" },
    { (std::uint32_t) SYS_RSTF_LPWR, "LPWR" },
};

} // namespace

void HwTest::run() {
    // board_init() loads nothing new: the logic is already configured by the boot ROM.
    // It sets the SYSCLK PLL, the interrupt controller and the UART0 logger.
    board_init();

    // board_init() turns GPIO4 bits 1-4 into outputs for the SDK demo board LEDs.
    // On this board they are FPGA-to-MCU status lines, so return them to inputs first.
    this->configure_gpio();

    std::printf("\n\n===== facial_v2 hw-test: stage 1 (AG32 + production bitstream) =====\n");

    this->report_reset_cause();
    this->report_clocks();

    // The cameras cannot run without XCLK, so a failure here ends the test.
    const clock::XclkStatus xclk_status = this->xclk_controller.configure(XCLK_MHZ);
    ASSERT_MSG(xclk_status == clock::XclkStatus::OK, "failed to configure camera XCLK");

    // XclkController::configure() moved SYSCLK through HSI and back; confirm it returned.
    std::printf("SYSCLK after XCLK setup: %u Hz\n", (unsigned) SYS_GetSysClkFreq());
    std::printf("capture_ctrl held LOW. Expect every status line at 0 and no changes.\n\n");

    BoardSignals  previous = this->read_signals();
    std::uint32_t uptime_s = 0U;

    while (true) {
        const BoardSignals signals = this->read_signals();

        if (signals != previous) this->signal_changes++;

        previous = signals;

        this->report_signals(uptime_s, signals);

        UTIL_IdleMs(HEARTBEAT_MS);
        uptime_s++;
    }
}

void HwTest::configure_gpio() {
    SYS_EnableAPBClock(APB_MASK_GPIO3);
    SYS_EnableAPBClock(APB_MASK_GPIO4);
    SYS_EnableAPBClock(APB_MASK_GPIO9);

    GPIO_SetInput(GPIO3, GPIO3_C5_READY);
    GPIO_SetInput(GPIO4, GPIO4_CHUNK_MASK | GPIO4_CAPTURE_STATUS);
    GPIO_SetInput(GPIO9, GPIO9_AHB_OVF);

    // Set the level before the direction so capture_ctrl never glitches HIGH.
    GPIO_SetLow(GPIO9, GPIO9_CAPTURE_CTRL);
    GPIO_SetOutput(GPIO9, GPIO9_CAPTURE_CTRL);
}

void HwTest::report_reset_cause() {
    const std::uint32_t reset_control = SYS->RST_CNTL;

    std::printf("Reset cause (RST_CNTL 0x%08x):", (unsigned) reset_control);

    for (const ResetFlag& flag : RESET_FLAGS) {
        if ((reset_control & flag.mask) != 0U) std::printf(" %s", flag.name);
    }

    std::printf("\n");

    // Clear the flags so the next reset reports only its own cause.
    SYS_ClearResetFlags();
}

void HwTest::report_clocks() {
    std::printf("HSE: %u Hz, PLL: %u Hz, SYSCLK: %u Hz, PCLK: %u Hz\n",
                (unsigned) SYS_GetHSEFreq(),
                (unsigned) SYS_GetPLLFreq(),
                (unsigned) SYS_GetSysClkFreq(),
                (unsigned) SYS_GetPclkFreq());
}

void HwTest::report_signals(std::uint32_t uptime_s, const BoardSignals& signals) {
    std::printf("[%5us] capture_status=%u ahb_ovf=%u cambuf=%u%u%u c5_ready=%u changes=%u\n",
                (unsigned) uptime_s,
                signals.capture_status ? 1U : 0U,
                signals.ahb_ovf ? 1U : 0U,
                ((unsigned) signals.cambuf_toggles >> 2U) & 1U,
                ((unsigned) signals.cambuf_toggles >> 1U) & 1U,
                (unsigned) signals.cambuf_toggles & 1U,
                signals.c5_ready ? 1U : 0U,
                (unsigned) this->signal_changes);
}

BoardSignals HwTest::read_signals() const {
    const std::uint8_t gpio4 = GPIO_GetValue(GPIO4, GPIO4_CHUNK_MASK | GPIO4_CAPTURE_STATUS);

    BoardSignals signals;

    signals.capture_status = (gpio4 & GPIO4_CAPTURE_STATUS) != 0U;
    signals.cambuf_toggles = (std::uint8_t) (((unsigned) gpio4 & GPIO4_CHUNK_MASK) >> 1U);
    signals.ahb_ovf = (GPIO_GetValue(GPIO9, GPIO9_AHB_OVF) & GPIO9_AHB_OVF) != 0U;
    signals.c5_ready = (GPIO_GetValue(GPIO3, GPIO3_C5_READY) & GPIO3_C5_READY) != 0U;

    return signals;
}

} // namespace ft::hw_test
