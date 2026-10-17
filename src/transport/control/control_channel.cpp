#include "transport/internal/control_channel.hpp"

#include "transport/protocol/cobs_codec.hpp"
#include "transport/protocol/protocol_codec.hpp"
#include "transport/transport_service.hpp"

namespace ft::transport::internal {

void ControlChannel::reset() {
    this->encoded_receive.fill(0U);
    this->pending_tx.fill(0U);
    this->encoded_receive_bytes = 0U;
    this->pending_tx_bytes = 0U;
    this->pending_tx_offset = 0U;
    this->last_control_type = 0xFFU;
    this->last_control_transaction = 0U;
    this->last_reply_type = ControlType::NACK;
    this->last_reply.fill(0U);
    this->last_reply_bytes = 0U;
    this->pending = false;
    this->pending_type = 0xFFU;
    this->pending_transaction = 0U;
    this->owner_backend = nullptr;
}

bool ControlChannel::send_reply(ControlType         type,
                                std::uint16_t       transaction,
                                const std::uint8_t* payload,
                                std::uint16_t       payload_bytes) {
    if (payload_bytes > CONTROL_MAX_PAYLOAD) return false;
    if (this->pending_tx_bytes != 0U) return false;

    std::array<std::uint8_t, CONTROL_DECODED_MAX> decoded {};
    std::array<std::uint8_t, CONTROL_ENCODED_MAX> encoded {};
    const std::size_t                             decoded_bytes = CONTROL_MIN_DECODED_BYTES + payload_bytes;
    decoded[0] = CONTROL_VERSION;
    decoded[1] = (std::uint8_t) type;
    protocol::ProtocolCodec::write_le16(decoded.data() + 2U, transaction);
    protocol::ProtocolCodec::write_le16(decoded.data() + 4U, payload_bytes);
    for (std::size_t index = 0U; index < payload_bytes; ++index) {
        decoded[6U + index] = payload[index];
    }
    const std::uint16_t crc = protocol::ProtocolCodec::crc16_ccitt(decoded.data(), 6U + payload_bytes);
    protocol::ProtocolCodec::write_le16(decoded.data() + 6U + payload_bytes, crc);
    std::size_t encoded_bytes = 0U;
    if (!protocol::CobsCodec::encode(decoded.data(), decoded_bytes, encoded.data(), encoded.size(), encoded_bytes)) return false;
    if (encoded_bytes + 1U > this->pending_tx.size()) return false;
    for (std::size_t index = 0U; index < encoded_bytes; ++index) {
        this->pending_tx[index] = encoded[index];
    }
    this->pending_tx[encoded_bytes] = 0U;
    this->pending_tx_bytes = (std::uint8_t) (encoded_bytes + 1U);
    this->pending_tx_offset = 0U;
    this->flush_tx();
    return true;
}

void ControlChannel::poll(TransportService& service) {
    this->owner_backend = service.backend;
    this->flush_tx();
    std::uint8_t                                  byte = 0U;
    std::array<std::uint8_t, CONTROL_DECODED_MAX> decoded {};
    for (std::size_t count = 0U; count < 64U; ++count) {
        // Keep a complete response in the bounded TX buffer before
        // accepting another command.  The UART backend may have no FIFO
        // space this iteration; consuming a command in that case would make
        // its response unrepeatable.
        if (this->pending_tx_bytes != 0U) break;
        if (!this->owner_backend->uart_receive(byte)) break;
        if (byte == 0U) {
            if (this->encoded_receive_bytes != 0U) {
                std::size_t decoded_bytes = 0U;
                if (!protocol::CobsCodec::decode(this->encoded_receive.data(),
                                                 this->encoded_receive_bytes,
                                                 decoded.data(),
                                                 decoded.size(),
                                                 decoded_bytes)) {
                    ++service.status_report.control_format_errors;
                } else {
                    this->handle_frame(service, decoded.data(), decoded_bytes);
                }
            }
            this->encoded_receive_bytes = 0U;
        } else if (this->encoded_receive_bytes < this->encoded_receive.size()) {
            this->encoded_receive[this->encoded_receive_bytes++] = byte;
        } else {
            ++service.status_report.control_format_errors;
            this->encoded_receive_bytes = 0U;
        }
    }
    this->flush_tx();
}

void ControlChannel::flush_tx() {
    if (this->owner_backend == nullptr || this->pending_tx_offset >= this->pending_tx_bytes) {
        return;
    }
    const std::size_t sent = this->owner_backend->uart_send(this->pending_tx.data() + this->pending_tx_offset,
                                                            this->pending_tx_bytes - this->pending_tx_offset);
    const std::size_t remaining = this->pending_tx_bytes - this->pending_tx_offset;
    this->pending_tx_offset = (std::uint8_t) (this->pending_tx_offset + (sent > remaining ? remaining : sent));
    if (this->pending_tx_offset >= this->pending_tx_bytes) {
        this->pending_tx_bytes = 0U;
        this->pending_tx_offset = 0U;
    }
}

void ControlChannel::flush_pending(TransportService& service) {
    this->owner_backend = service.backend;
    this->flush_tx();
    if (!this->pending) return;
    const CaptureState capture_state = service.capture_state();
    const bool         started = this->pending_type == (std::uint8_t) ControlType::START_CAPTURE
                                 || this->pending_type == (std::uint8_t) ControlType::RESTART_CAPTURE;
    const bool         stopped = this->pending_type == (std::uint8_t) ControlType::STOP_CAPTURE;
    if (capture_state == CaptureState::FAULT) {
        if (this->pending_tx_bytes != 0U) return;
        if (!this->send_reply(ControlType::NACK, this->pending_transaction, nullptr, 0U)) return;
        this->remember_reply(this->pending_type, this->pending_transaction, ControlType::NACK, nullptr, 0U);
        this->pending = false;
        return;
    }
    if ((started && capture_state != CaptureState::RUNNING) || (stopped && capture_state != CaptureState::STOPPED)) return;

    std::array<std::uint8_t, 2U> reply {};
    ControlType                  reply_type = ControlType::ACK;
    std::uint16_t                reply_bytes = 0U;
    if (started) {
        reply_type = ControlType::EPOCH_STARTED;
        protocol::ProtocolCodec::write_le16(reply.data(), service.status_report.capture_epoch);
        reply_bytes = 2U;
    }
    if (!this->send_reply(reply_type, this->pending_transaction, reply.data(), reply_bytes)) return;
    this->remember_reply(this->pending_type, this->pending_transaction, reply_type, reply.data(), reply_bytes);
    this->pending = false;
    this->flush_tx();
}

bool ControlChannel::is_duplicate(std::uint8_t request_type, std::uint16_t transaction) const {
    return request_type == this->last_control_type && transaction == this->last_control_transaction;
}

void ControlChannel::remember_reply(std::uint8_t        request_type,
                                    std::uint16_t       transaction,
                                    ControlType         reply_type,
                                    const std::uint8_t* payload,
                                    std::uint16_t       payload_bytes) {
    this->last_control_type = request_type;
    this->last_control_transaction = transaction;
    this->last_reply_type = reply_type;
    this->last_reply_bytes = payload_bytes;
    for (std::size_t index = 0U; index < payload_bytes; ++index) {
        this->last_reply[index] = payload[index];
    }
}

void ControlChannel::handle_frame(TransportService& service, const std::uint8_t* frame, std::size_t frame_bytes) {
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
    const std::uint16_t transaction = protocol::ProtocolCodec::read_le16(frame + 2U);
    if (this->pending && frame[1] == this->pending_type && transaction == this->pending_transaction) return;
    // Only capture-control commands are serialized behind a pending state
    // change; queries and configuration are still answered immediately.
    const bool capture_control = frame[1] == (std::uint8_t) ControlType::START_CAPTURE
                                 || frame[1] == (std::uint8_t) ControlType::STOP_CAPTURE
                                 || frame[1] == (std::uint8_t) ControlType::RESTART_CAPTURE;
    if (this->pending && capture_control) {
        this->send_reply(ControlType::NACK, transaction, nullptr, 0U);
        return;
    }
    if (this->is_duplicate(frame[1], transaction)) {
        this->send_reply(this->last_reply_type, transaction, this->last_reply.data(), this->last_reply_bytes);
        return;
    }

    const ControlType            type = (ControlType) frame[1];
    std::array<std::uint8_t, 8U> reply {};
    ControlType                  reply_type = ControlType::NACK;
    std::uint16_t                reply_bytes = 0U;
    bool                         accepted = false;
    switch (type) {
    case ControlType::HELLO:
    case ControlType::STATUS:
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
        reply_type = ControlType::NACK;
        accepted = true;
        break;
    case ControlType::START_CAPTURE:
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
        accepted = true;
        break;
    }
    if (!accepted && type != ControlType::CONFIGURE_CAPTURE) {
        reply_type = ControlType::NACK;
        reply_bytes = 0U;
    }
    const bool state_change
        = type == ControlType::START_CAPTURE || type == ControlType::STOP_CAPTURE || type == ControlType::RESTART_CAPTURE;
    if (state_change && accepted) {
        this->pending = true;
        this->pending_type = frame[1];
        this->pending_transaction = transaction;
        return;
    }
    if (this->send_reply(reply_type, transaction, reply.data(), reply_bytes)) {
        this->remember_reply(frame[1], transaction, reply_type, reply.data(), reply_bytes);
    }
}

} // namespace ft::transport::internal
