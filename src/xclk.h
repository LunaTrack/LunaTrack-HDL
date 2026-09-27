#pragma once

#include <stdint.h>

typedef enum {
    XCLK_STATUS_OK = 0,
    XCLK_STATUS_INVALID_FREQUENCY,
    XCLK_STATUS_PLL_CONFIG_INVALID,
    XCLK_STATUS_DIVIDER_OUT_OF_RANGE,
} xclk_status_t;

/* Configure PLL_CLKOUT4 in MHz; call before camera capture/transport starts. */
xclk_status_t set_xclk(uint32_t xclk_mhz);
