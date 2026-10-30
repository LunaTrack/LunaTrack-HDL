#include "transport/internal/control_channel.hpp"

#include <initializer_list>

#include "transport/protocol/cobs_codec.hpp"
#include "transport/protocol/protocol_codec.hpp"
#include "transport/transport_service.hpp"

namespace ft::transport {

void ControlReply::ack(std::uint8_t request_type) {
    this->type = ControlType::ACK;
    this->payload[0] = request_type;
    this->payload_bytes = 1U;
}

void ControlReply::nack(std::uint8_t request_type, ControlReason reason, std::uint8_t detail) {
    this->type = ControlType::NACK;
    this->payload[0] = request_type;
    this->payload[1] = (std::uint8_t) reason;
    this->payload[2] = detail;
    this->payload_bytes = 3U;
}

bool ControlReply::append(const std::uint8_t* bytes, std::size_t count) {
    if (count > this->payload.size() - this->payload_bytes) return false;
    for (std::size_t index = 0U; index < count; ++index) this->payload[this->payload_bytes + index] = bytes[index];
    this->payload_bytes = (std::uint16_t) (this->payload_bytes + count);
    return true;
}

bool ControlReply::append_u8(std::uint8_t value) {
    return this->append(&value, 1U);
}

bool ControlReply::append_le16(std::uint16_t value) {
    std::uint8_t bytes[2];
    protocol::ProtocolCodec::write_le16(bytes, value);
    return this->append(bytes, sizeof(bytes));
}

bool ControlReply::append_le32(std::uint32_t value) {
    std::uint8_t bytes[4];
    protocol::ProtocolCodec::write_le32(bytes, value);
    return this->append(bytes, sizeof(bytes));
}

} // namespace ft::transport

