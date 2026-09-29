#include "transport/internal/gpio_event_sampler.hpp"

#include <board.h>

namespace ft::transport::internal {
namespace {

constexpr std::uint8_t k_cambuf_interrupt_mask =
    GPIO_BIT1 | GPIO_BIT2 | GPIO_BIT3;
constexpr std::uint8_t k_frame_end_mask =
    GPIO_BIT0 | GPIO_BIT1 | GPIO_BIT2;

}  // namespace

void GpioEventSampler::reset() {
    interrupt_level_ = 0U;
    frame_end_level_ = 0U;
}

void GpioEventSampler::initialize_baseline() {
    interrupt_level_ = GPIO_GetValue(GPIO4, k_cambuf_interrupt_mask) &
                       k_cambuf_interrupt_mask;
    frame_end_level_ = GPIO_GetValue(GPIO9, k_frame_end_mask) &
                       k_frame_end_mask;
}

void GpioEventSampler::sample(TransportState& state) {
    const std::uint8_t levels = GPIO_GetValue(
        GPIO4,
        k_cambuf_interrupt_mask
    ) & k_cambuf_interrupt_mask;
    const std::uint8_t changed = levels ^ interrupt_level_;
    interrupt_level_ = levels;

    for (
        std::uint8_t stream = 0U;
        stream < k_transport_stream_count;
        ++stream
    ) {
        const std::uint8_t bit = (std::uint8_t) (GPIO_BIT1 << stream);
        if ((changed & bit) == 0U) continue;
        if (!state.status.capture_active) continue;
        if (state.status.pending_chunks[stream] >= k_camera_chunk_count) {
            ++state.status.source_overruns;
            state.status.capture_active = false;
        } else {
            ++state.status.pending_chunks[stream];
        }
    }

    const std::uint8_t frame_end_levels = GPIO_GetValue(
        GPIO9,
        k_frame_end_mask
    ) & k_frame_end_mask;
    const std::uint8_t changed_frame_end =
        frame_end_levels ^ frame_end_level_;
    frame_end_level_ = frame_end_levels;
    for (
        std::uint8_t stream = 0U;
        stream < k_transport_stream_count;
        ++stream
    ) {
        if ((changed_frame_end & (std::uint8_t) (GPIO_BIT0 << stream)) != 0U) {
            state.frame_end_pending[stream] = true;
        }
    }
}

}  // namespace ft::transport::internal
