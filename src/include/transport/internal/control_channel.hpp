#pragma once

#include <array>
#include <cstddef>
#include <cstdint>

#include "transport/internal/transport_backend.hpp"
#include "transport/transport_types.hpp"

namespace ft::transport {
class TransportService;
}

namespace ft::transport::internal {

class ControlChannel {
public:
    void reset();
    void poll(TransportService& service);
    void flush_pending(TransportService& service);

    bool send_reply(ControlType type, std::uint16_t transaction, const std::uint8_t* payload, std::uint16_t payload_bytes);

private:
    void flush_tx();
    void handle_frame(TransportService& service, const std::uint8_t* frame, std::size_t frame_bytes);

    bool is_duplicate(std::uint8_t request_type, std::uint16_t transaction) const;
    void remember_reply(std::uint8_t        request_type,
                        std::uint16_t       transaction,
                        ControlType         reply_type,
                        const std::uint8_t* payload,
                        std::uint16_t       payload_bytes);

    std::array<std::uint8_t, CONTROL_ENCODED_MAX>      encoded_receive {};
    std::array<std::uint8_t, CONTROL_ENCODED_MAX + 1U> pending_tx {};
    std::uint8_t                                       encoded_receive_bytes = 0U;
    std::uint8_t                                       pending_tx_bytes = 0U;
    std::uint8_t                                       pending_tx_offset = 0U;
    std::uint8_t                                       last_control_type = 0xFFU;
    std::uint16_t                                      last_control_transaction = 0U;
    ControlType                                        last_reply_type = ControlType::NACK;
    std::array<std::uint8_t, 8U>                       last_reply {};
    std::uint16_t                                      last_reply_bytes = 0U;
    TransportBackend*                                  owner_backend = nullptr;
    bool                                               pending = false;
    std::uint8_t                                       pending_type = 0xFFU;
    std::uint16_t                                      pending_transaction = 0U;
};

} // namespace ft::transport::internal
