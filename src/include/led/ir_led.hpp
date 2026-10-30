#pragma once

#include <array>
#include <cstddef>
#include <cstdint>

namespace ft::led {

// The three IR LED channels, one per camera: GPTIMER1 CH0 on PWM_E0 (DVP0 eye),
// CH1 on PWM_E1 (DVP1 eye) and CH2 on PWM_F (DVP2 face string), mapped in
// board.ve. Each pin enables an MT9284 LED driver, so the PWM duty dims the LEDs.
// One timer serves all three, so they share the frequency.
class IrLed {
public:
    static constexpr std::size_t CHANNEL_COUNT = 3U;

    // Routes the pins to the timer and starts it with every channel off.
    void initialize(std::uint32_t frequency_hz);

    // Changes the PWM frequency, keeping each channel's duty.
    void set_frequency(std::uint32_t frequency_hz);

    // Sets the duty a channel ramps to, in per mille, 0 to 1000. The caller applies
    // the safety limit.
    void set_duty(std::size_t channel, std::uint32_t duty_permille);

    // Moves every channel's duty towards its target by at most RAMP_PERMILLE_PER_MS
    // per elapsed millisecond. A step from off to a high duty starts the MT9284
    // boost converter into its output capacitor at once, which dropped the USB
    // supply far enough to reset both chips on the bench; the ramp spreads that
    // inrush. Call every main-loop pass with a millisecond clock.
    void poll(std::uint32_t now_ms);

    static constexpr std::uint32_t RAMP_PERMILLE_PER_MS = 10U;

private:
    void apply_compare(std::size_t channel);

    std::uint32_t                            period_ticks = 0U;
    std::array<std::uint32_t, CHANNEL_COUNT> duty {};   // applied now
    std::array<std::uint32_t, CHANNEL_COUNT> target {}; // set_duty() request
    std::uint32_t                            last_ramp_ms = 0U;
};

} // namespace ft::led
