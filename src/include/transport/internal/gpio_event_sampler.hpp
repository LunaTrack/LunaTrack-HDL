#pragma once

#include <cstdint>

#include "transport/transport_types.hpp"

namespace ft::transport::internal {

class GpioEventSampler {
public:
    void reset();
    void initialize_baseline();
    void sample(TransportState& state);

private:
    std::uint8_t interrupt_level_ = 0U;
    std::uint8_t frame_end_level_ = 0U;
};

}  // namespace ft::transport::internal
