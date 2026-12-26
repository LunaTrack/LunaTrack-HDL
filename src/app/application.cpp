#include "app/application.hpp"

#include <array>

#include <board.h>
#include <system.h>
#include <util.h>

#include "app/build_identity.hpp"
#include "assertions/assertion_handler.hpp"
#include "log/log_ring.hpp"

namespace ft::app {

namespace {

// Reset cause codes of the UART HELLO.
constexpr std::uint8_t RESET_POWER_ON = 0U;
constexpr std::uint8_t RESET_PIN = 1U;
constexpr std::uint8_t RESET_WATCHDOG = 2U;
constexpr std::uint8_t RESET_SOFTWARE = 3U;
constexpr std::uint8_t RESET_OTHER = 0xFFU;

// Last word of the FPGA-owned SRAM. The MCU never writes it; its power-on content is
// random and the capture pipeline rewrites it, so it varies between boots.
constexpr std::uint32_t FPGA_SRAM_LAST_WORD = 0x2001FFFCU;

// The cycle counter runs at SYSCLK, which the XCLK setup leaves unchanged. The
// 64-bit count gives milliseconds that wrap after 49 days rather than 71 minutes.
std::uint32_t cycles_per_ms = 0U;

std::uint32_t uptime_ms() {
    return cycles_per_ms != 0U ? (std::uint32_t) (UTIL_GetMcycle() / cycles_per_ms) : 0U;
}

// Reads and clears the reset flags. The SDK flags are signed int shifts (LPWR is
// 1 << 31), so they are cast to the register type.
std::uint8_t take_reset_cause() {
    const std::uint32_t flags = SYS->RST_CNTL;
    SYS_ClearResetFlags();

    if ((flags & (std::uint32_t) SYS_RSTF_POR) != 0U) return RESET_POWER_ON;
    if ((flags & ((std::uint32_t) SYS_RSTF_IWDG | (std::uint32_t) SYS_RSTF_WDOG)) != 0U) return RESET_WATCHDOG;
    if ((flags & (std::uint32_t) SYS_RSTF_SFT) != 0U) return RESET_SOFTWARE;
    if ((flags & ((std::uint32_t) SYS_RSTF_PIN | (std::uint32_t) SYS_RSTF_EXT)) != 0U) return RESET_PIN;
    return RESET_OTHER;
}

// A boot identifier that differs between boots: the cycle counter after the camera
// bring-up, whose SCCB timing varies, mixed with FPGA SRAM content. Never zero.
std::uint32_t make_boot_id() {
    const volatile std::uint32_t* fpga_word = reinterpret_cast<const volatile std::uint32_t*>(FPGA_SRAM_LAST_WORD);
    std::uint32_t                 mixed = (std::uint32_t) UTIL_GetMcycle() ^ (*fpga_word * 0x9E3779B9U);
    mixed ^= mixed >> 16U;
    mixed *= 0x85EBCA6BU;
    mixed ^= mixed >> 13U;
    return mixed != 0U ? mixed : 1U;
}

// The main loop that drains the log does not run until the cameras are up, and
// their bring-up logs more than the 2 KB ring holds. Until then each line goes
// out over UART1 as soon as it is written; the C5 listens before it releases
// the AG32 from reset.
void send_log_now(void* context) {
    auto&                                                    transport = *static_cast<transport::TransportService*>(context);
    log::LogLine                                             line;
    std::array<std::uint8_t, transport::CONTROL_MAX_PAYLOAD> payload {};

    while (log::ring().pop(line)) {
        transport.send_unsolicited_now(transport::ControlType::LOG,
                                       payload.data(),
                                       CaptureControl::encode_log(line, payload.data()));
    }
}

// A failed assertion parks the core, and a release build prints nothing on
// UART0. Its reason goes to the C5 as an error line instead, sent at once: the
// main loop that would send it never runs again. The C5 then sees the AG32 stop
// answering and resets it.
void report_failure(const assertions::AssertionInfo& info, void* context) {
    const char* file = info.file != nullptr ? info.file : "unknown";

    // The file name only; the build's paths do not help and cost line room.
    for (const char* cursor = file; *cursor != '\0'; ++cursor)
        if (*cursor == '/' || *cursor == '\\') file = cursor + 1;

    LOG_ERROR("halted: %s (%s) at %s:%u",
              info.msg != nullptr ? info.msg : "",
              info.expr != nullptr ? info.expr : "unknown assertion",
              file,
              (unsigned) info.line);
    send_log_now(context);
}

} // namespace

int Application::run() {
    // Bring up the board clocks and pins before any peripheral is configured.
    board_init();
    const std::uint8_t reset_cause = take_reset_cause();

    // The log goes to the C5 over UART1; debug builds also print it on UART0.
    cycles_per_ms = SYS_GetSysClkFreq() / 1000U;
    log::ring().set_clock(uptime_ms);
#ifdef SDK_DEBUG
    log::ring().set_uart0_mirror(true);
#endif
    // Hashes the flash image once, at boot, so HELLO answers at once later.
    LOG_INFO("LunaTrack AG32 %s, reset cause %u", firmware_identity(), (unsigned) reset_cause);

    // The cameras run from the XCLK of the default configuration (24.615 MHz,
    // 640 MHz PLL / 26). Without it they cannot run.
    const camera::CaptureConfig defaults {};
    const clock::XclkStatus     xclk_status = this->xclk_controller.configure_khz((std::uint32_t) defaults.global.xclk_khz);
    ASSERT_MSG(xclk_status == clock::XclkStatus::OK, "failed to configure camera XCLK");

    // The transport first: it returns the GPIO lines board_init() made outputs for
    // the SDK demo board (GPIO4 bits 1-4 are FPGA status inputs here) to inputs, and
    // starts UART1. Requests are not served until the main loop runs.
    this->transport_service.initialize();
    assertions::AssertionHandler::set_reporter(report_failure, &this->transport_service);
    log::ring().set_sink(send_log_now, &this->transport_service);
    send_log_now(&this->transport_service);

    // IR LEDs off until the policy turns them on; then the cameras, which block for
    // about a second. A camera that fails is reported to the C5 as faulted.
    this->ir_led.initialize((std::uint32_t) defaults.global.led_pwm_hz);
    this->camera_service.initialize(defaults, this->xclk_controller.xclk_hz());
    log::ring().set_sink(nullptr, nullptr);

    // The control handler goes live with the first poll, which announces BOOTED.
    this->capture_control.initialize(make_boot_id(), reset_cause, defaults);

    // A camera that failed its bring-up does not hold up the others.
    this->follow_cameras();
    this->transport_service.set_control_handler(this->capture_control);
    LOG_INFO("ready");

    // The record sender must run again before a chunk queue fills up, so every pass is
    // short: one transport step and at most one SCCB access. Control bytes that arrive
    // during a pass wait in the UART1 receive ring.
    while (true) {
        this->transport_service.poll();
        this->follow_cameras();
        this->camera_service.poll(uptime_ms());
        this->capture_control.supply_camera_parameters();
        this->capture_control.poll_watchdog(uptime_ms());
        this->capture_control.update_leds(this->transport_service.status().capture_state);
        this->ir_led.poll(uptime_ms());
    }
}

void Application::follow_cameras() {
    const std::uint8_t silent = this->transport_service.take_silent_cameras();
    const std::uint8_t resumed = this->transport_service.take_resumed_cameras();
    const bool         timing_changed = this->capture_control.take_timing_change();

    for (std::size_t camera = 0U; camera < transport::TRANSPORT_STREAM_COUNT; ++camera) {
        if ((silent & (1U << camera)) != 0U) this->camera_service.report_silent(camera, uptime_ms());
        if ((resumed & (1U << camera)) != 0U) this->camera_service.report_streaming(camera, uptime_ms());
        if (timing_changed) this->transport_service.set_silence_limit(camera, this->capture_control.silence_limit_us(camera));
    }

    // Only a change reaches the GPIOs.
    const bool         running = this->transport_service.status().capture_state == transport::CaptureState::RUNNING;
    const std::uint8_t out = this->camera_service.cameras_out(running);
    if (out != this->transport_service.camera_mask()) this->transport_service.set_camera_mask(out);
}

} // namespace ft::app
