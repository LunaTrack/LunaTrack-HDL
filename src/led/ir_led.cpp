#include "led/ir_led.hpp"

#include <gpio.h>
#include <gptimer.h>
#include <system.h>

namespace ft::led {

namespace {

constexpr GPTIMER_ChannelNumTypeDef CHANNELS[IrLed::CHANNEL_COUNT] = {
    GPTIMER_CHANNEL_CH0,
    GPTIMER_CHANNEL_CH1,
    GPTIMER_CHANNEL_CH2,
};

constexpr std::uint32_t PERMILLE = 1000U;
constexpr std::uint32_t COUNTER_MAX = 0xFFFFU;

} // namespace

void IrLed::initialize(std::uint32_t frequency_hz) {
    // The pins have 47 kOhm pull-downs and the compare values start at 0, so the
    // LEDs stay off while the timer starts.
    GPIO_AF_ENABLE(GPTIMER1_CH0);
    GPIO_AF_ENABLE(GPTIMER1_CH1);
    GPIO_AF_ENABLE(GPTIMER1_CH2);
    SYS_EnableAPBClock(APB_MASK_GPTIMER1);

    GPTIMER_InitTypeDef timer_init;
    GPTIMER_StructInit(&timer_init);
    GPTIMER_Init(GPTIMER1, &timer_init);

    for (const GPTIMER_ChannelNumTypeDef channel : CHANNELS) {
        GPTIMER_OC_InitTypeDef output_init;
        GPTIMER_OC_StructInit(&output_init);
        output_init.OCState = GPTIMER_OCSTATE_ENABLE;
        output_init.OCMode = GPTIMER_OCMODE_PWM1;
        GPTIMER_OC_Init(GPTIMER1, channel, &output_init);
        GPTIMER_OC_EnablePreload(GPTIMER1, channel);
    }

    GPTIMER_EnableARRPreload(GPTIMER1);
    this->set_frequency(frequency_hz);
    GPTIMER_EnableAllOutputs(GPTIMER1);
    GPTIMER_EnableCounter(GPTIMER1);
}

void IrLed::set_frequency(std::uint32_t frequency_hz) {
    if (frequency_hz == 0U) return;

    // The timer counts PCLK. The prescaler keeps the period within the 16-bit
    // counter; at high frequencies the duty resolution drops below 1 per mille.
    const std::uint32_t ticks = SYS_GetPclkFreq() / frequency_hz;
    const std::uint32_t prescaler = ticks / (COUNTER_MAX + 1U);
    this->period_ticks = ticks / (prescaler + 1U);
    if (this->period_ticks == 0U) this->period_ticks = 1U;

    GPTIMER_SetPrescaler(GPTIMER1, prescaler);
    GPTIMER_SetAutoReload(GPTIMER1, this->period_ticks - 1U);
    for (std::size_t channel = 0U; channel < CHANNEL_COUNT; ++channel) this->apply_compare(channel);

    // Load the preloaded prescaler, period and compares at once.
    GPTIMER_GenerateEventUpdate(GPTIMER1);
}

void IrLed::set_duty(std::size_t channel, std::uint32_t duty_permille) {
    if (channel >= CHANNEL_COUNT) return;
    this->target[channel] = duty_permille > PERMILLE ? PERMILLE : duty_permille;
}

void IrLed::poll(std::uint32_t now_ms) {
    const std::uint32_t elapsed = now_ms - this->last_ramp_ms;
    if (elapsed == 0U) return;
    this->last_ramp_ms = now_ms;

    // Turning off is immediate; turning up is limited.
    const std::uint32_t step = elapsed >= PERMILLE / RAMP_PERMILLE_PER_MS ? PERMILLE : elapsed * RAMP_PERMILLE_PER_MS;
    for (std::size_t channel = 0U; channel < CHANNEL_COUNT; ++channel) {
        const std::uint32_t goal = this->target[channel];
        std::uint32_t       next = this->duty[channel];
        if (goal < next) next = goal;
        else if (goal > next) next = goal - next > step ? next + step : goal;
        if (next == this->duty[channel]) continue;
        this->duty[channel] = next;
        this->apply_compare(channel);
    }
}

void IrLed::apply_compare(std::size_t channel) {
    // PWM mode 1 drives the pin high while the counter is below the compare value.
    const std::uint32_t compare = (std::uint32_t) (((std::uint64_t) this->period_ticks * this->duty[channel]) / PERMILLE);
    GPTIMER_OC_SetCompare(GPTIMER1, CHANNELS[channel], compare);
}

} // namespace ft::led
