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
    void reset(TransportBackend& backend);
    void poll(TransportService& service);
    void send_deferred_reply(TransportService& service);

    bool send_reply(ControlType type, std::uint16_t transaction, const std::uint8_t* payload, std::uint16_t payload_bytes);

private:
    void flush_tx_frame();
    void handle_frame(TransportService& service, const std::uint8_t* frame, std::size_t frame_bytes);

    void cache_reply(std::uint8_t        request_type,
                        std::uint16_t       transaction,
                        ControlType         reply_type,
                        const std::uint8_t* payload,
                        std::uint16_t       payload_bytes);

    std::array<std::uint8_t, CONTROL_ENCODED_MAX>      rx_frame {};
    std::array<std::uint8_t, CONTROL_ENCODED_MAX + 1U> tx_frame {};
    std::uint8_t                                       rx_frame_bytes = 0U;
    std::uint8_t                                       tx_frame_bytes = 0U;
    std::uint8_t                                       tx_frame_offset = 0U;
    struct DeferredReply {
        bool          active = false;
        std::uint8_t  request_type = 0xFFU;
        std::uint16_t transaction = 0U;
    };
    struct ReplyCache {
        std::uint8_t                 request_type = 0xFFU; // 0xFF: nothing cached yet
        std::uint16_t                transaction = 0U;
        ControlType                  reply_type = ControlType::NACK;
        std::array<std::uint8_t, 8U> payload {};
        std::uint16_t                payload_bytes = 0U;
    };
    TransportBackend* backend = nullptr;
    DeferredReply     deferred {};
    ReplyCache        last_reply {};
};

} // namespace ft::transport::internal
