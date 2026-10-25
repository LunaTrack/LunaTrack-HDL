#include "hw_test/hw_test.hpp"

#include <board.h>
#include <system.h>
#include <util.h>

#include <cstdio>

#include "assertions/assertion_handler.hpp"
#include "camera/gc0308.hpp"
#include "log/log_ring.hpp"
#include "transport/internal/transport_backend.hpp"
#include "transport/transport_types.hpp"

namespace ft::hw_test {

namespace {

using transport::GPIO4_CAPTURE_STATUS;
using transport::GPIO4_CHUNK_MASK;
using transport::GPIO9_AHB_OVF;
using transport::GPIO9_CAPTURE_CTRL;

// The production application requests this XCLK; the test checks the same value.
// The 320 MHz PLL divides it to 24.615 MHz (divider 13), so PCLK is about 12.3 MHz.
constexpr std::uint32_t XCLK_MHZ = 24U;

// C5 READY is GPIO3 bit 0 (package pin 44), an input to the AG32.
constexpr std::uint8_t GPIO3_C5_READY = 0x01U;

constexpr std::uint32_t HEARTBEAT_US = 1000000U;

// SCCB runs at 100 kHz for bring-up; the GC0308 allows 400 kHz.
constexpr std::uint32_t SCCB_HZ = 100000U;

// TCA9546A with A0..A2 open (100 kOhm pull-downs). Control bit n enables channel n,
// and channel n serves DVPn.
constexpr std::uint8_t MUX_ADDRESS = 0x70U;
constexpr std::uint8_t MUX_CHANNELS = 3U;
constexpr std::uint8_t CAMERA_CHANNEL = HwTest::CAMERA_STREAM;

// The GC0308 logic runs from XCLK, so give it time after XCLK starts before SCCB.
constexpr std::uint32_t CAMERA_CLOCK_SETTLE_MS = 20U;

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

    // The shared camera driver logs through the ring; the test reads it on UART0.
    log::ring().set_level(log::Level::DEBUG);
    log::ring().set_uart0_mirror(true);

    // board_init() turns GPIO4 bits 1-4 into outputs for the SDK demo board LEDs.
    // On this board they are FPGA-to-MCU status lines, so return them to inputs first.
    this->configure_gpio();

    std::printf("\n\n===== facial_v2 hw-test =====\n");
    std::printf("\n===== stage 1: AG32 and production bitstream =====\n");

    this->report_reset_cause();
    this->report_clocks();

    // The cameras cannot run without XCLK, so a failure here ends the test.
    const clock::XclkStatus xclk_status = this->xclk_controller.configure(XCLK_MHZ);
    ASSERT_MSG(xclk_status == clock::XclkStatus::OK, "failed to configure camera XCLK");

    // XclkController::configure() moved SYSCLK through HSI and back; confirm it returned.
    std::printf("SYSCLK after XCLK setup: %u Hz\n", (unsigned) SYS_GetSysClkFreq());
    std::printf("XCLK requested %u MHz, set to %u Hz\n", (unsigned) XCLK_MHZ, (unsigned) this->xclk_controller.xclk_hz());

    this->run_camera_stage();

    std::printf("===== stages 3 and 4: FPGA capture of DVP%u =====\n", (unsigned) CAMERA_STREAM);
    std::printf("capture_ctrl held LOW until 'c' or 's'. Expect every status line at 0 and no changes.\n");

    // Stage 5 takes over the GPIO lines with the same directions configure_gpio() set.
    this->link.start();

    this->console.print_help();
    std::printf("\n");

    const transport::internal::TransportBackend& clock = transport::internal::sdk_transport_backend();

    BoardSignals  previous = this->read_signals();
    std::uint32_t uptime_s = 0U;
    std::uint32_t next_heartbeat_us = clock.now_us();

    // Poll continuously: the control channel must drain the 16-byte UART1 FIFO
    // within about 170 us. Commands that run for a while (captures) pause it.
    while (true) {
        this->link.poll();
        this->console.poll();

        if ((std::int32_t) (clock.now_us() - next_heartbeat_us) < 0) continue;

        next_heartbeat_us += HEARTBEAT_US;

        const BoardSignals signals = this->read_signals();

        // The status lines change constantly while the service captures (stage 7).
        if (signals != previous && !this->link.capturing()) this->signal_changes++;

        previous = signals;

        if (this->console.heartbeat_enabled()) {
            // While the service captures (stage 7), its line replaces the signal line,
            // whose chunk toggles and capture_status change constantly then.
            if (this->link.capturing()) this->link.report_capture();
            else {
                this->link.report_capture();
                this->report_signals(uptime_s, signals);
            }
        }

        uptime_s++;
    }
}

void HwTest::run_camera_stage() {
    std::printf("\n===== stage 2: SCCB and GC0308 on DVP0..2 =====\n");

    // DVP0 PCLK is on package pin 77, which is JTDI until released. SWD uses only
    // JTMS and JTCK, so releasing JTDI keeps the debugger working.
    SYS_DisableJTDI();
    std::printf("JTDI (pin 77, DVP0 PCLK) released to user IO, SWJ_CNTL=0x%02x\n", (unsigned) SYS->SWJ_CNTL);

    UTIL_IdleMs(CAMERA_CLOCK_SETTLE_MS);
    this->sccb.init(SCCB_HZ);

    // Mux: all channels off must ACK and read back as 0.
    std::uint8_t     control = 0xFFU;
    const SccbStatus off_status = this->sccb.write_byte(MUX_ADDRESS, 0x00U);
    const SccbStatus off_read = this->sccb.read_byte(MUX_ADDRESS, control);

    std::printf("mux 0x%02X: write %s, read %s, control=0x%02X (expect 0x00)\n",
                (unsigned) MUX_ADDRESS,
                to_string(off_status),
                to_string(off_read),
                (unsigned) control);

    if (off_status != SccbStatus::OK) {
        std::printf("mux not responding; skipping the camera stage\n");
        return;
    }

    Gc0308 camera(this->sccb);

    // Probe every channel and configure each GC0308 found. Channels without a
    // camera must NACK at the GC0308 address.
    std::uint8_t cameras = 0U;

    for (std::uint8_t channel = 0U; channel < MUX_CHANNELS; channel++) {
        this->sccb.write_byte(MUX_ADDRESS, (std::uint8_t) (1U << channel));

        std::uint8_t     id = 0U;
        const SccbStatus status = camera.read_chip_id(id);

        if (status != SccbStatus::OK) {
            std::printf("ch%u: no camera (%s)\n", (unsigned) channel, to_string(status));
            continue;
        }

        std::printf("ch%u: GC0308 ID 0x%02X (%s)\n",
                    (unsigned) channel,
                    (unsigned) id,
                    id == Gc0308::CHIP_ID ? "match" : "MISMATCH");

        if (id != Gc0308::CHIP_ID) continue;

        std::printf("configuring GC0308 on ch%u\n", (unsigned) channel);

        if (camera.configure() != Gc0308Result::OK) {
            std::printf("ch%u: GC0308 configuration FAILED\n", (unsigned) channel);
            continue;
        }

        camera.report(this->xclk_controller.xclk_hz());
        cameras = (std::uint8_t) (cameras | (1U << channel));
    }

    this->capture.set_cameras(cameras);

    // Leave the mux on the default capture channel so the console adjusts that sensor.
    this->sccb.write_byte(MUX_ADDRESS, (std::uint8_t) (1U << CAMERA_CHANNEL));

    std::printf("cameras configured: 0x%X (bit n = DVPn); mux left on ch%u\n\n", (unsigned) cameras, (unsigned) CAMERA_CHANNEL);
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
