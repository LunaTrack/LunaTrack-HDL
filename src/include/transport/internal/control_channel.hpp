#pragma once

#include <array>
#include <cstddef>
#include <cstdint>

#include "transport/transport_types.hpp"

namespace ft::transport {
class TransportService;
}

namespace ft::transport::internal {

class ControlChannel {
public:
    void reset();
    void poll(TransportService& service);

    void send_reply(
        ControlType type,
        std::uint16_t transaction,
        const std::uint8_t* payload,
        std::uint16_t payload_bytes
    );

private:
    void handle_frame(
        TransportService& service,
        const std::uint8_t* frame,
        std::size_t frame_bytes
    );

    bool is_duplicate(std::uint8_t request_type, std::uint16_t transaction) const;
    void remember_reply(
        std::uint8_t request_type,
        std::uint16_t transaction,
        ControlType reply_type,
        const std::uint8_t* payload,
        std::uint16_t payload_bytes
    );

    std::array<std::uint8_t, k_control_encoded_max> encoded_receive_{};
    std::uint8_t encoded_receive_bytes_ = 0U;
    std::uint8_t last_control_type_ = 0xFFU;
    std::uint16_t last_control_transaction_ = 0U;
    ControlType last_reply_type_ = ControlType::NACK;
    std::array<std::uint8_t, 8U> last_reply_{};
    std::uint16_t last_reply_bytes_ = 0U;
};

}  // namespace ft::transport::internal
