#include "transport/internal/gpio_event_sampler.hpp"

namespace ft::transport::internal {
void GpioEventSampler::reset() {
    interrupt_level_ = 0U;
    frame_end_level_ = 0U;
    sampled_frame_end_level_ = 0U;
    chunk_changes_ = 0U;
    frame_snapshot_changes_ = 0U;
}

void GpioEventSampler::initialize_baseline(
    std::uint8_t gpio4_levels,
    std::uint8_t gpio9_levels
) {
    interrupt_level_ = gpio4_levels & k_gpio4_chunk_mask;
    frame_end_level_ = gpio9_levels & k_gpio9_frame_snapshot_mask;
    sampled_frame_end_level_ = frame_end_level_;
    chunk_changes_ = 0U;
    frame_snapshot_changes_ = 0U;
}

std::uint8_t GpioEventSampler::sample(
    std::uint8_t gpio4_levels,
    std::uint8_t gpio9_levels
) {
    const std::uint8_t levels = gpio4_levels & k_gpio4_chunk_mask;
    chunk_changes_ = levels ^ interrupt_level_;
    interrupt_level_ = levels;
    const std::uint8_t frame_levels =
        gpio9_levels & k_gpio9_frame_snapshot_mask;
    frame_snapshot_changes_ = frame_levels ^ frame_end_level_;
    sampled_frame_end_level_ = frame_levels;
    return chunk_changes_;
}

std::uint8_t GpioEventSampler::chunk_changes() const {
    return chunk_changes_;
}

std::uint8_t GpioEventSampler::frame_snapshot_changes() const {
    return frame_snapshot_changes_;
}

void GpioEventSampler::commit_frame_snapshot(std::uint8_t mask) {
    frame_end_level_ = (std::uint8_t) (
        (frame_end_level_ & (std::uint8_t) ~mask) |
        (sampled_frame_end_level_ & mask)
    );
}

}  // namespace ft::transport::internal
