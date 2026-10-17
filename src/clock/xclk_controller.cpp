#include "clock/xclk_controller.hpp"

#include <board.h>
#include <fcb.h>
#include <peripherals.h>
#include <system.h>
#include <util.h>

#include "assertions/assertion_handler.hpp"

namespace ft::clock::internal {

constexpr bool decode_divider(std::uint8_t high, std::uint8_t low, bool bypass, std::uint32_t& divider) {
    if (bypass) {
        divider = 1U;
        return true;
    }

    divider = (std::uint32_t) high + (std::uint32_t) low + 2U;

    return divider <= PLL_MAX_DIVIDER;
}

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

void PllAccessGuard::open() {
    // IMPORTANT: MUST switch to HSI clock before doing anything with FCB.
    // FCB deactivation will kill the PLL and it will make debugger panic
    SYS_SwitchHSIClock();

    PERIPHERAL_ENABLE(FCB, 0);
    FCB_DeActivate();

    int safety_ctr = 0;

    while (FCB_IsActive()) {
        if (safety_ctr++ > 5000) PANIC("FCB Deactivation not successful");
    }

    active = true;
}

PllAccessGuard::~PllAccessGuard() {
    if (!active) return;
    // IMPORTANT: MUST call FCB_Activate before enabling PLL
    // FPGA is owns PLL and it controls and initializes PLL. If FCB is deactivated, PLL will never lock.
    FCB_Activate();

    int safety_ctr = 0;

    while (!FCB_IsActive()) {
        if (safety_ctr++ > 5000) PANIC("FCB Activation not successful");
    }

    // Now we can safely switch to HSE.
    SYS_SwitchPLLClock(board_hse_source());
    PERIPHERAL_DISABLE(FCB, 0);
}

XclkStatus configure_clkout4(std::uint32_t xclk_mhz) {
    const std::uint32_t sysclk_hz = SYS_GetPLLFreq();

    if (xclk_mhz == 0U || sysclk_hz == 0U) return XclkStatus::INVALID_FREQUENCY;

    FCB_PLL_Typedef pll;

    PllDivider    xclk_divider;
    std::uint32_t sysclk_divider;

    std::uint64_t pll_source_hz;
    std::uint64_t divider;

    {
        PllAccessGuard pll_access;

        pll_access.open();

        FCB_ReadPLLConfig(&pll);

        if (!decode_divider(
                (std::uint8_t) pll.CLKOUT0_HIGH, (std::uint8_t) pll.CLKOUT0_LOW, pll.CLKOUT0_BYPASS != 0U, sysclk_divider)) {
            return XclkStatus::PLL_CONFIG_INVALID;
        }

        pll_source_hz = (std::uint64_t) sysclk_hz * sysclk_divider;

        const std::uint64_t target_hz = (std::uint64_t) xclk_mhz * HZ_PER_MHZ;

        if (target_hz == 0U || target_hz > pll_source_hz) {
            return XclkStatus::INVALID_FREQUENCY;
        }

        divider = (pll_source_hz + target_hz / 2U) / target_hz;

        if (divider == 0U || divider > PLL_MAX_DIVIDER || !encode_divider((std::uint32_t) divider, xclk_divider)) {
            return XclkStatus::DIVIDER_OUT_OF_RANGE;
        }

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

    const std::uint64_t actual_hz = pll_source_hz / divider;
    const float         actual_xclk_mhz = (float) actual_hz / 1000000.0f;

    dbg_printf("===== XCLK Frequency Set =====\n"
               "    SYSCLK: %uHz\n"
               "    PLL source: %lluHz\n"
               "    Configured XCLK: %uMHz\n"
               "    Calculated Divisor: %llu\n"
               "    Actual XCLK: %.3fMHz\n",
               sysclk_hz,
               (unsigned long long) pll_source_hz,
               xclk_mhz,
               (unsigned long long) divider,
               actual_xclk_mhz);

    return XclkStatus::OK;
}

} // namespace ft::clock::internal

namespace ft::clock {

XclkStatus XclkController::configure(std::uint32_t xclk_mhz) {
    return internal::configure_clkout4(xclk_mhz);
}

} // namespace ft::clock
