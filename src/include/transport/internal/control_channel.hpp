#pragma once

#include <array>
#include <cstddef>
#include <cstdint>

#include "transport/control_handler.hpp"
#include "transport/internal/transport_backend.hpp"
#include "transport/transport_types.hpp"

namespace ft::transport {
class TransportService;
}

namespace ft::transport::internal {

// Request/reply channel for the ESP32-C5 control link on UART1, version 2
// (protocol/uart/CONTROL_UART.md). Frames are COBS-encoded and terminated by a 0x00
// byte. TransportService owns this object and calls poll() and send_pending() from
// its poll loop; reset() binds the UART backend and clears all state.
class ControlChannel {
public:
    // Clears every buffer and cached state, then binds the UART backend.
    void reset(TransportBackend& backend);

    // Sends the start delimiter (protocol/uart/CONTROL_UART.md). Call once the
    // backend has configured the UART; before that the byte is lost.
    void start_line();

    // Binds the application handler for HELLO identity, CONFIGURE_CAPTURE,
    // SET_LOG_LEVEL and unsolicited frames. Without one, those requests are NACKed.
    void set_handler(ControlHandler* handler) {
        this->handler = handler;
    }

    // Reads at most 64 bytes from the UART and executes each complete frame. A
    // frame completed while another frame is still being sent waits until the TX
    // buffer is free; reading stops only then.
    void poll(TransportService& service);

    // Sends the deferred reply of a START, STOP, RESTART or CONFIGURE_CAPTURE command
    // once it has finished, then, while the UART is free, the channel's own capture
    // events and the handler's unsolicited frames, in that order.
    void send_pending(TransportService& service);

    // Sends one unsolicited frame and waits until the UART has taken all of it,
    // for the start-up before the main loop runs. Returns false when the payload
    // is too large or no UART is bound.
    bool send_now(ControlType type, const std::uint8_t* payload, std::uint16_t payload_bytes);

private:
    // Encodes one frame into the TX buffer and sends what the UART accepts now.
    // Returns false when the payload is too large, the TX buffer is still busy, or
    // encoding fails.
    bool send_frame(ControlType type, std::uint16_t transaction, const std::uint8_t* payload, std::uint16_t payload_bytes);
    bool send_reply(std::uint16_t transaction, const ControlReply& reply);

    // Sends the unsent part of the TX frame. Never blocks; a later call resumes
    // from tx_frame_offset when the FIFO has space again.
    void flush_tx_frame();

    // Decodes and executes the frame collected in rx_frame, then clears it.
    void execute_rx_frame(TransportService& service);

    // Executes one decoded frame: validates it, then either replays, defers,
    // or answers the command.
    void handle_frame(TransportService& service, const std::uint8_t* frame, std::size_t frame_bytes);

    // Builds the reply of a request that is answered at once.
    void answer(TransportService&   service,
                std::uint8_t        request_type,
                const std::uint8_t* payload,
                std::uint16_t       payload_bytes,
                ControlReply&       reply,
                bool&               deferred_now);

    // Finishes the deferred command if it has settled; returns true once its reply
    // is queued.
    bool finish_deferred(TransportService& service);

    // Queues the channel's own EVENT when the capture state reaches FAULT.
    void track_capture_state(TransportService& service);

    // Stores a reply so that a retransmitted request gets the same answer without
    // the command running again.
    void cache_reply(std::uint8_t request_type, std::uint16_t transaction, const ControlReply& reply);

    // A START, STOP, RESTART or CONFIGURE_CAPTURE command that was accepted but whose
    // reply must wait. Only one can be pending.
    struct DeferredReply {
        bool          active = false;
        std::uint8_t  request_type = 0xFFU;
        std::uint16_t transaction = 0U;
    };

    // The most recently answered command and its reply. request_type 0xFF is the
    // "nothing cached yet" sentinel, because 0xFF is not a ControlType value.
    struct ReplyCache {
        std::uint8_t  request_type = 0xFFU;
        std::uint16_t transaction = 0U;
        ControlReply  reply {};
    };

    // One EVENT payload of the channel's own: the event code and up to 3 data bytes.
    struct OwnEvent {
        std::array<std::uint8_t, 4U> payload {};
        std::uint8_t                 payload_bytes = 0U;
    };

    // RX frame assembly: bytes accumulate here until a 0x00 delimiter ends the
    // frame. The encoded frame never exceeds CONTROL_ENCODED_MAX bytes.
    std::array<std::uint8_t, CONTROL_ENCODED_MAX> rx_frame {};
    std::uint16_t                                 rx_frame_bytes = 0U;
    bool                                          frame_ready = false; // complete, waiting for the TX buffer

    // TX frame: one encoded frame, including its 0x00 terminator. tx_frame_offset
    // is how many of its bytes have already been sent.
    std::array<std::uint8_t, CONTROL_ENCODED_MAX + 1U> tx_frame {};
    std::uint16_t                                      tx_frame_bytes = 0U;
    std::uint16_t                                      tx_frame_offset = 0U;

    // Deferred command and duplicate-reply cache.
    DeferredReply deferred {};
    ReplyCache    last_reply {};

    // The channel's own capture events, a small FIFO, and the state they track.
    std::array<OwnEvent, 4U> events {};
    std::uint8_t             event_head = 0U;
    std::uint8_t             event_count = 0U;
    CaptureState             reported_state = CaptureState::STOPPED;

    // Collaborators: UART access, bound by reset(), and the application handler.
    TransportBackend* backend = nullptr;
    ControlHandler*   handler = nullptr;
};

} // namespace ft::transport::internal
