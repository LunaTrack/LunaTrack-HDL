#include "transport/internal/control_channel.hpp"

#include "transport/protocol/cobs_codec.hpp"
#include "transport/protocol/protocol_codec.hpp"
#include "transport/transport_service.hpp"

namespace ft::transport::internal {

namespace {

// True for the three commands that change the capture lifecycle. Their replies
// are deferred until the lifecycle reaches the state the command asked for.
bool is_capture_command(std::uint8_t type) {
    return type == (std::uint8_t) ControlType::START_CAPTURE || type == (std::uint8_t) ControlType::STOP_CAPTURE
           || type == (std::uint8_t) ControlType::RESTART_CAPTURE;
}

} // namespace

void ControlChannel::reset(TransportBackend& backend) {
    // Clear both frame buffers and their lengths.
    this->rx_frame.fill(0U);
    this->tx_frame.fill(0U);
    this->rx_frame_bytes = 0U;
    this->tx_frame_bytes = 0U;
    this->tx_frame_offset = 0U;

    // Forget any cached reply and any deferred command from the previous run.
    this->last_reply = ReplyCache {};
    this->deferred = DeferredReply {};

    this->backend = &backend;
}

bool ControlChannel::send_reply(ControlType         type,
                                std::uint16_t       transaction,
                                const std::uint8_t* payload,
                                std::uint16_t       payload_bytes) {
    // Refuse oversized payloads, and refuse to overwrite a reply that is still
    // waiting in the TX buffer.
    if (payload_bytes > CONTROL_MAX_PAYLOAD) return false;
    if (this->tx_frame_bytes != 0U) return false;

    // Build the decoded frame. Byte offsets:
    //   0       version (CONTROL_VERSION)
    //   1       message type
    //   2-3     transaction id, little-endian
    //   4-5     payload length, little-endian
    //   6..     payload, payload_bytes long
    //   6+N     CRC-16/CCITT over bytes 0 through 5+N, little-endian
    std::array<std::uint8_t, CONTROL_DECODED_MAX> decoded {};
    const std::size_t                             decoded_bytes = CONTROL_MIN_DECODED_BYTES + payload_bytes;
    decoded[0] = CONTROL_VERSION;
    decoded[1] = (std::uint8_t) type;
    protocol::ProtocolCodec::write_le16(decoded.data() + 2U, transaction);
    protocol::ProtocolCodec::write_le16(decoded.data() + 4U, payload_bytes);
    for (std::size_t index = 0U; index < payload_bytes; ++index) {
        decoded[6U + index] = payload[index];
    }

    // Append the CRC over everything written so far.
    const std::uint16_t crc = protocol::ProtocolCodec::crc16_ccitt(decoded.data(), 6U + payload_bytes);
    protocol::ProtocolCodec::write_le16(decoded.data() + 6U + payload_bytes, crc);

    // COBS-encode into the TX buffer, then append the 0x00 frame terminator.
    // tx_frame_bytes counts the terminator too.
    std::size_t encoded_bytes = 0U;
    if (!protocol::CobsCodec::encode(decoded.data(), decoded_bytes, this->tx_frame.data(), CONTROL_ENCODED_MAX, encoded_bytes))
        return false;
    this->tx_frame[encoded_bytes] = 0U;
    this->tx_frame_bytes = (std::uint8_t) (encoded_bytes + 1U);
    this->tx_frame_offset = 0U;

    // Send as much as the FIFO accepts now; the rest goes out from later calls.
    this->flush_tx_frame();
    return true;
}

void ControlChannel::poll(TransportService& service) {
    // Send any reply that the FIFO was too full to take on the last call.
    this->flush_tx_frame();

    // Scratch storage for the byte just read and the decoded frame.
    std::uint8_t                                  byte = 0U;
    std::array<std::uint8_t, CONTROL_DECODED_MAX> decoded {};

    // Read at most 64 bytes per call.
    for (std::size_t count = 0U; count < 64U; ++count) {
        // Keep a complete response in the bounded TX buffer before
        // accepting another command.  The UART backend may have no FIFO
        // space this iteration; consuming a command in that case would make
        // its response unrepeatable.
        if (this->tx_frame_bytes != 0U) break;
        if (!this->backend->uart_receive(byte)) break;

        if (byte == 0U) {
            // A 0x00 byte ends the frame. An empty frame (two delimiters in a
            // row) is ignored.
            if (this->rx_frame_bytes != 0U) {
                // COBS-decode the collected bytes. A decode failure is a format error.
                std::size_t decoded_bytes = 0U;
                if (!protocol::CobsCodec::decode(this->rx_frame.data(),
                                                 this->rx_frame_bytes,
                                                 decoded.data(),
                                                 decoded.size(),
                                                 decoded_bytes)) {
                    ++service.status_report.control_format_errors;
                } else {
                    this->handle_frame(service, decoded.data(), decoded_bytes);
                }
            }

            // Start collecting the next frame, whether or not this one was valid.
            this->rx_frame_bytes = 0U;
        } else if (this->rx_frame_bytes < this->rx_frame.size()) {
            // Ordinary frame byte: append it to the frame being collected.
            this->rx_frame[this->rx_frame_bytes++] = byte;
        } else {
            // The frame is longer than the buffer. Count it and drop the partial
            // frame. The bytes that follow are collected as a new frame, which
            // normally fails validation.
            ++service.status_report.control_format_errors;
            this->rx_frame_bytes = 0U;
        }
    }

    // Flush again so a reply queued by this call goes out now.
    this->flush_tx_frame();
}

void ControlChannel::flush_tx_frame() {
    // Nothing to send, or the backend is not bound yet.
    if (this->backend == nullptr || this->tx_frame_offset >= this->tx_frame_bytes) {
        return;
    }

    // Send from the current offset. The UART may accept only part of the frame.
    const std::size_t sent
        = this->backend->uart_send(this->tx_frame.data() + this->tx_frame_offset, this->tx_frame_bytes - this->tx_frame_offset);

    // Advance the offset, clamping to the bytes that remained in case the backend
    // reports more than it was given.
    const std::size_t remaining = this->tx_frame_bytes - this->tx_frame_offset;
    this->tx_frame_offset = (std::uint8_t) (this->tx_frame_offset + (sent > remaining ? remaining : sent));

    // Whole frame is out: release the TX buffer for the next reply.
    if (this->tx_frame_offset >= this->tx_frame_bytes) {
        this->tx_frame_bytes = 0U;
        this->tx_frame_offset = 0U;
    }
}

void ControlChannel::send_deferred_reply(TransportService& service) {
    // Send any reply still waiting for FIFO space before deciding anything new.
    this->flush_tx_frame();
    if (!this->deferred.active) return;

    // START and RESTART wait for RUNNING and reply EPOCH_STARTED. STOP waits for
    // STOPPED and replies ACK.
    const CaptureState capture_state = service.capture_state();
    const bool         started = this->deferred.request_type == (std::uint8_t) ControlType::START_CAPTURE
                                 || this->deferred.request_type == (std::uint8_t) ControlType::RESTART_CAPTURE;
    const bool         stopped = this->deferred.request_type == (std::uint8_t) ControlType::STOP_CAPTURE;

    // A FAULT ends the transition without success, so the command gets a NACK.
    if (capture_state == CaptureState::FAULT) {
        if (this->tx_frame_bytes != 0U) return;
        if (!this->send_reply(ControlType::NACK, this->deferred.transaction, nullptr, 0U)) return;
        this->cache_reply(this->deferred.request_type, this->deferred.transaction, ControlType::NACK, nullptr, 0U);
        this->deferred.active = false;
        return;
    }

    // Lifecycle still in transition: keep the command deferred.
    if ((started && capture_state != CaptureState::RUNNING) || (stopped && capture_state != CaptureState::STOPPED)) return;

    // Build the success reply. EPOCH_STARTED carries the new capture epoch as a
    // 2-byte little-endian payload; ACK has no payload.
    std::array<std::uint8_t, 2U> reply {};
    ControlType                  reply_type = ControlType::ACK;
    std::uint16_t                reply_bytes = 0U;
    if (started) {
        reply_type = ControlType::EPOCH_STARTED;
        protocol::ProtocolCodec::write_le16(reply.data(), service.status_report.capture_epoch);
        reply_bytes = 2U;
    }

    // Send, then cache the reply so a retransmission gets the same answer.
    // The command is cleared only after the reply is queued, so a full TX buffer
    // leaves it pending for the next call.
    if (!this->send_reply(reply_type, this->deferred.transaction, reply.data(), reply_bytes)) return;
    this->cache_reply(this->deferred.request_type, this->deferred.transaction, reply_type, reply.data(), reply_bytes);
    this->deferred.active = false;
    this->flush_tx_frame();
}

// The raw request byte and the transaction id are distinct wire fields; every caller
// passes them straight from the frame or the deferred reply.
// NOLINTNEXTLINE(bugprone-easily-swappable-parameters)
void ControlChannel::cache_reply(std::uint8_t        request_type,
                                 std::uint16_t       transaction,
                                 ControlType         reply_type,
                                 const std::uint8_t* payload,
                                 std::uint16_t       payload_bytes) {
    // Identify the request, then store its reply.
    this->last_reply.request_type = request_type;
    this->last_reply.transaction = transaction;
    this->last_reply.reply_type = reply_type;
    this->last_reply.payload_bytes = payload_bytes;
    for (std::size_t index = 0U; index < payload_bytes; ++index) {
        this->last_reply.payload[index] = payload[index];
    }
}

void ControlChannel::handle_frame(TransportService& service, const std::uint8_t* frame, std::size_t frame_bytes) {
    // Validation order: minimum length and version, then the payload length field
    // against the frame length, then the CRC. A frame that fails any check is
    // counted and dropped without a reply.
    if (frame_bytes < CONTROL_MIN_DECODED_BYTES || frame[0] != CONTROL_VERSION) {
        ++service.status_report.control_format_errors;
        return;
    }
    const std::uint16_t payload_bytes = protocol::ProtocolCodec::read_le16(frame + 4U);
    if (payload_bytes > CONTROL_MAX_PAYLOAD || frame_bytes != CONTROL_MIN_DECODED_BYTES + payload_bytes) {
        ++service.status_report.control_format_errors;
        return;
    }
    const std::uint16_t expected_crc = protocol::ProtocolCodec::read_le16(frame + 6U + payload_bytes);
    if (expected_crc != protocol::ProtocolCodec::crc16_ccitt(frame, 6U + payload_bytes)) {
        ++service.status_report.control_crc_errors;
        return;
    }

    // Retransmission of the capture command that is still deferred: ignore it.
    // Its reply will be sent once the lifecycle settles.
    const std::uint16_t transaction = protocol::ProtocolCodec::read_le16(frame + 2U);
    if (this->deferred.active && frame[1] == this->deferred.request_type && transaction == this->deferred.transaction) return;

    // Another capture command while one is deferred: NACK it right away. Queries
    // and CONFIGURE_CAPTURE are still answered.
    const bool capture_control = is_capture_command(frame[1]);
    if (this->deferred.active && capture_control) {
        this->send_reply(ControlType::NACK, transaction, nullptr, 0U);
        return;
    }

    // Retransmission of the last answered command: replay the cached reply
    // without running the command again.
    if (frame[1] == this->last_reply.request_type && transaction == this->last_reply.transaction) {
        this->send_reply(this->last_reply.reply_type,
                         transaction,
                         this->last_reply.payload.data(),
                         this->last_reply.payload_bytes);
        return;
    }

    // Dispatch by type. The defaults are a NACK reply with no payload, which is
    // what an unknown type gets.
    const ControlType            type = (ControlType) frame[1];
    std::array<std::uint8_t, 8U> reply {};
    ControlType                  reply_type = ControlType::NACK;
    std::uint16_t                reply_bytes = 0U;
    bool                         accepted = false;
    switch (type) {
    case ControlType::HELLO:
    case ControlType::STATUS:
        // Both report the same status. Reply payload:
        //   [0-1] capture epoch, [2-5] records sent, [6] capture active, [7] ready.
        protocol::ProtocolCodec::write_le16(reply.data(), service.status_report.capture_epoch);
        protocol::ProtocolCodec::write_le32(reply.data() + 2U, service.status_report.records_sent);
        {
            const CaptureState state = service.capture_state();
            reply[6] = (state == CaptureState::STARTING || state == CaptureState::RUNNING) ? 1U : 0U;
        }
        // Pinmap is fixed at build time; the wire keeps this byte as "ready".
        reply[7] = 1U;
        reply_type = ControlType::ACK;
        reply_bytes = 8U;
        accepted = true;
        break;
    case ControlType::CONFIGURE_CAPTURE:
        // Configuration is fixed, so this request is always NACKed.
        reply_type = ControlType::NACK;
        accepted = true;
        break;
    case ControlType::START_CAPTURE:
        // The request is either accepted (reply deferred) or rejected (NACK now).
        accepted = service.request_start();
        reply_type = accepted ? ControlType::ACK : ControlType::NACK;
        break;
    case ControlType::STOP_CAPTURE:
        accepted = service.request_stop();
        reply_type = accepted ? ControlType::ACK : ControlType::NACK;
        break;
    case ControlType::RESTART_CAPTURE:
        accepted = service.request_restart();
        reply_type = accepted ? ControlType::ACK : ControlType::NACK;
        break;
    default:
        // Unknown type: keep the NACK default.
        accepted = true;
        break;
    }

    // An accepted capture command is answered later by send_deferred_reply().
    const bool state_change = is_capture_command(frame[1]);
    if (state_change && accepted) {
        this->deferred.active = true;
        this->deferred.request_type = frame[1];
        this->deferred.transaction = transaction;
        return;
    }

    // Otherwise answer now and cache the reply for replay.
    if (this->send_reply(reply_type, transaction, reply.data(), reply_bytes)) {
        this->cache_reply(frame[1], transaction, reply_type, reply.data(), reply_bytes);
    }
}

} // namespace ft::transport::internal
