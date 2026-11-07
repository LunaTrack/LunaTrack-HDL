#include "clock/xclk_controller.hpp"

#include <board.h>
#include <fcb.h>
#include <peripherals.h>
#include <system.h>
#include <uart.h>
#include <util.h>

#include "assertions/assertion_handler.hpp"

namespace ft::clock {

namespace {

// The PLL divider registers can encode dividers up to this value.
constexpr std::uint32_t PLL_MAX_DIVIDER = 512U;
constexpr std::uint64_t HZ_PER_KHZ = 1000ULL;
constexpr std::uint32_t KHZ_PER_MHZ = 1000U;

// Highest XCLK the cameras may get: PCLK is XCLK / 2 and the FPGA constrains it to
// 14 MHz.
constexpr std::uint64_t XCLK_MAX_HZ = 28000000ULL;

// The CLKOUT4 divider for a target: the nearest integer, raised by one when that
// would exceed XCLK_MAX_HZ.
std::uint64_t choose_xclk_divider(std::uint64_t source_hz, std::uint64_t target_hz) {
    std::uint64_t divider = (source_hz + target_hz / 2U) / target_hz;
    if (divider == 0U) divider = 1U;
    if (source_hz / divider > XCLK_MAX_HZ) ++divider;
    return divider;
}

// One CLKOUT divider in register form. The divider is high + low + 2. A bypass
// encoding (high = low = 0xFF) means the divider is 1. trim is set when high != low,
// which is the case for odd dividers.
struct PllDivider {
    std::uint8_t high = 0U;
    std::uint8_t low = 0U;
    bool         trim = false;
    bool         bypass = false;
};

// Decodes the register fields into the real divider value. Returns false when the
// result is outside the PLL range. Bypass always decodes to 1.
constexpr bool decode_divider(std::uint8_t high, std::uint8_t low, bool bypass, std::uint32_t& divider) {
    if (bypass) {
        divider = 1U;
        return true;
    }

    divider = (std::uint32_t) high + (std::uint32_t) low + 2U;

    return divider <= PLL_MAX_DIVIDER;
}

// Encodes a real divider into register fields. Dividers 2 and up split evenly: high is
// divider / 2 - 1, and low takes the rest. Divider 1 is encoded as bypass. Returns false
// for 0 or for values above the PLL range.
constexpr bool encode_divider(std::uint32_t divider, PllDivider& encoded) {
    if (divider == 0U || divider > PLL_MAX_DIVIDER) return false;

    if (divider == 1U) {
        encoded.high = 0xFFU;
        encoded.low = 0xFFU;
        encoded.trim = false;
        encoded.bypass = true;

        return true;
    }

    encoded.high = (std::uint8_t) ((divider >> 1U) - 1U);
    encoded.low = (std::uint8_t) (divider - (std::uint32_t) encoded.high - 2U);
    encoded.trim = encoded.high != encoded.low;
    encoded.bypass = false;

    return true;
}

// RAII guard that makes the PLL configuration writable for its lifetime. Constructing
// it moves SYSCLK to HSI and deactivates FCB. Destroying it re-activates FCB and then
// switches SYSCLK back to the PLL, fed from the HSE oscillator. Early returns from configure() still restore
// the PLL through this destructor.
class PllAccessGuard {
public:
    PllAccessGuard() {
#ifdef LOGGER_UART
        // The logger baud rate derives from SYSCLK, so let queued output finish
        // before the switch to HSI; otherwise it leaves the pin at the wrong rate.
        while (UART_IsTxBusy(UARTx(LOGGER_UART))) {
        }
#endif

        // IMPORTANT: MUST switch to HSI clock before doing anything with FCB.
        // FCB deactivation will kill the PLL and it will make the debugger panic.
        SYS_SwitchHSIClock();

        PERIPHERAL_ENABLE(FCB, 0);
        FCB_DeActivate();

        // Poll until the FCB reports inactive, with a bound so a stuck block panics.
        int wait_polls = 0;

        while (FCB_IsActive()) {
            if (wait_polls++ > 5000) PANIC("FCB Deactivation not successful");
        }

        this->active = true;
    }

    PllAccessGuard(const PllAccessGuard&) = delete;
    PllAccessGuard& operator=(const PllAccessGuard&) = delete;

