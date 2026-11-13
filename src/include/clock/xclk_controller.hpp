#pragma once

#include <cstdint>

namespace ft::clock {

// Result of XclkController::configure(). OK is the only success value.
enum class XclkStatus : std::uint8_t {
    OK,                  // The PLL divider was programmed and the new XCLK is set.
    INVALID_FREQUENCY,   // xclk_mhz is 0, SYSCLK could not be read, or xclk_mhz is above the PLL source.
    PLL_CONFIG_INVALID,  // The CLKOUT0 (SYSCLK) divider read back from the PLL is not a valid encoding.
    DIVIDER_OUT_OF_RANGE // The rounded CLKOUT4 divider is outside the 1..512 range the PLL can encode.
};

// Sets the camera XCLK frequency by programming the PLL CLKOUT4 divider. CLKOUT4
// drives only the dvp0_xclk pin (package pin 88), which feeds an external PCB buffer
// that fans out to the three cameras.
class XclkController {
public:
    // Requests an XCLK of xclk_mhz MHz. The divider is rounded to the nearest integer,
    // so the achieved frequency can differ slightly from the request. On success the
    // achieved value is printed with dbg_printf. Reconfigures the PLL, so SYSCLK runs from HSI while
    // the PLL is being written and then returns to the HSE-fed PLL.
    XclkStatus configure(std::uint32_t xclk_mhz);

    // The same with a request in kHz, for the XCLK_KHZ capture parameter. The
    // divider never gives more than 28 MHz (PCLK at most 14 MHz).
    XclkStatus configure_khz(std::uint32_t xclk_khz);

    // The XCLK in kHz, rounded, that configure_khz(xclk_khz) would give, without
    // touching the PLL; 0 before the first configure().
    std::uint32_t predict_khz(std::uint32_t xclk_khz) const;

    // The same in Hz, exactly as xclk_hz() would report it after that configure.
    std::uint32_t predict_hz(std::uint32_t xclk_khz) const;

    // XCLK in Hz after the last successful configure(), from the rounded divider;
    // 0 before the first one. With the 640 MHz PLL a 24,615 kHz request gives 24.615 MHz.
    std::uint32_t xclk_hz() const {
        return this->achieved_hz;
    }

private:
    std::uint32_t achieved_hz = 0U;
    std::uint64_t source_hz = 0U; // PLL source of CLKOUT4, read at the last configure()
};

} // namespace ft::clock
