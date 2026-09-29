#pragma once

#include <cstdint>

namespace ft::clock {

enum class XclkStatus {
    OK,
    INVALID_FREQUENCY,
    PLL_CONFIG_INVALID,
    DIVIDER_OUT_OF_RANGE
};

class XclkController {
public:
    XclkStatus configure(std::uint32_t xclk_mhz);
};

}  // namespace ft::clock