    ~PllAccessGuard() {
        if (!this->active) return;

        // IMPORTANT: MUST call FCB_Activate before enabling PLL.
        // The FPGA owns the PLL and it controls and initializes the PLL. If FCB is deactivated, the PLL will never lock.
        FCB_Activate();

        // Poll until the FCB reports active again, with a bound so a stuck block panics.
        int wait_polls = 0;

        while (!FCB_IsActive()) {
            if (wait_polls++ > 5000) PANIC("FCB Activation not successful");
        }

        // FCB is active again, so SYSCLK can safely return to the HSE-fed PLL.
        SYS_SwitchPLLClock(board_hse_source());
        PERIPHERAL_DISABLE(FCB, 0);
    }

private:
    bool active = false;
};

} // namespace

std::uint32_t XclkController::predict_khz(std::uint32_t xclk_khz) const {
    if (this->source_hz == 0U || xclk_khz == 0U) return 0U;
    const std::uint64_t divider = choose_xclk_divider(this->source_hz, (std::uint64_t) xclk_khz * HZ_PER_KHZ);
    return (std::uint32_t) ((this->source_hz / divider + HZ_PER_KHZ / 2U) / HZ_PER_KHZ);
}

std::uint32_t XclkController::predict_hz(std::uint32_t xclk_khz) const {
    if (this->source_hz == 0U || xclk_khz == 0U) return 0U;
    return (std::uint32_t) (this->source_hz / choose_xclk_divider(this->source_hz, (std::uint64_t) xclk_khz * HZ_PER_KHZ));
}

XclkStatus XclkController::configure(std::uint32_t xclk_mhz) {
    return this->configure_khz(xclk_mhz * KHZ_PER_MHZ);
}

XclkStatus XclkController::configure_khz(std::uint32_t xclk_khz) {
    // Validate the request: a zero target or an unreadable SYSCLK cannot produce an XCLK.
    const std::uint32_t sysclk_hz = SYS_GetPLLFreq();

    if (xclk_khz == 0U || sysclk_hz == 0U) return XclkStatus::INVALID_FREQUENCY;

    FCB_PLL_Typedef pll;

    PllDivider    xclk_divider;
    std::uint32_t sysclk_divider;

    std::uint64_t pll_source_hz;
    std::uint64_t divider;

    {
        // Open PLL access for the read-modify-write. The guard is released at the closing
        // brace, or earlier by an early return, and that restores FCB and SYSCLK.
        PllAccessGuard pll_access;

        // The PLL source is SYSCLK multiplied by the live CLKOUT0 divider, so read the
        // current PLL configuration and decode that divider first.
        FCB_ReadPLLConfig(&pll);

        if (!decode_divider((std::uint8_t) pll.CLKOUT0_HIGH,
                            (std::uint8_t) pll.CLKOUT0_LOW,
                            pll.CLKOUT0_BYPASS != 0U,
                            sysclk_divider)) {
            return XclkStatus::PLL_CONFIG_INVALID;
        }

        pll_source_hz = (std::uint64_t) sysclk_hz * sysclk_divider;

        // A target above the PLL source cannot be reached by an integer divider of at least 1.
        const std::uint64_t target_hz = (std::uint64_t) xclk_khz * HZ_PER_KHZ;

        if (target_hz == 0U || target_hz > pll_source_hz) {
            return XclkStatus::INVALID_FREQUENCY;
        }

        // Compute the CLKOUT4 divider as source / target, rounded to the nearest integer,
        // then encode it into the register fields.
        divider = choose_xclk_divider(pll_source_hz, target_hz);

        if (divider == 0U || divider > PLL_MAX_DIVIDER || !encode_divider((std::uint32_t) divider, xclk_divider)) {
            return XclkStatus::DIVIDER_OUT_OF_RANGE;
        }

        // Enable CLKOUT4 with the new divider and clear its cascade, delay and phase fields.
        pll.CLKDIV4_EN = 1U;
        pll.CLKOUT4_CASCADE = 0U;
        pll.CLKOUT4_DEL = 0U;
        pll.CLKOUT4_PHASE = 0U;
        pll.CLKOUT4_TRIM = xclk_divider.trim ? 1U : 0U;
        pll.CLKOUT4_BYPASS = xclk_divider.bypass ? 1U : 0U;
        pll.CLKOUT4_HIGH = xclk_divider.high;
        pll.CLKOUT4_LOW = xclk_divider.low;

        FCB_WritePLLConfig(&pll);
    }

    // Report the achieved frequency. It uses the rounded divider, so it can differ from the request.
    const std::uint64_t actual_hz = pll_source_hz / divider;

    this->achieved_hz = (std::uint32_t) actual_hz;
    this->source_hz = pll_source_hz;
    // Only dbg_printf reads this, and dbg_printf compiles to nothing without SDK_DEBUG.
    // NOLINTNEXTLINE(clang-analyzer-deadcode.DeadStores)
    [[maybe_unused]] const float actual_xclk_mhz = (float) actual_hz / 1000000.0f;

    dbg_printf("===== XCLK Frequency Set =====\n"
               "    SYSCLK: %uHz\n"
               "    PLL source: %lluHz\n"
               "    Configured XCLK: %uMHz\n"
               "    Calculated Divisor: %llu\n"
               "    Actual XCLK: %.3fMHz\n",
               sysclk_hz,
               (unsigned long long) pll_source_hz,
               xclk_khz,
               (unsigned long long) divider,
               actual_xclk_mhz);

    return XclkStatus::OK;
}

} // namespace ft::clock
