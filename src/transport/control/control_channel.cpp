#include "transport/internal/control_channel.hpp"

#include "transport/protocol/cobs_codec.hpp"
#include "transport/protocol/protocol_codec.hpp"
#include "transport/transport_service.hpp"

namespace ft::transport::internal {

void ControlChannel::reset() {
    encoded_receive_.fill(0U);
    pending_tx_.fill(0U);
    encoded_receive_bytes_ = 0U;
    pending_tx_bytes_ = 0U;
    pending_tx_offset_ = 0U;
    last_control_type_ = 0xFFU;
    last_control_transaction_ = 0U;
    last_reply_type_ = ControlType::NACK;
    last_reply_.fill(0U);
    last_reply_bytes_ = 0U;
    pending_ = false;
    pending_type_ = 0xFFU;
    pending_transaction_ = 0U;
    owner_backend_ = nullptr;
}

bool ControlChannel::send_reply(
    ControlType type,
    std::uint16_t transaction,
    const std::uint8_t* payload,
    std::uint16_t payload_bytes
) {
    if (payload_bytes > k_control_max_payload) return false;
    if (pending_tx_bytes_ != 0U) return false;

    std::array<std::uint8_t, k_control_decoded_max> decoded{};
    std::array<std::uint8_t, k_control_encoded_max> encoded{};
    const std::size_t decoded_bytes =
        k_control_min_decoded_bytes + payload_bytes;
    decoded[0] = k_control_version;
    decoded[1] = (std::uint8_t) type;
    protocol::ProtocolCodec::write_le16(decoded.data() + 2U, transaction);
    protocol::ProtocolCodec::write_le16(decoded.data() + 4U, payload_bytes);
    for (std::size_t index = 0U; index < payload_bytes; ++index) {
        decoded[6U + index] = payload[index];
    }
    const std::uint16_t crc = protocol::ProtocolCodec::crc16_ccitt(
        decoded.data(),
        6U + payload_bytes
    );
    protocol::ProtocolCodec::write_le16(
        decoded.data() + 6U + payload_bytes,
        crc
    );
    std::size_t encoded_bytes = 0U;
    if (!protocol::CobsCodec::encode(
        decoded.data(),
        decoded_bytes,
        encoded.data(),
        encoded.size(),
        encoded_bytes
    )) return false;
    if (encoded_bytes + 1U > pending_tx_.size()) return false;
    for (std::size_t index = 0U; index < encoded_bytes; ++index) {
        pending_tx_[index] = encoded[index];
    }
    pending_tx_[encoded_bytes] = 0U;
    pending_tx_bytes_ = (std::uint8_t) (encoded_bytes + 1U);
    pending_tx_offset_ = 0U;
    flush_tx();
    return true;
}

void ControlChannel::poll(TransportService& service) {
    owner_backend_ = service.backend_;
    flush_tx();
    std::uint8_t byte = 0U;
    std::array<std::uint8_t, k_control_decoded_max> decoded{};
    for (std::size_t count = 0U; count < 64U; ++count) {
        // Keep a complete response in the bounded TX buffer before
        // accepting another command.  The UART backend may have no FIFO
        // space this iteration; consuming a command in that case would make
        // its response unrepeatable.
        if (pending_tx_bytes_ != 0U) break;
        if (!owner_backend_->uart_receive(byte)) break;
        if (byte == 0U) {
            if (encoded_receive_bytes_ != 0U) {
                std::size_t decoded_bytes = 0U;
                if (!protocol::CobsCodec::decode(
                    encoded_receive_.data(),
                    encoded_receive_bytes_,
                    decoded.data(),
                    decoded.size(),
                    decoded_bytes
                )) {
                    ++service.state_.status.control_format_errors;
                } else {
                    handle_frame(service, decoded.data(), decoded_bytes);
                }
            }
            encoded_receive_bytes_ = 0U;
        } else if (encoded_receive_bytes_ < encoded_receive_.size()) {
            encoded_receive_[encoded_receive_bytes_++] = byte;
        } else {
            ++service.state_.status.control_format_errors;
            encoded_receive_bytes_ = 0U;
        }
    }
    flush_tx();
}

void ControlChannel::flush_tx() {
    if (owner_backend_ == nullptr || pending_tx_offset_ >= pending_tx_bytes_) {
        return;
    }
    const std::size_t sent = owner_backend_->uart_send(
        pending_tx_.data() + pending_tx_offset_,
        pending_tx_bytes_ - pending_tx_offset_
    );
    const std::size_t remaining = pending_tx_bytes_ - pending_tx_offset_;
    pending_tx_offset_ = (std::uint8_t) (
        pending_tx_offset_ + (sent > remaining ? remaining : sent)
    );
    if (pending_tx_offset_ >= pending_tx_bytes_) {
        pending_tx_bytes_ = 0U;
        pending_tx_offset_ = 0U;
    }
}

void ControlChannel::flush_pending(TransportService& service) {
    owner_backend_ = service.backend_;
    flush_tx();
    if (!pending_) return;
    const CaptureState capture_state = service.capture_state();
    const bool started =
        pending_type_ == (std::uint8_t) ControlType::START_CAPTURE ||
        pending_type_ == (std::uint8_t) ControlType::RESTART_CAPTURE;
    const bool stopped =
        pending_type_ == (std::uint8_t) ControlType::STOP_CAPTURE;
    if (
        capture_state == CaptureState::FAULT ||
        (started && capture_state == CaptureState::FAULT)
    ) {
        if (pending_tx_bytes_ != 0U) return;
        if (!send_reply(
            ControlType::NACK,
            pending_transaction_,
            nullptr,
            0U
        )) return;
        remember_reply(
            pending_type_,
            pending_transaction_,
            ControlType::NACK,
            nullptr,
            0U
        );
        pending_ = false;
        return;
    }
    if (
        (started && capture_state != CaptureState::RUNNING) ||
        (stopped && capture_state != CaptureState::STOPPED)
    ) return;

    std::array<std::uint8_t, 2U> reply{};
    ControlType reply_type = ControlType::ACK;
    std::uint16_t reply_bytes = 0U;
    if (started) {
        reply_type = ControlType::EPOCH_STARTED;
        protocol::ProtocolCodec::write_le16(
            reply.data(),
            service.state_.status.capture_epoch
        );
        reply_bytes = 2U;
    }
    if (!send_reply(
        reply_type,
        pending_transaction_,
        reply.data(),
        reply_bytes
    )) return;
    remember_reply(
        pending_type_,
        pending_transaction_,
        reply_type,
        reply.data(),
        reply_bytes
    );
    pending_ = false;
    flush_tx();
}

bool ControlChannel::is_duplicate(
    std::uint8_t request_type,
    std::uint16_t transaction
) const {
    return request_type == last_control_type_ &&
           transaction == last_control_transaction_;
}

void ControlChannel::remember_reply(
    std::uint8_t request_type,
    std::uint16_t transaction,
    ControlType reply_type,
    const std::uint8_t* payload,
    std::uint16_t payload_bytes
) {
    last_control_type_ = request_type;
    last_control_transaction_ = transaction;
    last_reply_type_ = reply_type;
    last_reply_bytes_ = payload_bytes;
    for (std::size_t index = 0U; index < payload_bytes; ++index) {
        last_reply_[index] = payload[index];
    }
}

void ControlChannel::handle_frame(
    TransportService& service,
    const std::uint8_t* frame,
    std::size_t frame_bytes
) {
    if (
        frame_bytes < k_control_min_decoded_bytes ||
        frame[0] != k_control_version
    ) {
        ++service.state_.status.control_format_errors;
        return;
    }
    const std::uint16_t payload_bytes =
        protocol::ProtocolCodec::read_le16(frame + 4U);
    if (
        payload_bytes > k_control_max_payload ||
        frame_bytes != k_control_min_decoded_bytes + payload_bytes
    ) {
        ++service.state_.status.control_format_errors;
        return;
    }
    const std::uint16_t expected_crc =
        protocol::ProtocolCodec::read_le16(frame + 6U + payload_bytes);
    if (
        expected_crc != protocol::ProtocolCodec::crc16_ccitt(
            frame,
            6U + payload_bytes
        )
    ) {
        ++service.state_.status.control_crc_errors;
        return;
    }
    const std::uint16_t transaction =
        protocol::ProtocolCodec::read_le16(frame + 2U);
    if (
        pending_ &&
        frame[1] == pending_type_ &&
        transaction == pending_transaction_
    ) return;
    if (pending_) {
        send_reply(ControlType::NACK, transaction, nullptr, 0U);
        return;
    }
    if (is_duplicate(frame[1], transaction)) {
        send_reply(
            last_reply_type_,
            transaction,
            last_reply_.data(),
            last_reply_bytes_
        );
        return;
    }

    const ControlType type = (ControlType) frame[1];
    std::array<std::uint8_t, 8U> reply{};
    ControlType reply_type = ControlType::NACK;
    std::uint16_t reply_bytes = 0U;
    bool accepted = false;
    switch (type) {
    case ControlType::HELLO:
    case ControlType::STATUS:
        protocol::ProtocolCodec::write_le16(
            reply.data(),
            service.state_.status.capture_epoch
        );
        protocol::ProtocolCodec::write_le32(
            reply.data() + 2U,
            service.state_.status.records_sent
        );
        reply[6] = service.state_.status.capture_active ? 1U : 0U;
        reply[7] = service.state_.status.pinmap_ready ? 1U : 0U;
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
    const bool state_change =
        type == ControlType::START_CAPTURE ||
        type == ControlType::STOP_CAPTURE ||
        type == ControlType::RESTART_CAPTURE;
    if (state_change && accepted) {
        pending_ = true;
        pending_type_ = frame[1];
        pending_transaction_ = transaction;
        return;
    }
    if (send_reply(reply_type, transaction, reply.data(), reply_bytes)) {
        remember_reply(
            frame[1], transaction, reply_type, reply.data(), reply_bytes
        );
    }
}

}  // namespace ft::transport::internal
