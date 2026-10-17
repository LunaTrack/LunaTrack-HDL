#pragma once

#include <cstdint>

namespace ft::clock {

enum class XclkStatus : std::uint8_t { OK, INVALID_FREQUENCY, PLL_CONFIG_INVALID, DIVIDER_OUT_OF_RANGE };

class XclkController {
public:
    XclkStatus configure(std::uint32_t xclk_mhz);
};

} // namespace ft::clock

namespace ft::clock::internal {

constexpr std::uint32_t PLL_MAX_DIVIDER = 512U;
constexpr std::uint64_t HZ_PER_MHZ = 1000000ULL;

struct PllDivider {
    std::uint8_t high = 0U;
    std::uint8_t low = 0U;
    bool         trim = false;
    bool         bypass = false;
};

constexpr bool decode_divider(std::uint8_t high, std::uint8_t low, bool bypass, std::uint32_t& divider);
constexpr bool encode_divider(std::uint32_t divider, PllDivider& encoded);

class PllAccessGuard {
public:
    PllAccessGuard() = default;

    void open();

    ~PllAccessGuard();

private:
    bool active = false;
};

XclkStatus configure_clkout4(std::uint32_t xclk_mhz);

} // namespace ft::clock::internal