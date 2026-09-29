#include "transport/internal/control_channel.hpp"

#include <board.h>

#include "transport/protocol/cobs_codec.hpp"
#include "transport/protocol/protocol_codec.hpp"
#include "transport/transport_service.hpp"

namespace ft::transport::internal {

void ControlChannel::reset() {
    encoded_receive_.fill(0U);
    encoded_receive_bytes_ = 0U;
    last_control_type_ = 0xFFU;
    last_control_transaction_ = 0U;
    last_reply_type_ = ControlType::NACK;
    last_reply_.fill(0U);
    last_reply_bytes_ = 0U;
}

void ControlChannel::send_reply(
    ControlType type,
    std::uint16_t transaction,
    const std::uint8_t* payload,
    std::uint16_t payload_bytes
) {
    if (payload_bytes > k_control_max_payload) return;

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
    )) return;

    UART_Send(UART1, encoded.data(), (unsigned int) encoded_bytes);
    UART_SendCh(UART1, 0U);
}

void ControlChannel::poll(TransportService& service) {
    std::uint8_t byte = 0U;
    std::array<std::uint8_t, k_control_decoded_max> decoded{};

    while (UART_ReceiveCh(UART1, &byte, 0U) != 0U) {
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
    switch (type) {
    case ControlType::HELLO:
    case ControlType::STATUS:
        protocol::ProtocolCodec::write_le16(
            reply.data() + 0U,
            service.state_.status.capture_epoch
        );
        protocol::ProtocolCodec::write_le32(
            reply.data() + 2U,
            service.state_.status.records_sent
        );
        reply[6] = service.state_.status.capture_active ? 1U : 0U;
        reply[7] = service.state_.status.pinmap_ready ? 1U : 0U;
        send_reply(ControlType::ACK, transaction, reply.data(), 8U);
        break;
    case ControlType::CONFIGURE_CAPTURE:
        send_reply(ControlType::ACK, transaction, nullptr, 0U);
        remember_reply(
            frame[1],
            transaction,
            ControlType::ACK,
            nullptr,
            0U
        );
        break;
    case ControlType::START_CAPTURE:
    case ControlType::RESTART_CAPTURE:
        service.begin_new_epoch();
        protocol::ProtocolCodec::write_le16(
            reply.data(),
            service.state_.status.capture_epoch
        );
        send_reply(
            ControlType::EPOCH_STARTED,
            transaction,
            reply.data(),
            2U
        );
        remember_reply(
            frame[1],
            transaction,
            ControlType::EPOCH_STARTED,
            reply.data(),
            2U
        );
        break;
    case ControlType::STOP_CAPTURE:
        service.state_.status.capture_active = false;
        send_reply(ControlType::ACK, transaction, nullptr, 0U);
        remember_reply(
            frame[1],
            transaction,
            ControlType::ACK,
            nullptr,
            0U
        );
        break;
    default:
        send_reply(ControlType::NACK, transaction, nullptr, 0U);
        break;
    }
}

}  // namespace ft::transport::internal