namespace ft::transport::internal {

namespace {

// Longest firmware version string HELLO carries.
constexpr std::size_t VERSION_MAX_BYTES = 32U;

// True for the commands that change state. At most one is outstanding; their
// replies are deferred until the change has finished.
bool is_state_changing(std::uint8_t type) {
    return type == (std::uint8_t) ControlType::START_CAPTURE || type == (std::uint8_t) ControlType::STOP_CAPTURE
           || type == (std::uint8_t) ControlType::RESTART_CAPTURE || type == (std::uint8_t) ControlType::CONFIGURE_CAPTURE;
}

// Length of a string, at most limit bytes.
std::size_t bounded_length(const char* text, std::size_t limit) {
    std::size_t length = 0U;
    while (text != nullptr && length < limit && text[length] != '\0') ++length;
    return length;
}

} // namespace

void ControlChannel::reset(TransportBackend& backend) {
    // Clear both frame buffers and their lengths.
    this->rx_frame.fill(0U);
    this->tx_frame.fill(0U);
    this->rx_frame_bytes = 0U;
    this->frame_ready = false;
    this->tx_frame_bytes = 0U;
    this->tx_frame_offset = 0U;

    // Forget any cached reply, deferred command and queued event from the previous run.
    this->last_reply = ReplyCache {};
    this->deferred = DeferredReply {};
    this->event_head = 0U;
    this->event_count = 0U;
    this->reported_state = CaptureState::STOPPED;

    this->backend = &backend;
}

void ControlChannel::start_line() {
    // The C5 sees line noise while this side is in reset and its UART comes up.
    // A delimiter first ends that noise as a frame of its own, so it cannot
    // corrupt the first real frame. The empty TX FIFO takes the byte at once.
    const std::uint8_t delimiter = 0U;

    if (this->backend != nullptr) this->backend->uart_send(&delimiter, 1U);
}

bool ControlChannel::send_frame(ControlType         type,
                                std::uint16_t       transaction,
                                const std::uint8_t* payload,
                                std::uint16_t       payload_bytes) {
    // Refuse oversized payloads, and refuse to overwrite a frame that is still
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
    this->tx_frame_bytes = (std::uint16_t) (encoded_bytes + 1U);
    this->tx_frame_offset = 0U;

    // Send as much as the FIFO accepts now; the rest goes out from later calls.
    this->flush_tx_frame();
    return true;
}

bool ControlChannel::send_reply(std::uint16_t transaction, const ControlReply& reply) {
    return this->send_frame(reply.type, transaction, reply.payload.data(), reply.payload_bytes);
}

void ControlChannel::poll(TransportService& service) {
    // Send any frame that the FIFO was too full to take on the last call.
    this->flush_tx_frame();

    // A request completed while a frame was still going out runs now, once the
    // TX buffer is free for its reply.
    if (this->frame_ready) {
        if (this->tx_frame_bytes != 0U) return;
        this->frame_ready = false;
        this->execute_rx_frame(service);
    }

    // Read at most 64 bytes per call. Reading continues while a LOG frame is being
    // sent, because the 16-byte UART FIFO would overflow during its 2.7 ms.
    std::uint8_t byte = 0U;
    for (std::size_t count = 0U; count < 64U; ++count) {
        if (!this->backend->uart_receive(byte)) break;

        if (byte == 0U) {
            // A 0x00 byte ends the frame. An empty frame (two delimiters in a
            // row) is ignored.
            if (this->rx_frame_bytes == 0U) continue;

            // A reply must fit the TX buffer before the command runs, or its
            // response could not be repeated: hold the frame and stop reading.
            if (this->tx_frame_bytes != 0U) {
                this->frame_ready = true;
                break;
            }
            this->execute_rx_frame(service);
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

void ControlChannel::execute_rx_frame(TransportService& service) {
    // COBS-decode the collected bytes. A decode failure is a format error.
    std::array<std::uint8_t, CONTROL_DECODED_MAX> decoded {};
    std::size_t                                   decoded_bytes = 0U;
    if (!protocol::CobsCodec::decode(this->rx_frame.data(),
                                     this->rx_frame_bytes,
                                     decoded.data(),
                                     decoded.size(),
                                     decoded_bytes)) {
        ++service.status_report.control_format_errors;
    } else {
        this->handle_frame(service, decoded.data(), decoded_bytes);
    }

    // Start collecting the next frame, whether or not this one was valid.
    this->rx_frame_bytes = 0U;
}

void ControlChannel::flush_tx_frame() {
    // Nothing to send, or the backend is not bound yet.
    if (this->backend == nullptr || this->tx_frame_offset >= this->tx_frame_bytes) {
        return;
    }

    // Send from the current offset. The UART may accept only part of the frame.
    const std::size_t remaining = (std::size_t) (this->tx_frame_bytes - this->tx_frame_offset);
    const std::size_t sent = this->backend->uart_send(this->tx_frame.data() + this->tx_frame_offset, remaining);

    // Advance the offset, clamping to the bytes that remained in case the backend
    // reports more than it was given.
    this->tx_frame_offset = (std::uint16_t) (this->tx_frame_offset + (sent > remaining ? remaining : sent));

    // Whole frame is out: release the TX buffer for the next one.
    if (this->tx_frame_offset >= this->tx_frame_bytes) {
        this->tx_frame_bytes = 0U;
        this->tx_frame_offset = 0U;
    }
}

bool ControlChannel::send_now(ControlType type, const std::uint8_t* payload, std::uint16_t payload_bytes) {
    if (this->backend == nullptr) return false;

    // The UART always drains, so these waits end; a frame takes at most 2.7 ms.
    while (this->tx_frame_bytes != 0U) this->flush_tx_frame();
    if (!this->send_frame(type, 0U, payload, payload_bytes)) return false;
    while (this->tx_frame_bytes != 0U) this->flush_tx_frame();
    return true;
}

void ControlChannel::send_pending(TransportService& service) {
    // Send any frame still waiting for FIFO space before deciding anything new.
    this->flush_tx_frame();
    this->track_capture_state(service);

    // Priority: the deferred reply, then the channel's own events, then the
    // handler's EVENTs and LOG lines. Each goes out only into a free TX buffer.
    if (this->tx_frame_bytes != 0U) return;
    if (this->deferred.active && this->finish_deferred(service)) return;
    if (this->tx_frame_bytes != 0U) return;

    if (this->event_count != 0U) {
        const OwnEvent& event = this->events[this->event_head];
        if (this->send_frame(ControlType::EVENT, 0U, event.payload.data(), event.payload_bytes)) {
            this->event_head = (std::uint8_t) ((this->event_head + 1U) % this->events.size());
            --this->event_count;
        }
        return;
    }

    if (this->handler == nullptr) return;

    ControlType                                   type = ControlType::LOG;
    std::array<std::uint8_t, CONTROL_MAX_PAYLOAD> payload {};
    std::uint16_t                                 payload_bytes = 0U;
    if (this->handler->next_unsolicited(type, payload.data(), payload_bytes)) {
        this->send_frame(type, 0U, payload.data(), payload_bytes);
    }
}

bool ControlChannel::finish_deferred(TransportService& service) {
    ControlReply reply;

    if (this->deferred.request_type == (std::uint8_t) ControlType::CONFIGURE_CAPTURE) {
        // The application finishes the configuration at its own pace.
        if (this->handler == nullptr || this->handler->poll_configure(reply) == ConfigureProgress::PENDING) return false;
    } else {
        // START and RESTART wait for RUNNING and reply EPOCH_STARTED. STOP waits for
        // STOPPED and replies ACK. A FAULT ends the transition without success.
        const CaptureState capture_state = service.capture_state();
        const bool         started = this->deferred.request_type == (std::uint8_t) ControlType::START_CAPTURE
                                     || this->deferred.request_type == (std::uint8_t) ControlType::RESTART_CAPTURE;

        // A RESTART accepted in FAULT stays in FAULT until the stop has finished.
        if (capture_state == CaptureState::FAULT && service.restart_after_stop) return false;
        if (capture_state == CaptureState::FAULT) {
            reply.nack(this->deferred.request_type, ControlReason::FAILED, (std::uint8_t) service.status_report.fault);
        } else if (started) {
            if (capture_state != CaptureState::RUNNING) return false;
            reply.type = ControlType::EPOCH_STARTED;
            reply.payload[0] = this->deferred.request_type;
            reply.payload_bytes = 1U;
            reply.append_le16(service.status_report.capture_epoch);
        } else {
            if (capture_state != CaptureState::STOPPED) return false;
            reply.ack(this->deferred.request_type);
        }
    }

    // Send, then cache the reply so a retransmission gets the same answer. The
    // command is cleared only after the reply is queued, so a full TX buffer leaves
    // it pending for the next call.
    if (!this->send_reply(this->deferred.transaction, reply)) return false;
    this->cache_reply(this->deferred.request_type, this->deferred.transaction, reply);
    this->deferred.active = false;
    return true;
}

void ControlChannel::track_capture_state(TransportService& service) {
    const CaptureState state = service.capture_state();
    if (state == this->reported_state) return;
    this->reported_state = state;

    // A fault is the only change the C5 did not ask for. Report its cause, then the
    // new state. When the FIFO is full the oldest unsent event stays, since the
    // C5 can always read the current state with STATUS.
    if (state != CaptureState::FAULT) return;

    // Both events carry a code byte, then the fault or state, then the epoch.
    const std::uint16_t epoch = service.status_report.capture_epoch;
    const std::uint8_t  epoch_low = (std::uint8_t) (epoch & 0xFFU);
    const std::uint8_t  epoch_high = (std::uint8_t) (epoch >> 8U);
    OwnEvent            fault_event {};
    OwnEvent            state_event {};
    fault_event.payload
        = { (std::uint8_t) ControlEvent::CAPTURE_FAULT, (std::uint8_t) service.status_report.fault, epoch_low, epoch_high };
    fault_event.payload_bytes = 4U;
    state_event.payload = { (std::uint8_t) ControlEvent::CAPTURE_STATE, (std::uint8_t) state, epoch_low, epoch_high };
    state_event.payload_bytes = 4U;

    for (const OwnEvent& event : { fault_event, state_event }) {
        if (this->event_count == this->events.size()) return;
        this->events[(this->event_head + this->event_count) % this->events.size()] = event;
        ++this->event_count;
    }
}

// The raw request byte and the transaction id are distinct wire fields; every caller
// passes them straight from the frame or the deferred reply.
// NOLINTNEXTLINE(bugprone-easily-swappable-parameters)
void ControlChannel::cache_reply(std::uint8_t request_type, std::uint16_t transaction, const ControlReply& reply) {
    this->last_reply.request_type = request_type;
    this->last_reply.transaction = transaction;
    this->last_reply.reply = reply;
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

    // Transaction id 0 is reserved for unsolicited frames; a request never uses it.
    const std::uint8_t  request_type = frame[1];
    const std::uint16_t transaction = protocol::ProtocolCodec::read_le16(frame + 2U);
    if (transaction == 0U) {
        ++service.status_report.control_format_errors;
        return;
    }

    // Retransmission of the command that is still deferred: ignore it. Its reply
    // will be sent once the command finishes.
    if (this->deferred.active && request_type == this->deferred.request_type && transaction == this->deferred.transaction) return;

    // Retransmission of the last answered command: replay the cached reply
    // without running the command again.
    if (request_type == this->last_reply.request_type && transaction == this->last_reply.transaction) {
        this->send_reply(transaction, this->last_reply.reply);
        return;
    }

    // Another state-changing command while one is deferred: BUSY. Queries are
    // still answered.
    ControlReply reply;
    if (this->deferred.active && is_state_changing(request_type)) {
        reply.nack(request_type, ControlReason::BUSY);
        this->send_reply(transaction, reply);
        return;
    }

    bool deferred_now = false;
    this->answer(service, request_type, frame + 6U, payload_bytes, reply, deferred_now);

    // An accepted state change is answered later by send_pending().
    if (deferred_now) {
        this->deferred.active = true;
        this->deferred.request_type = request_type;
        this->deferred.transaction = transaction;
        return;
    }

    // Otherwise answer now and cache the reply for replay.
    if (this->send_reply(transaction, reply)) this->cache_reply(request_type, transaction, reply);
}

void ControlChannel::answer(TransportService&   service,
                            std::uint8_t        request_type,
                            const std::uint8_t* payload,
                            std::uint16_t       payload_bytes,
                            ControlReply&       reply,
                            bool&               deferred_now) {
    const TransportStatus& status = service.status_report;
    const CaptureState     state = service.capture_state();

    // Requests without a payload must not carry one.
    const bool payload_free = request_type != (std::uint8_t) ControlType::CONFIGURE_CAPTURE
                              && request_type != (std::uint8_t) ControlType::SET_LOG_LEVEL;
    if (payload_free && payload_bytes != 0U) {
        reply.nack(request_type, ControlReason::INVALID_PARAM);
        return;
    }

    switch ((ControlType) request_type) {
    case ControlType::HELLO: {
        // Result: version, boot_id, reset cause, capture state and epoch, XCLK,
        // per-camera status and chip ID, bitstream hash prefix, firmware version.
        ControlIdentity identity {};
        if (this->handler != nullptr) this->handler->identity(identity);
        const std::size_t version_bytes = bounded_length(identity.firmware_version, VERSION_MAX_BYTES);

        reply.ack(request_type);
        reply.append_u8(CONTROL_VERSION);
        reply.append_le32(identity.boot_id);
        reply.append_u8(identity.reset_cause);
        reply.append_u8((std::uint8_t) state);
        reply.append_le16(status.capture_epoch);
        reply.append_le32(identity.xclk_hz);
        for (std::size_t camera = 0U; camera < TRANSPORT_STREAM_COUNT; ++camera) {
            reply.append_u8(identity.camera_status[camera]);
            reply.append_u8(identity.chip_id[camera]);
        }
        reply.append(identity.bitstream_sha256_prefix.data(), identity.bitstream_sha256_prefix.size());
        reply.append_u8((std::uint8_t) version_bytes);
        reply.append(reinterpret_cast<const std::uint8_t*>(identity.firmware_version), version_bytes);
        return;
    }
    case ControlType::STATUS: {
        reply.ack(request_type);
        reply.append_u8((std::uint8_t) state);
        reply.append_le16(status.capture_epoch);
        reply.append_le32(status.records_sent);
        reply.append_le32(status.spi_errors);
        reply.append_le32(status.ready_low_polls);
        reply.append_le32(status.source_overruns);
        reply.append_le32(status.queue_overruns);
        reply.append_le32(status.crc_errors);
        reply.append_le32(status.dma_errors);
        reply.append_le32(status.control_crc_errors);
        reply.append_le32(status.control_format_errors);
        const std::array<std::uint8_t, TRANSPORT_STREAM_COUNT> cameras
            = this->handler != nullptr ? this->handler->camera_status() : std::array<std::uint8_t, TRANSPORT_STREAM_COUNT> {};
        reply.append(cameras.data(), cameras.size());
        reply.append_le32(this->handler != nullptr ? this->handler->log_lines_dropped() : 0U);
        return;
    }
    case ControlType::CONFIGURE_CAPTURE:
        if (this->handler == nullptr) {
            reply.nack(request_type, ControlReason::UNSUPPORTED);
            return;
        }
        deferred_now = this->handler->configure(payload, payload_bytes, state, reply) == ConfigureProgress::PENDING;
        return;
    case ControlType::SET_LOG_LEVEL:
        if (payload_bytes != 2U || this->handler == nullptr || !this->handler->set_log_level(payload[0], payload[1] != 0U)) {
            reply.nack(request_type, this->handler == nullptr ? ControlReason::UNSUPPORTED : ControlReason::INVALID_PARAM);
            return;
        }
        reply.ack(request_type);
        return;
    case ControlType::START_CAPTURE:
    case ControlType::STOP_CAPTURE:
    case ControlType::RESTART_CAPTURE: {
        // A START refused in FAULT names the latched fault; the C5 then restarts.
        bool accepted = false;
        if (request_type == (std::uint8_t) ControlType::START_CAPTURE) accepted = service.request_start();
        else if (request_type == (std::uint8_t) ControlType::STOP_CAPTURE) accepted = service.request_stop();
        else accepted = service.request_restart();

        if (accepted) {
            deferred_now = true;
            return;
        }
        reply.nack(request_type,
                   ControlReason::INVALID_STATE,
                   state == CaptureState::FAULT ? (std::uint8_t) status.fault : CONTROL_NO_DETAIL);
        return;
    }
    default:
        reply.nack(request_type, ControlReason::UNSUPPORTED);
        return;
    }
}

} // namespace ft::transport::internal
