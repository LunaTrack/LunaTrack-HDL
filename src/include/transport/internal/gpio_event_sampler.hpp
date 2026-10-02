#pragma once

#include <cstdint>

#include "transport/transport_types.hpp"

namespace ft::transport::internal {

class GpioEventSampler {
public:
    void reset();
    void initialize_baseline(
        std::uint8_t gpio4_levels,
        std::uint8_t gpio9_levels
    );
    std::uint8_t sample(
        std::uint8_t gpio4_levels,
        std::uint8_t gpio9_levels
    );
    std::uint8_t chunk_changes() const;
    std::uint8_t frame_snapshot_changes() const;
    void commit_frame_snapshot(std::uint8_t mask);

private:
    std::uint8_t interrupt_level_ = 0U;
    std::uint8_t frame_end_level_ = 0U;
    std::uint8_t sampled_frame_end_level_ = 0U;
    std::uint8_t chunk_changes_ = 0U;
    std::uint8_t frame_snapshot_changes_ = 0U;
};

}  // namespace ft::transport::internal
