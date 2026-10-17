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

// Request/reply channel for the ESP32-C5 control link on UART1. Frames are
// COBS-encoded and terminated by a 0x00 byte (see docs/AG32_ESP32C5_TRANSPORT.md).
// TransportService owns this object and calls poll() and send_deferred_reply()
// from its poll loop; reset() binds the UART backend and clears all state.
class ControlChannel {
public:
    // Clears every buffer and cached state, then binds the UART backend.
    void reset(TransportBackend& backend);

    // Reads at most 64 bytes from the UART and executes each complete frame. Does
    // not accept a new command while a reply is still waiting in the TX buffer.
    void poll(TransportService& service);

    // Sends the deferred reply for a START, STOP or RESTART command once its
    // lifecycle transition has finished. Does nothing when no reply is deferred.
    void send_deferred_reply(TransportService& service);

    // Encodes one reply frame into the TX buffer and sends what the UART accepts
    // now. Returns false when the payload is too large, the TX buffer is still
    // busy, or encoding fails.
    bool send_reply(ControlType type, std::uint16_t transaction, const std::uint8_t* payload, std::uint16_t payload_bytes);

private:
    // Sends the unsent part of the TX frame. Never blocks; a later call resumes
    // from tx_frame_offset when the FIFO has space again.
    void flush_tx_frame();

    // Executes one decoded frame: validates it, then either replays, defers,
    // or answers the command.
    void handle_frame(TransportService& service, const std::uint8_t* frame, std::size_t frame_bytes);

    // Stores a reply in last_reply so that a retransmitted request gets the
    // same answer without the command running again.
    void cache_reply(std::uint8_t        request_type,
                     std::uint16_t       transaction,
                     ControlType         reply_type,
                     const std::uint8_t* payload,
                     std::uint16_t       payload_bytes);

    // A START, STOP or RESTART command that was accepted but whose reply must
    // wait for the capture lifecycle to settle. Only one can be pending.
    struct DeferredReply {
        bool          active = false;
        std::uint8_t  request_type = 0xFFU;
        std::uint16_t transaction = 0U;
    };

    // The most recently answered command and its reply. request_type 0xFF is the
    // "nothing cached yet" sentinel, because 0xFF is not a ControlType value. The
    // payload buffer holds 8 bytes, the size of the HELLO/STATUS reply.
    struct ReplyCache {
        std::uint8_t                 request_type = 0xFFU; // 0xFF: nothing cached yet
        std::uint16_t                transaction = 0U;
        ControlType                  reply_type = ControlType::NACK;
        std::array<std::uint8_t, 8U> payload {};
        std::uint16_t                payload_bytes = 0U;
    };

    // RX frame assembly: bytes accumulate here until a 0x00 delimiter ends the
    // frame. The encoded frame never exceeds CONTROL_ENCODED_MAX bytes.
    std::array<std::uint8_t, CONTROL_ENCODED_MAX> rx_frame {};
    std::uint8_t                                  rx_frame_bytes = 0U;

    // TX frame: one encoded reply, including its 0x00 terminator. tx_frame_offset
    // is how many of its bytes have already been sent.
    std::array<std::uint8_t, CONTROL_ENCODED_MAX + 1U> tx_frame {};
    std::uint8_t                                       tx_frame_bytes = 0U;
    std::uint8_t                                       tx_frame_offset = 0U;

    // Deferred capture reply.
    DeferredReply deferred {};

    // Duplicate-reply cache.
    ReplyCache last_reply {};

    // Backend: UART access, bound by reset().
    TransportBackend* backend = nullptr;
};

} // namespace ft::transport::internal
