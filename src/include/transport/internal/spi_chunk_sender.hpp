#pragma once

#include <cstdint>

#include "transport/transport_types.hpp"

namespace ft::transport::internal {

class SpiChunkSender {
public:
    bool send(
        std::uint8_t stream,
        const std::uint8_t* payload,
        TransportState& state
    );
};

}  // namespace ft::transport::internal
