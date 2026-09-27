#include "xclk.h"

#include <board.h>
#include <fcb.h>
#include <peripherals.h>
#include <stdbool.h>
#include <stdint.h>
#include <system.h>
#include <util.h>

/* Matches DeviceInfo.PLL_MAX_DIV in gen_vlog. */
#define PLL_OUTPUT_DIVIDER_MAX 512U
#define HZ_PER_MHZ             1000000ULL

typedef struct {
    uint8_t high;
    uint8_t low;
    bool trim;
    bool bypass;
} pll_divider_t;

/*
 * gen_vlog programs each PLL output with independent high/low counts:
 *
 *     f_out = f_pll / (HIGH + LOW + 2)
 *
 * The codec and AHB use SYSCLK only. Read the live CLKOUT0 divider rather
 * than assuming a particular PLL setup when calculating camera XCLK.
 */
static bool decode_divider(uint8_t high, uint8_t low, bool bypass,
                           uint32_t *divider)
{
    if (bypass) {
        *divider = 1U;
        return true;
    }

    *divider = (uint32_t)high + (uint32_t)low + 2U;
    return *divider <= PLL_OUTPUT_DIVIDER_MAX;
}

/* Use the same encoding as gen_vlog.get_pll_div(). */
static bool encode_divider(uint32_t divider, pll_divider_t *encoded)
{
    if (divider == 0U || divider > PLL_OUTPUT_DIVIDER_MAX) {
        return false;
    }

    if (divider == 1U) {
        encoded->high = 0xffU;
        encoded->low = 0xffU;
        encoded->trim = false;
        encoded->bypass = true;
        return true;
    }

    encoded->high = (uint8_t)((divider >> 1U) - 1U);
    encoded->low = (uint8_t)(divider - (uint32_t)encoded->high - 2U);
    encoded->trim = encoded->high != encoded->low;
    encoded->bypass = false;
    return true;
}

static xclk_status_t configure_clkout4(uint32_t xclk_mhz)
{
    FCB_PLL_Typedef pll;
    pll_divider_t xclk_divider;
    uint32_t sysclk_hz = SYS_GetPLLFreq();
    uint32_t sysclk_divider;
    uint64_t pll_source_hz;
    uint64_t target_hz;
    uint64_t divider;
    bool config_valid = false;
    xclk_status_t status = XCLK_STATUS_OK;

    if (xclk_mhz == 0U || sysclk_hz == 0U) {
        return XCLK_STATUS_INVALID_FREQUENCY;
    }

    /* FCB access and PLL changes require the HSI clock, as in board_init(). */
    PERIPHERAL_ENABLE(FCB, 0);
    FCB_DeActivate();
    SYS_SwitchHSIClock();
    FCB_ReadPLLConfig(&pll);

    if (!decode_divider((uint8_t)pll.CLKOUT0_HIGH,
                        (uint8_t)pll.CLKOUT0_LOW,
                        pll.CLKOUT0_BYPASS != 0U,
                        &sysclk_divider)) {
        status = XCLK_STATUS_PLL_CONFIG_INVALID;
        goto restore_pll;
    }

    pll_source_hz = (uint64_t)sysclk_hz * (uint64_t)sysclk_divider;
    target_hz = (uint64_t)xclk_mhz * HZ_PER_MHZ;
    if (target_hz == 0U || target_hz > pll_source_hz) {
        status = XCLK_STATUS_INVALID_FREQUENCY;
        goto restore_pll;
    }

    divider = (pll_source_hz + target_hz / 2U) / target_hz;
    if (divider == 0U || divider > PLL_OUTPUT_DIVIDER_MAX ||
        !encode_divider((uint32_t)divider, &xclk_divider)) {
        status = XCLK_STATUS_DIVIDER_OUT_OF_RANGE;
        goto restore_pll;
    }

    pll.CLKDIV4_EN      = 1;
    pll.CLKOUT4_CASCADE = 0;
    pll.CLKOUT4_DEL     = 0;
    pll.CLKOUT4_PHASE   = 0;
    pll.CLKOUT4_TRIM    = xclk_divider.trim ? 1U : 0U;
    pll.CLKOUT4_BYPASS  = xclk_divider.bypass ? 1U : 0U;
    pll.CLKOUT4_HIGH    = xclk_divider.high;
    pll.CLKOUT4_LOW     = xclk_divider.low;

    FCB_WritePLLConfig(&pll);
    config_valid = true;

restore_pll:
    /* Restore an active FCB/PLL state on both success and validation failure. */
    FCB_Activate();
    PERIPHERAL_DISABLE(FCB, 0);
    SYS_SwitchPLLClock(board_hse_source());

    if (!config_valid) {
        return status;
    }

    {
        uint64_t actual_hz = pll_source_hz / divider;
        float actual_xclk_mhz = (float)actual_hz / 1000000.0f;

        dbg_printf(
            "===== XCLK Frequency Set =====\n"
            "    SYSCLK: %uHz\n"
            "    PLL source: %lluHz\n"
            "    Configured XCLK: %uMHz\n"
            "    Calculated Divisor: %llu\n"
            "    Actual XCLK: %.3fMHz\n",
            sysclk_hz,
            (unsigned long long)pll_source_hz,
            xclk_mhz,
            (unsigned long long)divider,
            actual_xclk_mhz
        );
    }

    return XCLK_STATUS_OK;
}

xclk_status_t set_xclk(uint32_t xclk_mhz)
{
    return configure_clkout4(xclk_mhz);
}
