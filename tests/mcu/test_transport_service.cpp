#include <array>
#include <cassert>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <deque>
#include <vector>

#include "assertions/assertion_handler.hpp"
#include "transport/protocol/cobs_codec.hpp"
#include "transport/protocol/protocol_codec.hpp"
#include "transport/transport_service.hpp"

namespace {

using ft::transport::BackendPoll;
using ft::transport::CaptureState;
using ft::transport::TransportService;
using ft::transport::internal::TransportBackend;

// Reference IEEE CRC-32 (reflected polynomial 0xEDB88320, initial value and final
// XOR 0xFFFFFFFF). The fake backend reports this CRC for the metadata bytes only.
std::uint32_t crc32_ieee(const void* data, std::size_t bytes) {
    const std::uint8_t* source = static_cast<const std::uint8_t*>(data);
    std::uint32_t       crc = 0xFFFFFFFFU;
    for (std::size_t index = 0U; index < bytes; ++index) {
        crc ^= source[index];
        for (unsigned int bit = 0U; bit < 8U; ++bit) {
            crc = (crc >> 1U) ^ ((crc & 1U) != 0U ? 0xEDB88320U : 0U);
        }
    }
    return crc ^ 0xFFFFFFFFU;
}

// Decodes the first COBS frame of a TX capture into its decoded bytes.
std::vector<std::uint8_t> decode_reply(const std::vector<std::uint8_t>& tx) {
    std::size_t length = 0U;
    while (length < tx.size() && tx[length] != 0U) ++length;
    std::array<std::uint8_t, ft::transport::CONTROL_DECODED_MAX> decoded {};
    std::size_t                                                  decoded_bytes = 0U;
    const bool ok = ft::transport::protocol::CobsCodec::decode(tx.data(), length, decoded.data(), decoded.size(), decoded_bytes);
    assert(ok);
    return std::vector<std::uint8_t>(decoded.begin(), decoded.begin() + decoded_bytes);
}

// Host model of the transport backend. Every hardware signal is a plain field, and
// the test drives it directly: chunk_event() toggles a GPIO4 chunk bit, advance()
// moves the clock, and each poll_* call completes its stage one step at a time unless
// the test has held or failed it. The single-threaded host run never races the ISR,
// so critical sections are no-ops.
class FakeBackend final : public TransportBackend {
public:
    // Backend interface: GPIO and lifecycle signals.
    void         initialize() override {}
    std::uint8_t gpio4_levels() const override {
        return this->gpio4;
    }
    bool capture_status() const override {
        return this->capture_status_level;
    }
    bool ahb_overflow() const override {
        return this->overflow;
    }
    bool c5_ready() const override {
        return this->ready;
    }
    // With auto-acknowledge on, the capture-status level follows CAPTURE_CTRL. Lowering
    // CAPTURE_CTRL also clears the chunk bits and the overflow flag.
    void set_capture_ctrl(bool enabled) override {
        this->capture_ctrl_level = enabled;
        if (this->auto_acknowledge) this->capture_status_level = enabled;
        if (!enabled) {
            this->gpio4 = 0U;
            this->overflow = false;
        }
    }
    void clear_gpio4_interrupt(std::uint8_t) override {}

    // Backend interface: UART. The RX queue is fed by push_uart(); TX is captured for the test.
    bool uart_receive(std::uint8_t& value) override {
        if (this->rx.empty()) return false;
        value = this->rx.front();
        this->rx.pop_front();
        return true;
    }
    std::size_t uart_send(const std::uint8_t* data, std::size_t bytes) override {
        const std::size_t accepted = bytes < this->uart_tx_limit ? bytes : this->uart_tx_limit;
        this->tx.insert(this->tx.end(), data, data + accepted);
        return accepted;
    }

    // Backend interface: time, controlled by advance().
    std::uint32_t now_us() const override {
        return this->now;
    }

    // Backend interface: CRC stage. The CRC value is ready at once; poll_crc() reports it
    // on the next call, unless the test holds it or makes it fail.
    void start_crc(const std::uint8_t* metadata,
                   std::size_t         metadata_bytes,
                   const std::uint8_t* payload,
                   std::size_t         payload_bytes) override {
        (void) payload_bytes;
        this->crc_value = crc32_ieee(metadata, metadata_bytes);
        this->last_metadata.assign(metadata, metadata + metadata_bytes);
        this->last_payload_address = reinterpret_cast<std::uintptr_t>(payload);
        ++this->crc_start_count;
        this->crc_pending = true;
    }
    BackendPoll poll_crc(std::uint32_t& value) override {
        if (!this->crc_pending) return BackendPoll::ERROR;
        if (this->fail_crc_poll_enabled) return BackendPoll::ERROR;
        if (this->hold_crc_enabled) return BackendPoll::PENDING;
        this->crc_pending = false;
        value = this->crc_value;
        return BackendPoll::DONE;
    }
    bool cancel_crc() override {
        if (this->refuse_cancel_crc_enabled) return false;
        this->crc_pending = false;
        return true;
    }

    // Backend interface: SPI WRDMA and WRDONE stages. A WRDMA failure is one-shot: it clears
    // itself after reporting ERROR, so the retry path can succeed.
    bool start_wrdma(const std::uint8_t*, std::size_t, const std::uint8_t*, std::size_t) override {
        if (this->fail_start_wrdma_enabled) return false;
        this->wrdma_pending = true;
        return true;
    }
    BackendPoll poll_wrdma() override {
        if (!this->wrdma_pending) return BackendPoll::ERROR;
        if (this->hold_wrdma_enabled) return BackendPoll::PENDING;
        if (this->fail_wrdma_enabled) {
            this->fail_wrdma_enabled = false;
            this->wrdma_pending = false;
            return BackendPoll::ERROR;
        }
        this->wrdma_pending = false;
        return BackendPoll::DONE;
    }
    bool cancel_wrdma() override {
        if (this->refuse_cancel_wrdma_enabled) return false;
        this->wrdma_pending = false;
        return true;
    }
    bool start_wrdone() override {
        if (this->fail_start_wrdone_enabled) return false;
        this->wrdone_pending = true;
        return true;
    }
    BackendPoll poll_wrdone() override {
        if (!this->wrdone_pending) return BackendPoll::ERROR;
        if (this->fail_poll_wrdone_enabled) return BackendPoll::ERROR;
        if (this->hold_wrdone_enabled) return BackendPoll::PENDING;
        this->wrdone_pending = false;
        return BackendPoll::DONE;
    }
    bool cancel_wrdone() override {
        if (this->refuse_cancel_wrdone_enabled) return false;
        this->wrdone_pending = false;
        return true;
    }

    // Backend interface: critical sections. No-ops on the host (see the class comment).
    void enter_critical() override {}
    void leave_critical() override {}

    // Recorded observations of what the service sent to the backend.
    std::uint32_t crc_starts() const {
        return this->crc_start_count;
    }
    std::uint32_t last_epoch() const {
        return ft::transport::protocol::ProtocolCodec::read_le16(this->last_metadata.data() + 4U);
    }
    std::uint32_t last_sequence() const {
        return ft::transport::protocol::ProtocolCodec::read_le32(this->last_metadata.data() + 8U);
    }
    std::uintptr_t last_payload() const {
        return this->last_payload_address;
    }

    // Test stimulus: GPIO levels, acknowledgments and the clock.
    // chunk_event() toggles the GPIO4 chunk bit for one stream. The test then calls
    // on_chunk_interrupt() to deliver the interrupt.
    void chunk_event(std::uint8_t stream) {
        this->gpio4 ^= (std::uint8_t) (1U << (stream + 1U));
    }
    void set_auto_acknowledge(bool enabled) {
        this->auto_acknowledge = enabled;
    }
    void set_capture_status(bool enabled) {
        this->capture_status_level = enabled;
    }
    bool capture_ctrl() const {
        return this->capture_ctrl_level;
    }
    void set_camera_mask(std::uint8_t mask) override {
        this->camera_mask_level = mask;
    }
    std::uint8_t camera_mask() const {
        return this->camera_mask_level;
    }
    void set_overflow(bool enabled) {
        this->overflow = enabled;
    }
    void advance(std::uint32_t us) {
        this->now += us;
    }
    void set_ready(bool ready) {
        this->ready = ready;
    }

    // Failure-injection knobs. hold_* keeps a stage pending, fail_* makes it report ERROR,
    // and refuse_cancel_* makes the matching cancel return false.
    void hold_crc(bool hold) {
        this->hold_crc_enabled = hold;
    }
    void hold_wrdma(bool hold) {
        this->hold_wrdma_enabled = hold;
    }
    void fail_wrdma(bool fail) {
        this->fail_wrdma_enabled = fail;
    }
    void fail_crc_poll(bool fail) {
        this->fail_crc_poll_enabled = fail;
    }
    void fail_start_wrdma(bool fail) {
        this->fail_start_wrdma_enabled = fail;
    }
    void fail_start_wrdone(bool fail) {
        this->fail_start_wrdone_enabled = fail;
    }
    void fail_poll_wrdone(bool fail) {
        this->fail_poll_wrdone_enabled = fail;
    }
    void hold_wrdone(bool hold) {
        this->hold_wrdone_enabled = hold;
    }
    void refuse_cancel_crc(bool refuse) {
        this->refuse_cancel_crc_enabled = refuse;
    }
    void refuse_cancel_wrdma(bool refuse) {
        this->refuse_cancel_wrdma_enabled = refuse;
    }
    void refuse_cancel_wrdone(bool refuse) {
        this->refuse_cancel_wrdone_enabled = refuse;
    }

    // UART stimulus and observation: queue a request frame, cap the TX FIFO, read the reply.
    void push_uart(const std::vector<std::uint8_t>& frame) {
        for (const std::uint8_t byte : frame) this->rx.push_back(byte);
    }
    void set_uart_tx_limit(std::size_t limit) {
        this->uart_tx_limit = limit;
    }
    std::vector<std::uint8_t> take_uart_tx() {
        std::vector<std::uint8_t> result = this->tx;
        this->tx.clear();
        return result;
    }

private:
    // Signal levels driven by the test, and the clock.
    std::uint8_t  gpio4 = 0U;
    bool          capture_status_level = false;
    bool          capture_ctrl_level = false;
    bool          auto_acknowledge = true;
    std::uint8_t  camera_mask_level = 0U;
    bool          overflow = false;
    bool          ready = true;
    std::uint32_t now = 0U;

    // CRC state and the metadata of the most recent record.
    std::uint32_t             crc_value = 0U;
    std::uint32_t             crc_start_count = 0U;
    std::vector<std::uint8_t> last_metadata {};
    std::uintptr_t            last_payload_address = 0U;
    bool                      crc_pending = false;
    bool                      hold_crc_enabled = false;

    // WRDMA and WRDONE pending flags and their failure-injection flags.
    bool wrdma_pending = false;
    bool hold_wrdma_enabled = false;
    bool fail_wrdma_enabled = false;
    bool wrdone_pending = false;
    bool fail_crc_poll_enabled = false;
    bool fail_start_wrdma_enabled = false;
    bool fail_start_wrdone_enabled = false;
    bool fail_poll_wrdone_enabled = false;
    bool hold_wrdone_enabled = false;
    bool refuse_cancel_crc_enabled = false;
    bool refuse_cancel_wrdma_enabled = false;
    bool refuse_cancel_wrdone_enabled = false;

    // UART queues.
    std::deque<std::uint8_t>  rx {};
    std::vector<std::uint8_t> tx {};
    std::size_t               uart_tx_limit = 1024U;
};

// Builds one complete control request frame. Decoded layout: version (byte 0), command
// type (byte 1), transaction ID (bytes 2-3), reserved zero (bytes 4-5), and a CRC-16
// over bytes 0-5 (bytes 6-7). The result is COBS-encoded and ends with a zero delimiter.
std::vector<std::uint8_t> make_control_frame(ft::transport::ControlType type, std::uint16_t transaction) {
    std::array<std::uint8_t, ft::transport::CONTROL_DECODED_MAX> decoded {};
    ft::transport::protocol::ProtocolCodec::write_le16(decoded.data() + 2U, transaction);
    decoded[0] = ft::transport::CONTROL_VERSION;
    decoded[1] = static_cast<std::uint8_t>(type);
    ft::transport::protocol::ProtocolCodec::write_le16(decoded.data() + 4U, 0U);
    const std::uint16_t crc = ft::transport::protocol::ProtocolCodec::crc16_ccitt(decoded.data(), 6U);
    ft::transport::protocol::ProtocolCodec::write_le16(decoded.data() + 6U, crc);

    std::array<std::uint8_t, ft::transport::CONTROL_ENCODED_MAX> encoded {};
    std::size_t                                                  encoded_bytes = 0U;
    const bool                                                   encoded_ok
        = ft::transport::protocol::CobsCodec::encode(decoded.data(), 8U, encoded.data(), encoded.size(), encoded_bytes);
    assert(encoded_ok);
    std::vector<std::uint8_t> result(encoded.begin(), encoded.begin() + encoded_bytes);
    result.push_back(0U);
    return result;
}

// Builds a request frame with a payload (UART control v2 framing).
std::vector<std::uint8_t> make_control_frame(ft::transport::ControlType       type,
                                             std::uint16_t                    transaction,
                                             const std::vector<std::uint8_t>& payload) {
    std::array<std::uint8_t, ft::transport::CONTROL_DECODED_MAX> decoded {};
    decoded[0] = ft::transport::CONTROL_VERSION;
    decoded[1] = static_cast<std::uint8_t>(type);
    ft::transport::protocol::ProtocolCodec::write_le16(decoded.data() + 2U, transaction);
    ft::transport::protocol::ProtocolCodec::write_le16(decoded.data() + 4U, static_cast<std::uint16_t>(payload.size()));
    for (std::size_t index = 0U; index < payload.size(); ++index) decoded[6U + index] = payload[index];
    const std::uint16_t crc = ft::transport::protocol::ProtocolCodec::crc16_ccitt(decoded.data(), 6U + payload.size());
    ft::transport::protocol::ProtocolCodec::write_le16(decoded.data() + 6U + payload.size(), crc);

    std::array<std::uint8_t, ft::transport::CONTROL_ENCODED_MAX> encoded {};
    std::size_t                                                  encoded_bytes = 0U;
    const bool encoded_ok = ft::transport::protocol::CobsCodec::encode(decoded.data(),
                                                                       8U + payload.size(),
                                                                       encoded.data(),
                                                                       encoded.size(),
                                                                       encoded_bytes);
    assert(encoded_ok);
    std::vector<std::uint8_t> result(encoded.begin(), encoded.begin() + encoded_bytes);
    result.push_back(0U);
    return result;
}

// Splits a TX capture into its decoded frames. Empty runs between delimiters,
// such as the one the channel sends when it starts, are not frames.
std::vector<std::vector<std::uint8_t>> decode_frames(const std::vector<std::uint8_t>& tx) {
    std::vector<std::vector<std::uint8_t>> frames;
    std::size_t                            start = 0U;
    for (std::size_t index = 0U; index < tx.size(); ++index) {
        if (tx[index] != 0U) continue;
        if (index == start) {
            start = index + 1U;
            continue;
        }
        std::array<std::uint8_t, ft::transport::CONTROL_DECODED_MAX> decoded {};
        std::size_t                                                  decoded_bytes = 0U;
        const bool ok = ft::transport::protocol::CobsCodec::decode(tx.data() + start,
                                                                   index - start,
                                                                   decoded.data(),
                                                                   decoded.size(),
                                                                   decoded_bytes);
        assert(ok);
        frames.emplace_back(decoded.begin(), decoded.begin() + decoded_bytes);
        start = index + 1U;
    }
    return frames;
}

// Application handler model: a fixed identity, a configure request that stays
// pending for configure_polls calls, and a queue of unsolicited LOG lines.
class FakeHandler final : public ft::transport::ControlHandler {
public:
    void identity(ft::transport::ControlIdentity& identity) override {
        identity.boot_id = 0x1A2B3C4DU;
        identity.reset_cause = 1U;
        identity.xclk_hz = 24615384U;
        identity.camera_status = { 3U, 3U, 3U };
        identity.chip_id = { 0x9BU, 0x9BU, 0x9BU };
        identity.firmware_version = "1.0.0+gtest";
    }
    std::array<std::uint8_t, ft::transport::TRANSPORT_STREAM_COUNT> camera_status() override {
        return { 3U, 3U, 7U };
    }
    std::uint32_t log_lines_dropped() override {
        return 5U;
    }
    ft::transport::ConfigureProgress configure(const std::uint8_t*,
                                               std::size_t payload_bytes,
                                               CaptureState,
                                               ft::transport::ControlReply& reply) override {
        this->configure_calls++;
        this->last_payload_bytes = payload_bytes;
        this->remaining_polls = this->configure_polls;
        if (this->remaining_polls != 0U) return ft::transport::ConfigureProgress::PENDING;
        reply.ack(static_cast<std::uint8_t>(ft::transport::ControlType::CONFIGURE_CAPTURE));
        return ft::transport::ConfigureProgress::DONE;
    }
    ft::transport::ConfigureProgress poll_configure(ft::transport::ControlReply& reply) override {
        if (this->remaining_polls != 0U) --this->remaining_polls;
        if (this->remaining_polls != 0U) return ft::transport::ConfigureProgress::PENDING;
        reply.ack(static_cast<std::uint8_t>(ft::transport::ControlType::CONFIGURE_CAPTURE));
        reply.append_u8(0x55U);
        return ft::transport::ConfigureProgress::DONE;
    }
    bool set_log_level(std::uint8_t level, bool) override {
        return level <= 3U;
    }
    bool next_unsolicited(ft::transport::ControlType& type, std::uint8_t* payload, std::uint16_t& payload_bytes) override {
        if (this->logs == 0U) return false;
        --this->logs;
        type = ft::transport::ControlType::LOG;
        payload[0] = 2U;
        payload_bytes = 1U;
        return true;
    }

    unsigned int configure_polls = 0U;
    unsigned int remaining_polls = 0U;
    unsigned int configure_calls = 0U;
    std::size_t  last_payload_bytes = 0U;
    unsigned int logs = 0U;
};

// UART control v2: HELLO identity, deferred CONFIGURE with BUSY, unsolicited
// frames after replies, fault events and codes, and the reserved transaction id 0.
void test_control_v2() {
    using ft::transport::ControlType;

    FakeBackend      backend;
    FakeHandler      handler;
    TransportService service(backend);
    service.initialize();
    service.set_control_handler(handler);

    // The channel starts with a lone delimiter, which ends any line noise.
    assert(backend.take_uart_tx() == std::vector<std::uint8_t> { 0U });

    // HELLO: version 2, the identity fields and the version string.
    backend.push_uart(make_control_frame(ControlType::HELLO, 1U));
    service.poll();
    std::vector<std::vector<std::uint8_t>> frames = decode_frames(backend.take_uart_tx());
    assert(frames.size() == 1U);
    const std::vector<std::uint8_t>& hello = frames[0];
    assert(hello[1] == static_cast<std::uint8_t>(ControlType::ACK));
    assert(hello[6] == static_cast<std::uint8_t>(ControlType::HELLO));
    assert(hello[7] == 2U);
    assert(ft::transport::protocol::ProtocolCodec::read_le32(hello.data() + 8U) == 0x1A2B3C4DU);
    assert(hello[7 + 27] == 11U); // version string length (result offset 27)
    assert(hello.size() == 8U + 1U + 28U + 11U);

    // CONFIGURE pending for two polls; a START meanwhile is BUSY; then the reply.
    handler.configure_polls = 2U;
    backend.push_uart(make_control_frame(ControlType::CONFIGURE_CAPTURE, 2U, { 1U, 0U }));
    service.poll();
    assert(handler.configure_calls == 1U && handler.last_payload_bytes == 2U);
    backend.push_uart(make_control_frame(ControlType::START_CAPTURE, 3U));
    service.poll();
    frames = decode_frames(backend.take_uart_tx());
    assert(frames.size() == 2U); // BUSY first, then the finished CONFIGURE reply
    assert(frames[0][1] == static_cast<std::uint8_t>(ControlType::NACK));
    assert(frames[0][7] == static_cast<std::uint8_t>(ft::transport::ControlReason::BUSY));
    assert(frames[1][1] == static_cast<std::uint8_t>(ControlType::ACK) && frames[1][7] == 0x55U);
    assert(ft::transport::protocol::ProtocolCodec::read_le16(frames[1].data() + 2U) == 2U);

    // A retransmitted CONFIGURE replays the cached reply without running again.
    backend.push_uart(make_control_frame(ControlType::CONFIGURE_CAPTURE, 2U, { 1U, 0U }));
    service.poll();
    frames = decode_frames(backend.take_uart_tx());
    assert(frames.size() == 1U && frames[0][7] == 0x55U && handler.configure_calls == 1U);

    // Unsolicited LOG frames use transaction id 0 and follow the reply.
    handler.logs = 2U;
    backend.push_uart(make_control_frame(ControlType::STATUS, 4U));
    service.poll();
    service.poll();
    frames = decode_frames(backend.take_uart_tx());
    assert(frames.size() == 3U);
    assert(frames[0][1] == static_cast<std::uint8_t>(ControlType::ACK));
    assert(frames[0][7 + 39] == 3U && frames[0][7 + 41] == 7U); // camera status from the handler
    assert(frames[1][1] == static_cast<std::uint8_t>(ControlType::LOG));
    assert(ft::transport::protocol::ProtocolCodec::read_le16(frames[1].data() + 2U) == 0U);

    // SET_LOG_LEVEL validates the level.
    backend.push_uart(make_control_frame(ControlType::SET_LOG_LEVEL, 5U, { 4U, 0U }));
    service.poll();
    frames = decode_frames(backend.take_uart_tx());
    assert(frames[0][1] == static_cast<std::uint8_t>(ControlType::NACK));
    assert(frames[0][7] == static_cast<std::uint8_t>(ft::transport::ControlReason::INVALID_PARAM));

    // Transaction id 0 is reserved: the request is dropped and counted.
    const std::uint32_t format_errors = service.status().control_format_errors;
    backend.push_uart(make_control_frame(ControlType::STATUS, 0U));
    service.poll();
    assert(backend.take_uart_tx().empty());
    assert(service.status().control_format_errors == format_errors + 1U);

    // A DMA fault: EVENT CAPTURE_FAULT with the cause, then CAPTURE_STATE FAULT; a
    // later START names the latched fault.
    backend.push_uart(make_control_frame(ControlType::START_CAPTURE, 6U));
    service.poll();
    static_cast<void>(backend.take_uart_tx());
    backend.fail_wrdma(true);
    backend.chunk_event(0U);
    service.on_chunk_interrupt();
    for (unsigned int index = 0U; index < 6U; ++index) service.poll();
    assert(service.status().capture_state == CaptureState::FAULT);
    assert(service.status().fault == ft::transport::CaptureFault::DMA_ERROR);
    frames = decode_frames(backend.take_uart_tx());
    assert(frames.size() == 2U);
    assert(frames[0][1] == static_cast<std::uint8_t>(ControlType::EVENT));
    assert(frames[0][6] == static_cast<std::uint8_t>(ft::transport::ControlEvent::CAPTURE_FAULT));
    assert(frames[0][7] == static_cast<std::uint8_t>(ft::transport::CaptureFault::DMA_ERROR));
    assert(frames[1][6] == static_cast<std::uint8_t>(ft::transport::ControlEvent::CAPTURE_STATE));
    assert(frames[1][7] == static_cast<std::uint8_t>(CaptureState::FAULT));
    backend.push_uart(make_control_frame(ControlType::START_CAPTURE, 7U));
    service.poll();
    frames = decode_frames(backend.take_uart_tx());
    assert(frames[0][1] == static_cast<std::uint8_t>(ControlType::NACK));
    assert(frames[0][7] == static_cast<std::uint8_t>(ft::transport::ControlReason::INVALID_STATE));
    assert(frames[0][8] == static_cast<std::uint8_t>(ft::transport::CaptureFault::DMA_ERROR));

    // A RESTART accepted in FAULT waits for the stop instead of answering FAILED:
    // with the FPGA acknowledgment still high, the epoch is not restarted yet.
    backend.set_auto_acknowledge(false);
    backend.set_capture_status(true);
    backend.push_uart(make_control_frame(ControlType::RESTART_CAPTURE, 8U));
    service.poll();
    service.poll();
    assert(service.status().capture_state == CaptureState::FAULT);
    assert(decode_frames(backend.take_uart_tx()).empty());
    backend.set_capture_status(false);
    backend.set_auto_acknowledge(true);
    service.poll();
    backend.set_capture_status(true);

    // RESTART clears the fault cause.
    for (unsigned int index = 0U; index < 4U; ++index) service.poll();
    assert(service.status().capture_state == CaptureState::RUNNING);
    assert(service.status().fault == ft::transport::CaptureFault::NONE);
    frames = decode_frames(backend.take_uart_tx());
    assert(frames.back()[1] == static_cast<std::uint8_t>(ControlType::EPOCH_STARTED));

    // A request that lost its last bytes, the end delimiter included, does not spoil the
    // next one: the delimiter that the C5 sends before each request ends it.
    std::vector<std::uint8_t> damaged = make_control_frame(ControlType::STATUS, 9U);
    damaged.resize(damaged.size() - 3U);
    const std::uint32_t errors_before = service.status().control_format_errors;
    backend.push_uart(damaged);
    service.poll();
    backend.push_uart({ 0U });
    backend.push_uart(make_control_frame(ControlType::STATUS, 10U));
    service.poll();
    frames = decode_frames(backend.take_uart_tx());
    assert(frames.size() == 1U);
    assert(frames[0][1] == static_cast<std::uint8_t>(ControlType::ACK));
    assert(ft::transport::protocol::ProtocolCodec::read_le16(frames[0].data() + 2U) == 10U);
    assert(service.status().control_format_errors == errors_before + 1U);

    // A request that arrives while a LOG frame is still going out is read at once and
    // answered after the frame.
    FakeBackend      slow_backend;
    FakeHandler      slow_handler;
    TransportService slow_service(slow_backend);
    slow_service.initialize();
    static_cast<void>(slow_backend.take_uart_tx()); // the start delimiter
    slow_service.set_control_handler(slow_handler);
    slow_backend.set_uart_tx_limit(1U);
    slow_handler.logs = 1U;
    slow_service.poll(); // the LOG frame starts, one byte per poll
    slow_backend.push_uart(make_control_frame(ControlType::STATUS, 9U));
    slow_service.poll();
    for (unsigned int index = 0U; index < 200U; ++index) slow_service.poll();
    frames = decode_frames(slow_backend.take_uart_tx());
    assert(frames.size() == 2U);
    assert(frames[0][1] == static_cast<std::uint8_t>(ControlType::LOG));
    assert(frames[1][1] == static_cast<std::uint8_t>(ControlType::ACK));
    assert(ft::transport::protocol::ProtocolCodec::read_le16(frames[1].data() + 2U) == 9U);
}

// Test rig: a service that is started and RUNNING with no chunks queued. Each test
// queues chunks with queue_chunk(), runs the worker with poll(), and checks the
// counters and lifecycle state with expect().
struct WorkerRig {
    FakeBackend      backend;
    TransportService service { backend };

    WorkerRig() {
        this->service.initialize();
        assert(this->service.request_start());
        this->service.poll();
    }

    // Raises one chunk interrupt on stream 0, the way the GPIO4 ISR would.
    void queue_chunk() {
        this->backend.chunk_event(0U);
        this->service.on_chunk_interrupt();
    }
    void poll(unsigned int count) {
        for (unsigned int index = 0U; index < count; ++index) this->service.poll();
    }

    // Checks the error counters, sent records, stream-0 pending chunks and lifecycle state.
    // The arguments follow the order of the TransportStatus fields they check.
    // NOLINTNEXTLINE(bugprone-easily-swappable-parameters)
    void expect(std::uint32_t crc,
                std::uint32_t dma,
                std::uint32_t spi,
                std::uint32_t sent,
                std::uint32_t pending,
                CaptureState  state) const {
        const ft::transport::TransportStatus& status = this->service.status();
        assert(status.crc_errors == crc);
        assert(status.dma_errors == dma);
        assert(status.spi_errors == spi);
        assert(status.records_sent == sent);
        assert(status.pending_chunks[0] == pending);
        assert(status.capture_state == state);
    }
};

// Each block is one worker transition. It fails or holds one hardware stage, then
// checks the error counter, pending chunks, and lifecycle state that follow.
void test_worker_transitions() {
    // A CRC poll error faults the epoch and counts one CRC error. With the cancel refused,
    // the chunk stays owned by the service.
    {
        WorkerRig rig;
        rig.backend.fail_crc_poll(true);
        rig.queue_chunk();
        rig.poll(2U);
        rig.expect(1U, 0U, 0U, 0U, 0U, CaptureState::FAULT);
    }
    {
        WorkerRig rig;
        rig.backend.fail_crc_poll(true);
        rig.backend.refuse_cancel_crc(true);
        rig.queue_chunk();
        rig.poll(2U);
        rig.expect(1U, 0U, 0U, 0U, 1U, CaptureState::FAULT);
    }

    // READY low after CRC: the service waits without a timeout, then completes the record
    // once READY returns. The ready_low_polls counter tracks the wait.
    {
        WorkerRig rig;
        rig.backend.set_ready(false);
        rig.queue_chunk();
        rig.poll(2U);
        assert(rig.service.status().ready_low_polls == 0U);
        rig.poll(1U);
        assert(rig.service.status().ready_low_polls == 1U);
        rig.backend.advance(5000U);
        rig.poll(1U);
        assert(rig.service.status().ready_low_polls == 2U);
        rig.expect(0U, 0U, 0U, 0U, 1U, CaptureState::RUNNING);
        rig.backend.set_ready(true);
        rig.poll(3U);
        assert(rig.service.status().ready_low_polls == 2U);
        rig.expect(0U, 0U, 0U, 1U, 0U, CaptureState::RUNNING);
    }

    // start_wrdma failure from the CRC-done path and from the READY wait.
    {
        WorkerRig rig;
        rig.backend.fail_start_wrdma(true);
        rig.queue_chunk();
        rig.poll(2U);
        rig.expect(0U, 1U, 0U, 0U, 0U, CaptureState::FAULT);
    }
    {
        WorkerRig rig;
        rig.backend.set_ready(false);
        rig.backend.fail_start_wrdma(true);
        rig.queue_chunk();
        rig.poll(3U);
        rig.expect(0U, 0U, 0U, 0U, 1U, CaptureState::RUNNING);
        rig.backend.set_ready(true);
        rig.poll(1U);
        rig.expect(0U, 1U, 0U, 0U, 0U, CaptureState::FAULT);
    }

    // WRDMA poll error, with and without a refused cancel.
    {
        WorkerRig rig;
        rig.backend.fail_wrdma(true);
        rig.queue_chunk();
        rig.poll(3U);
        rig.expect(0U, 1U, 0U, 0U, 0U, CaptureState::FAULT);
    }
    {
        WorkerRig rig;
        rig.backend.fail_wrdma(true);
        rig.backend.refuse_cancel_wrdma(true);
        rig.queue_chunk();
        rig.poll(3U);
        rig.expect(0U, 1U, 0U, 0U, 1U, CaptureState::FAULT);
    }

    // start_wrdone failure is counted as an SPI error.
    {
        WorkerRig rig;
        rig.backend.fail_start_wrdone(true);
        rig.queue_chunk();
        rig.poll(3U);
        rig.expect(0U, 0U, 1U, 0U, 0U, CaptureState::FAULT);
    }

    // WRDONE poll error is counted as an SPI error, with and without a refused cancel.
    {
        WorkerRig rig;
        rig.backend.fail_poll_wrdone(true);
        rig.queue_chunk();
        rig.poll(4U);
        rig.expect(0U, 0U, 1U, 0U, 0U, CaptureState::FAULT);
    }
    {
        WorkerRig rig;
        rig.backend.fail_poll_wrdone(true);
        rig.backend.refuse_cancel_wrdone(true);
        rig.queue_chunk();
        rig.poll(4U);
        rig.expect(0U, 0U, 1U, 0U, 1U, CaptureState::FAULT);
    }

    // Main-loop stall: a stage whose hardware finished while the loop was away for
    // longer than the deadline completes the record instead of timing out.
    {
        WorkerRig rig;
        rig.backend.hold_crc(true);
        rig.queue_chunk();
        rig.poll(2U);
        rig.backend.advance(5000U);
        rig.backend.hold_crc(false);
        rig.poll(1U);
        rig.expect(0U, 0U, 0U, 0U, 1U, CaptureState::RUNNING);
        rig.poll(3U);
        rig.expect(0U, 0U, 0U, 1U, 0U, CaptureState::RUNNING);
    }
    {
        WorkerRig rig;
        rig.backend.hold_wrdma(true);
        rig.queue_chunk();
        rig.poll(3U);
        rig.backend.advance(5000U);
        rig.backend.hold_wrdma(false);
        rig.poll(3U);
        rig.expect(0U, 0U, 0U, 1U, 0U, CaptureState::RUNNING);
    }
    {
        WorkerRig rig;
        rig.backend.hold_wrdone(true);
        rig.queue_chunk();
        rig.poll(4U);
        rig.backend.advance(5000U);
        rig.backend.hold_wrdone(false);
        rig.poll(1U);
        rig.expect(0U, 0U, 0U, 1U, 0U, CaptureState::RUNNING);
    }

    // Main-loop stall while a stage stays busy (the CRC chaining its payload DMA in
    // the first poll after the stall): the deadline restarts, and only regular
    // polling past the new deadline counts as a hang.
    {
        WorkerRig rig;
        rig.backend.hold_crc(true);
        rig.queue_chunk();
        rig.poll(2U);
        rig.backend.advance(5000U);
        rig.poll(1U);
        rig.expect(0U, 0U, 0U, 0U, 1U, CaptureState::RUNNING);
        rig.backend.advance(600U);
        rig.poll(1U);
        rig.expect(0U, 0U, 0U, 0U, 1U, CaptureState::RUNNING);
        rig.backend.advance(401U);
        rig.poll(1U);
        rig.expect(1U, 0U, 0U, 0U, 0U, CaptureState::FAULT);
    }

    // Stage timeouts: a stage held past the 1001 us deadline, with the loop polling
    // regularly, faults the epoch. The pending
    // chunk is released only when the cancel is accepted (refuse == 0).
    for (unsigned int refuse = 0U; refuse < 2U; ++refuse) {
        const std::uint32_t pending = refuse != 0U ? 1U : 0U;
        {
            WorkerRig rig;
            rig.backend.hold_crc(true);
            rig.backend.refuse_cancel_crc(refuse != 0U);
            rig.queue_chunk();
            rig.poll(2U);
            rig.expect(0U, 0U, 0U, 0U, 1U, CaptureState::RUNNING);
            rig.backend.advance(600U);
            rig.poll(1U);
            rig.backend.advance(401U);
            rig.poll(1U);
            rig.expect(1U, 0U, 0U, 0U, pending, CaptureState::FAULT);
        }
        {
            WorkerRig rig;
            rig.backend.hold_wrdma(true);
            rig.backend.refuse_cancel_wrdma(refuse != 0U);
            rig.queue_chunk();
            rig.poll(3U);
            rig.expect(0U, 0U, 0U, 0U, 1U, CaptureState::RUNNING);
            rig.backend.advance(600U);
            rig.poll(1U);
            rig.backend.advance(401U);
            rig.poll(1U);
            rig.expect(0U, 1U, 0U, 0U, pending, CaptureState::FAULT);
        }
        {
            WorkerRig rig;
            rig.backend.hold_wrdone(true);
            rig.backend.refuse_cancel_wrdone(refuse != 0U);
            rig.queue_chunk();
            rig.poll(4U);
            rig.expect(0U, 0U, 0U, 0U, 1U, CaptureState::RUNNING);
            rig.backend.advance(600U);
            rig.poll(1U);
            rig.backend.advance(401U);
            rig.poll(1U);
            rig.expect(0U, 0U, 1U, 0U, pending, CaptureState::FAULT);
        }
    }

    // Stop while waiting for READY discards the record without an error.
    {
        WorkerRig rig;
        rig.backend.set_ready(false);
        rig.queue_chunk();
        rig.poll(3U);
        assert(rig.service.request_stop());
        rig.poll(3U);
        rig.expect(0U, 0U, 0U, 0U, 0U, CaptureState::STOPPED);
    }

    // Stop during CRC or the READY wait with a refused cancel faults the epoch.
    {
        WorkerRig rig;
        rig.backend.hold_crc(true);
        rig.backend.refuse_cancel_crc(true);
        rig.queue_chunk();
        rig.poll(2U);
        assert(rig.service.request_stop());
        rig.poll(1U);
        rig.expect(0U, 0U, 0U, 0U, 1U, CaptureState::FAULT);
    }
    {
        WorkerRig rig;
        rig.backend.set_ready(false);
        rig.backend.refuse_cancel_wrdma(true);
        rig.queue_chunk();
        rig.poll(3U);
        assert(rig.service.request_stop());
        rig.poll(1U);
        rig.expect(0U, 0U, 0U, 0U, 1U, CaptureState::FAULT);
    }
}

} // namespace

namespace ft::transport {

// Test-only access to TransportService internals. It exists only in this host
// regression translation unit and seeds wrap-boundary state without adding a
// production register or method.
class TransportServiceTestAccess {
public:
    // Sets the next sequence a stream will complete, so a test can start near the 32-bit wrap.
    static void seed_sequence(TransportService& service, std::uint8_t stream, std::uint32_t sequence) {
        service.stream_cursors[stream].next_sequence = sequence;
    }

    // Sets the current capture epoch, so a test can start near the 16-bit wrap.
    static void seed_epoch(TransportService& service, std::uint16_t epoch) {
        service.status_report.capture_epoch = epoch;
    }
};

} // namespace ft::transport

namespace ft::assertions {

// Host tests have no panic handler.  A PANIC reached here is a test failure:
// the abort is the only way the host run can stop on an acknowledgment timeout.
void AssertionHandler::fail(const AssertionInfo& info) {
    std::fprintf(stderr, "PANIC: %s (%s:%u)\n", info.msg, info.file, info.line);
    std::abort();
}

} // namespace ft::assertions

namespace ft::transport::internal {

// Supplies the production link symbol. The default TransportService constructor reaches
// this instance; every test in this file passes its own FakeBackend instead.
TransportBackend& sdk_transport_backend() {
    static FakeBackend backend;
    return backend;
}

} // namespace ft::transport::internal

int main() {
    // Worker transitions: each failure and timeout path, one per block above.
    test_worker_transitions();
    test_control_v2();

    // Happy path: START, then one chunk on stream 0 is sent.
    FakeBackend      backend;
    TransportService service(backend);
    service.initialize();
    static_cast<void>(backend.take_uart_tx()); // the start delimiter
    assert(service.status().capture_state == ft::transport::CaptureState::STOPPED);
    assert(service.request_start());
    service.poll();
    assert(service.status().capture_state == ft::transport::CaptureState::RUNNING);

    backend.chunk_event(0U);
    service.on_chunk_interrupt();
    for (unsigned int index = 0U; index < 4U; ++index) service.poll();
    assert(service.status().records_sent == 1U);

    // Two more chunks, one on stream 1 and one on stream 0, are both sent.
    backend.chunk_event(1U);
    service.on_chunk_interrupt();
    backend.chunk_event(0U);
    service.on_chunk_interrupt();
    for (unsigned int index = 0U; index < 8U; ++index) service.poll();
    assert(service.status().records_sent == 3U);

    // A chunk that arrives while READY is low waits, then is sent once READY returns.
    backend.set_ready(false);
    backend.chunk_event(2U);
    service.on_chunk_interrupt();
    service.poll();
    service.poll();
    service.poll();
    assert(service.status().ready_low_polls != 0U);
    backend.set_ready(true);
    service.poll();
    service.poll();
    service.poll();
    assert(service.status().records_sent == 4U);

    // RESTART starts a new capture epoch (epoch 2) and resumes running.
    assert(service.request_restart());
    for (unsigned int index = 0U; index < 4U; ++index) service.poll();
    assert(service.status().capture_state == ft::transport::CaptureState::RUNNING);
    assert(service.status().capture_epoch == 2U);

    // STOP leaves no stream-1 chunk pending, even though one was queued before the stop.
    backend.chunk_event(1U);
    service.on_chunk_interrupt();
    assert(service.request_stop());
    service.poll();
    assert(service.status().capture_state == ft::transport::CaptureState::STOPPED);
    assert(service.status().pending_chunks[1] == 0U);

    // A stop during CRC discards the owned descriptor.  It is not a failed
    // record: the worker never started SPI and normal STOP must remain
    // successful.
    FakeBackend      crc_stop_backend;
    TransportService crc_stop_service(crc_stop_backend);
    crc_stop_service.initialize();
    static_cast<void>(crc_stop_backend.take_uart_tx()); // the start delimiter
    assert(crc_stop_service.request_start());
    crc_stop_service.poll();
    crc_stop_backend.chunk_event(0U);
    crc_stop_service.on_chunk_interrupt();
    crc_stop_backend.hold_crc(true);
    crc_stop_service.poll();
    assert(crc_stop_service.request_stop());
    crc_stop_service.poll();
    assert(crc_stop_service.status().capture_state == CaptureState::STOPPING);
    crc_stop_service.poll();
    assert(crc_stop_service.status().capture_state == CaptureState::STOPPED);
    assert(crc_stop_service.status().records_sent == 0U);
    assert(crc_stop_service.status().pending_chunks[0] == 0U);

    // Control commands are serialized. A duplicate STOP received while STOPPING is held
    // until the one transition completes. After that, a replay of the completed STOP with
    // the same transaction ID returns the same reply bytes.
    FakeBackend      control_backend;
    TransportService control_service(control_backend);
    control_service.initialize();
    static_cast<void>(control_backend.take_uart_tx()); // the start delimiter
    control_backend.push_uart(make_control_frame(ft::transport::ControlType::START_CAPTURE, 10U));
    control_service.poll();
    const std::vector<std::uint8_t> start_reply = control_backend.take_uart_tx();
    assert(!start_reply.empty());
    control_backend.hold_crc(true);
    control_backend.chunk_event(0U);
    control_service.on_chunk_interrupt();
    control_service.poll();
    control_backend.push_uart(make_control_frame(ft::transport::ControlType::STOP_CAPTURE, 11U));
    control_service.poll();
    control_backend.push_uart(make_control_frame(ft::transport::ControlType::STOP_CAPTURE, 11U));
    control_service.poll();
    const std::vector<std::uint8_t> stop_reply = control_backend.take_uart_tx();
    assert(!stop_reply.empty());
    assert(control_service.status().capture_state == CaptureState::STOPPED);
    control_backend.push_uart(make_control_frame(ft::transport::ControlType::STOP_CAPTURE, 11U));
    control_service.poll();
    assert(control_backend.take_uart_tx() == stop_reply);

    // While a START acknowledgment is pending, HELLO and STATUS are still
    // answered, and a different capture-control command is NACKed.
    FakeBackend pending_backend;
    pending_backend.set_auto_acknowledge(false);
    TransportService pending_service(pending_backend);
    pending_service.initialize();
    static_cast<void>(pending_backend.take_uart_tx()); // the start delimiter
    pending_backend.push_uart(make_control_frame(ft::transport::ControlType::START_CAPTURE, 30U));
    pending_service.poll();
    assert(pending_backend.take_uart_tx().empty());
    assert(pending_service.status().capture_state == CaptureState::STARTING);
    pending_backend.push_uart(make_control_frame(ft::transport::ControlType::STATUS, 31U));
    pending_service.poll();
    const std::vector<std::uint8_t> status_reply = decode_reply(pending_backend.take_uart_tx());
    assert(status_reply[1] == static_cast<std::uint8_t>(ft::transport::ControlType::ACK));
    assert(status_reply[6] == static_cast<std::uint8_t>(ft::transport::ControlType::STATUS));
    assert(status_reply[7] == static_cast<std::uint8_t>(CaptureState::STARTING));
    assert(status_reply.size() == 8U + 1U + 46U); // request type and the UART v2 STATUS result
    pending_backend.push_uart(make_control_frame(ft::transport::ControlType::HELLO, 32U));
    pending_service.poll();
    const std::vector<std::uint8_t> hello_reply = decode_reply(pending_backend.take_uart_tx());
    assert(hello_reply[1] == static_cast<std::uint8_t>(ft::transport::ControlType::ACK));
    pending_backend.push_uart(make_control_frame(ft::transport::ControlType::STOP_CAPTURE, 33U));
    pending_service.poll();
    const std::vector<std::uint8_t> nack_reply = decode_reply(pending_backend.take_uart_tx());
    assert(nack_reply[1] == static_cast<std::uint8_t>(ft::transport::ControlType::NACK));
    assert(nack_reply[6] == static_cast<std::uint8_t>(ft::transport::ControlType::STOP_CAPTURE));
    assert(nack_reply[7] == static_cast<std::uint8_t>(ft::transport::ControlReason::BUSY));
    // Once the capture-status acknowledgment is HIGH, the START reply is sent and the
    // service reaches RUNNING.
    pending_backend.set_capture_status(true);
    pending_service.poll();
    assert(pending_service.status().capture_state == CaptureState::RUNNING);

    // A one-byte TX FIFO never blocks the main loop. Repeated polls drain a complete
    // bounded response without losing the command protocol state.
    control_backend.set_uart_tx_limit(1U);
    control_backend.push_uart(make_control_frame(ft::transport::ControlType::STATUS, 12U));
    for (unsigned int poll = 0U; poll < 128U; ++poll) {
        control_service.poll();
        static_cast<void>(control_backend.take_uart_tx());
    }
    control_backend.push_uart(make_control_frame(ft::transport::ControlType::STATUS, 13U));
    for (unsigned int poll = 0U; poll < 128U; ++poll) {
        control_service.poll();
    }
    assert(!control_backend.take_uart_tx().empty());

    // STOP preserves a descriptor after SPI DMA has started: WRDMA and
    // WR_DONE finish, then the lifecycle acknowledges STOP without a discard.
    FakeBackend      inflight_backend;
    TransportService inflight_service(inflight_backend);
    inflight_service.initialize();
    static_cast<void>(inflight_backend.take_uart_tx()); // the start delimiter
    assert(inflight_service.request_start());
    inflight_service.poll();
    inflight_backend.hold_wrdma(true);
    inflight_backend.chunk_event(0U);
    inflight_service.on_chunk_interrupt();
    inflight_service.poll();
    inflight_service.poll();
    assert(inflight_service.request_stop());
    inflight_service.poll();
    assert(inflight_service.status().records_sent == 0U);
    inflight_backend.hold_wrdma(false);
    inflight_service.poll();
    inflight_service.poll();
    inflight_service.poll();
    assert(inflight_service.status().capture_state == CaptureState::STOPPED);
    assert(inflight_service.status().records_sent == 1U);

    // A real SPI error faults the epoch.  An explicit RESTART is then the
    // only path that creates a new running epoch.
    FakeBackend      error_backend;
    TransportService error_service(error_backend);
    error_service.initialize();
    static_cast<void>(error_backend.take_uart_tx()); // the start delimiter
    assert(error_service.request_start());
    error_service.poll();
    error_backend.fail_wrdma(true);
    error_backend.chunk_event(0U);
    error_service.on_chunk_interrupt();
    error_service.poll();
    error_service.poll();
    error_service.poll();
    assert(error_service.status().capture_state == CaptureState::FAULT);
    assert(error_service.status().dma_errors != 0U);
    assert(error_service.request_restart());
    error_service.poll();
    error_service.poll();
    assert(error_service.status().capture_state == CaptureState::RUNNING);

    // A hung DMA is cancelled by the worker deadline: the error counter is
    // incremented once and the epoch faults.
    FakeBackend      timeout_backend;
    TransportService timeout_service(timeout_backend);
    timeout_service.initialize();
    static_cast<void>(timeout_backend.take_uart_tx()); // the start delimiter
    assert(timeout_service.request_start());
    timeout_service.poll();
    timeout_backend.hold_wrdma(true);
    timeout_backend.chunk_event(0U);
    timeout_service.on_chunk_interrupt();
    timeout_service.poll();
    timeout_service.poll();
    timeout_backend.advance(600U);
    timeout_service.poll();
    timeout_backend.advance(401U);
    timeout_service.poll();
    assert(timeout_service.status().capture_state == CaptureState::FAULT);
    assert(timeout_service.status().dma_errors == 1U);

    // Sequence wrap stays in the same epoch. Epoch wrap skips zero, which
    // remains reserved as the uninitialized value.
    FakeBackend      wrap_backend;
    TransportService wrap_service(wrap_backend);
    wrap_service.initialize();
    static_cast<void>(wrap_backend.take_uart_tx()); // the start delimiter
    assert(wrap_service.request_start());
    wrap_service.poll();
    ft::transport::TransportServiceTestAccess::seed_sequence(wrap_service, 0U, 0xFFFFFFFFU);
    ft::transport::TransportServiceTestAccess::seed_epoch(wrap_service, 0xFFFFU);
    // The first record carries sequence 0xFFFFFFFF and the top epoch. The next one wraps to 0.
    wrap_backend.chunk_event(0U);
    wrap_service.on_chunk_interrupt();
    for (unsigned int index = 0U; index < 4U; ++index) wrap_service.poll();
    assert(wrap_backend.crc_starts() == 1U);
    assert(wrap_backend.last_sequence() == 0xFFFFFFFFU);
    assert(wrap_backend.last_epoch() == 0xFFFFU);
    wrap_backend.chunk_event(0U);
    wrap_service.on_chunk_interrupt();
    for (unsigned int index = 0U; index < 4U; ++index) wrap_service.poll();
    assert(wrap_backend.last_sequence() == 0U);
    // After a stop and a new start, the epoch wraps from 0xFFFF to 1 and skips zero.
    assert(wrap_service.request_stop());
    wrap_service.poll();
    wrap_service.poll();
    assert(wrap_service.request_start());
    wrap_service.poll();
    assert(wrap_service.status().capture_epoch == 1U);

    // Fifteen chunk interrupts before the worker runs overrun the backlog. The epoch
    // faults, and a RESTART recovers it.
    FakeBackend      overflow_backend;
    TransportService overflow_service(overflow_backend);
    overflow_service.initialize();
    static_cast<void>(overflow_backend.take_uart_tx()); // the start delimiter
    assert(overflow_service.request_start());
    overflow_service.poll();
    for (unsigned int index = 0U; index < 15U; ++index) {
        overflow_backend.chunk_event(0U);
        overflow_service.on_chunk_interrupt();
    }
    overflow_service.poll();
    assert(overflow_service.status().capture_state == ft::transport::CaptureState::FAULT);
    overflow_service.poll();
    assert(overflow_service.status().capture_state == ft::transport::CaptureState::FAULT);
    assert(overflow_service.request_restart());
    overflow_service.poll();
    overflow_service.poll();
    assert(overflow_service.status().capture_state == ft::transport::CaptureState::RUNNING);

    // Fourteen outstanding chunks are accepted; the fifteenth is a queue
    // overrun that counts once as a source overrun and faults the epoch.
    FakeBackend      limit_backend;
    TransportService limit_service(limit_backend);
    limit_service.initialize();
    static_cast<void>(limit_backend.take_uart_tx()); // the start delimiter
    assert(limit_service.request_start());
    limit_service.poll();
    limit_backend.hold_crc(true);
    for (unsigned int index = 0U; index < 14U; ++index) {
        limit_backend.chunk_event(0U);
        limit_service.on_chunk_interrupt();
    }
    limit_service.poll();
    assert(limit_service.status().pending_chunks[0] == 14U);
    assert(limit_service.status().capture_state == CaptureState::RUNNING);
    assert(limit_service.status().queue_overruns == 0U);
    limit_backend.chunk_event(0U);
    limit_service.on_chunk_interrupt();
    limit_service.poll();
    assert(limit_service.status().queue_overruns == 1U);
    assert(limit_service.status().source_overruns == 1U);
    assert(limit_service.status().capture_state == CaptureState::FAULT);

    // Slots wrap modulo the 15 SRAM chunks while a backlog is pending; the
    // sequence advances by one for every record.
    FakeBackend      slot_backend;
    TransportService slot_service(slot_backend);
    slot_service.initialize();
    static_cast<void>(slot_backend.take_uart_tx()); // the start delimiter
    assert(slot_service.request_start());
    slot_service.poll();
    std::uint32_t slot_seen = 0U;
    std::uint32_t slot_sent = 0U;
    for (unsigned int round = 0U; round < 8U; ++round) {
        // Hold the CRC stage so three chunks queue up, then release it and drain them.
        slot_backend.hold_crc(true);
        for (unsigned int index = 0U; index < 3U; ++index) {
            slot_backend.chunk_event(2U);
            slot_service.on_chunk_interrupt();
        }
        slot_service.poll();
        slot_backend.hold_crc(false);
        slot_sent += 3U;
        for (unsigned int guard = 0U; guard < 100U && slot_service.status().records_sent < slot_sent; ++guard) {
            // Each new CRC start must carry the next sequence, and its payload must sit in
            // the stream-2 region at slot (sequence modulo CAMERA_CHUNK_COUNT).
            while (slot_seen < slot_backend.crc_starts()) {
                assert(slot_backend.crc_starts() == slot_seen + 1U);
                assert(slot_backend.last_sequence() == slot_seen);
                assert(slot_backend.last_payload()
                       == ft::transport::CAMERA_SRAM_BASE + 2U * ft::transport::CAMERA_REGION_BYTES
                              + (slot_seen % ft::transport::CAMERA_CHUNK_COUNT) * ft::transport::TRANSPORT_CHUNK_BYTES);
                ++slot_seen;
            }
            slot_service.poll();
        }
        assert(slot_service.status().records_sent == slot_sent);
    }
    assert(slot_service.status().records_sent >= 20U);
    assert(slot_service.status().capture_state == CaptureState::RUNNING);

    // Sequence wrap with several chunks pending on the same stream.
    FakeBackend      wrap3_backend;
    TransportService wrap3_service(wrap3_backend);
    wrap3_service.initialize();
    static_cast<void>(wrap3_backend.take_uart_tx()); // the start delimiter
    assert(wrap3_service.request_start());
    wrap3_service.poll();
    ft::transport::TransportServiceTestAccess::seed_sequence(wrap3_service, 0U, 0xFFFFFFFFU);
    wrap3_backend.hold_crc(true);
    for (unsigned int index = 0U; index < 3U; ++index) {
        wrap3_backend.chunk_event(0U);
        wrap3_service.on_chunk_interrupt();
    }
    wrap3_service.poll();
    assert(wrap3_service.status().pending_chunks[0] == 3U);
    assert(wrap3_backend.last_sequence() == 0xFFFFFFFFU);
    wrap3_backend.hold_crc(false);
    for (unsigned int index = 0U; index < 4U; ++index) wrap3_service.poll();
    assert(wrap3_service.status().records_sent == 1U);
    assert(wrap3_backend.last_sequence() == 0U);
    for (unsigned int index = 0U; index < 4U; ++index) wrap3_service.poll();
    assert(wrap3_service.status().records_sent == 2U);
    assert(wrap3_backend.last_sequence() == 1U);

    // An early camera can complete chunks while the all-camera ACK is LOW.
    // A STOP during arming waits for the HIGH ACK before sending LOW.
    FakeBackend delayed_backend;
    delayed_backend.set_auto_acknowledge(false);
    TransportService delayed_service(delayed_backend);
    delayed_service.initialize();
    static_cast<void>(delayed_backend.take_uart_tx()); // the start delimiter
    assert(delayed_service.request_start());
    delayed_service.poll();
    assert(delayed_service.status().capture_state == CaptureState::STARTING);
    assert(delayed_backend.capture_ctrl());
    delayed_backend.chunk_event(0U);
    delayed_service.on_chunk_interrupt();
    assert(delayed_service.request_stop());
    delayed_service.poll();
    assert(delayed_backend.capture_ctrl());
    assert(delayed_service.status().capture_state == CaptureState::STOPPING);
    assert(!delayed_service.request_start());
    delayed_backend.set_capture_status(true);
    delayed_service.poll();
    assert(!delayed_backend.capture_ctrl());
    // Reset edges while the stop acknowledgment propagates are ignored.
    delayed_service.on_chunk_interrupt();
    delayed_service.poll();
    assert(delayed_service.status().capture_state == CaptureState::STOPPING);
    delayed_backend.set_capture_status(false);
    delayed_service.poll();
    assert(delayed_service.status().capture_state == CaptureState::STOPPED);
    assert(delayed_service.status().records_sent == 0U);
    // A new START after the stop begins epoch 2 and sends the first record there.
    assert(delayed_service.request_start());
    delayed_backend.chunk_event(0U);
    delayed_service.on_chunk_interrupt();
    for (unsigned int index = 0U; index < 8U; ++index) delayed_service.poll();
    assert(delayed_backend.last_sequence() == 0U);
    assert(delayed_backend.last_epoch() == 2U);
    assert(delayed_backend.last_payload() == ft::transport::CAMERA_SRAM_BASE);
    assert(delayed_service.status().records_sent == 1U);
    delayed_backend.set_capture_status(true);
    delayed_service.poll();
    assert(delayed_service.status().capture_state == CaptureState::RUNNING);

    // The START reply is withheld until the capture-status acknowledgment arrives.
    FakeBackend uart_ack_backend;
    uart_ack_backend.set_auto_acknowledge(false);
    TransportService uart_ack_service(uart_ack_backend);
    uart_ack_service.initialize();
    static_cast<void>(uart_ack_backend.take_uart_tx()); // the start delimiter
    uart_ack_backend.push_uart(make_control_frame(ft::transport::ControlType::START_CAPTURE, 20U));
    uart_ack_service.poll();
    assert(uart_ack_backend.take_uart_tx().empty());
    uart_ack_service.poll();
    assert(uart_ack_backend.take_uart_tx().empty());
    uart_ack_backend.set_capture_status(true);
    uart_ack_service.poll();
    assert(!uart_ack_backend.take_uart_tx().empty());

    // An FPGA that never acknowledges: the silent cameras are left out after 500 ms,
    // which does not help either, so another 500 ms later the START is NACKed with
    // START_TIMEOUT, CAPTURE_CTRL drops, and the MCU keeps answering requests.
    FakeBackend start_timeout_backend;
    start_timeout_backend.set_auto_acknowledge(false);
    TransportService start_timeout_service(start_timeout_backend);
    start_timeout_service.initialize();
    static_cast<void>(start_timeout_backend.take_uart_tx()); // the start delimiter
    start_timeout_backend.push_uart(make_control_frame(ft::transport::ControlType::START_CAPTURE, 21U));
    start_timeout_service.poll();
    assert(start_timeout_service.status().capture_state == CaptureState::STARTING);
    start_timeout_backend.advance(ft::transport::START_TIMEOUT_US - 1U);
    start_timeout_service.poll();
    assert(start_timeout_service.status().capture_state == CaptureState::STARTING);
    assert(start_timeout_backend.capture_ctrl());
    start_timeout_backend.advance(2U);
    start_timeout_service.poll();
    assert(start_timeout_service.status().capture_state == CaptureState::STARTING);
    assert(start_timeout_backend.camera_mask() == ft::transport::ALL_CAMERAS);
    start_timeout_backend.advance(ft::transport::START_TIMEOUT_US + 1U);
    for (unsigned int index = 0U; index < 4U; ++index) start_timeout_service.poll();
    assert(start_timeout_service.status().capture_state == CaptureState::FAULT);
    assert(start_timeout_service.status().fault == ft::transport::CaptureFault::START_TIMEOUT);
    assert(!start_timeout_backend.capture_ctrl());
    assert(!start_timeout_backend.take_uart_tx().empty()); // the NACK and the fault event
    start_timeout_backend.push_uart(make_control_frame(ft::transport::ControlType::STATUS, 22U));
    for (unsigned int index = 0U; index < 4U; ++index) start_timeout_service.poll();
    assert(!start_timeout_backend.take_uart_tx().empty());
    // RESTART with every camera armed starts the next epoch.
    start_timeout_backend.set_auto_acknowledge(true);
    assert(start_timeout_service.request_restart());
    for (unsigned int index = 0U; index < 4U; ++index) start_timeout_service.poll();
    assert(start_timeout_service.status().capture_state == CaptureState::RUNNING);

    // One camera silent while the others deliver chunks: after 500 ms it is
    // masked and reported, and the start completes once the FPGA, no longer
    // waiting for it, acknowledges.
    FakeBackend silent_backend;
    silent_backend.set_auto_acknowledge(false);
    TransportService silent_service(silent_backend);
    silent_service.initialize();
    static_cast<void>(silent_backend.take_uart_tx()); // the start delimiter
    assert(silent_service.request_start());
    silent_service.poll();
    silent_backend.chunk_event(0U);
    silent_backend.chunk_event(2U);
    silent_service.on_chunk_interrupt();
    silent_backend.advance(ft::transport::START_TIMEOUT_US + 1U);
    silent_service.poll();
    assert(silent_service.status().capture_state == CaptureState::STARTING);
    assert(silent_backend.camera_mask() == 0x02U);
    assert(silent_service.take_silent_cameras() == 0x02U);
    assert(silent_service.take_silent_cameras() == 0U);
    silent_backend.set_capture_status(true);
    silent_service.poll();
    assert(silent_service.status().capture_state == CaptureState::RUNNING);
    // Without the acknowledgment even then, although no silent camera is left, the
    // next deadline faults the epoch.
    FakeBackend      late_backend;
    TransportService late_service(late_backend);
    late_backend.set_auto_acknowledge(false);
    late_service.initialize();
    static_cast<void>(late_backend.take_uart_tx()); // the start delimiter
    assert(late_service.request_start());
    late_service.poll();
    late_backend.chunk_event(0U);
    late_service.on_chunk_interrupt();
    late_backend.advance(ft::transport::START_TIMEOUT_US + 1U);
    late_service.poll();
    assert(late_backend.camera_mask() == 0x06U);
    late_backend.advance(ft::transport::START_TIMEOUT_US + 1U);
    for (unsigned int index = 0U; index < 4U; ++index) late_service.poll();
    assert(late_service.status().capture_state == CaptureState::FAULT);
    assert(late_service.status().fault == ft::transport::CaptureFault::START_TIMEOUT);
    // A camera that armed but completes no chunk: the FPGA acknowledges, and at
    // the start deadline the camera is masked and reported while capture runs.
    FakeBackend      armed_backend;
    TransportService armed_service(armed_backend);
    armed_service.initialize();
    static_cast<void>(armed_backend.take_uart_tx()); // the start delimiter
    assert(armed_service.request_start());
    armed_service.poll();
    assert(armed_service.status().capture_state == CaptureState::RUNNING);
    armed_backend.chunk_event(0U);
    armed_backend.chunk_event(2U);
    armed_service.on_chunk_interrupt();
    armed_backend.advance(ft::transport::START_TIMEOUT_US - 1U);
    armed_service.poll();
    assert(armed_backend.camera_mask() == 0U);
    armed_backend.advance(2U);
    armed_service.poll();
    assert(armed_service.status().capture_state == CaptureState::RUNNING);
    assert(armed_backend.camera_mask() == 0x02U);
    assert(armed_service.take_silent_cameras() == 0x02U);

    // A camera that stops later is left out the same way, 500 ms after its last
    // chunk, while the epoch and the remaining camera run on.
    const std::uint16_t armed_epoch = armed_service.status().capture_epoch;
    for (unsigned int step = 0U; step < 3U; ++step) {
        armed_backend.chunk_event(0U);
        if (step == 0U) armed_backend.chunk_event(2U);
        armed_service.on_chunk_interrupt();
        armed_service.poll();
        assert(armed_backend.camera_mask() == 0x02U);
        armed_backend.advance(200000U);
    }
    armed_service.poll();
    assert(armed_backend.camera_mask() == 0x06U);
    assert(armed_service.take_silent_cameras() == 0x04U);
    assert(armed_service.status().capture_state == CaptureState::RUNNING);

    // Cameras 1 and 2 rejoin the running epoch. The one that delivers is reported
    // with its first chunk and continues its sequence; the other is silent again
    // after its full limit.
    armed_service.set_camera_mask(0U);
    assert(armed_backend.camera_mask() == 0U);
    armed_service.poll();
    assert(armed_service.take_resumed_cameras() == 0U);
    armed_backend.advance(ft::transport::START_TIMEOUT_US - 1U);
    armed_backend.chunk_event(0U);
    armed_backend.chunk_event(2U);
    armed_service.on_chunk_interrupt();
    armed_service.poll();
    assert(armed_service.take_resumed_cameras() == 0x04U && armed_service.take_resumed_cameras() == 0U);
    assert(armed_backend.camera_mask() == 0U);
    armed_backend.advance(2U);
    armed_service.poll();
    assert(armed_backend.camera_mask() == 0x02U && armed_service.take_silent_cameras() == 0x02U);
    armed_service.poll();
    assert(armed_service.status().next_sequence[2] == 3U);
    assert(armed_service.status().capture_epoch == armed_epoch);

    // Frames longer than the default limit get the limit of the frame rate, also
    // for the start.
    FakeBackend      slow_backend;
    TransportService slow_service(slow_backend);
    slow_backend.set_auto_acknowledge(false);
    slow_service.initialize();
    slow_service.set_silence_limit(1U, 1200000U);
    slow_service.set_silence_limit(0U, 1000U); // never below the default
    assert(slow_service.request_start());
    slow_backend.advance(1199999U);
    slow_service.poll();
    assert(slow_backend.camera_mask() == 0U);
    slow_backend.chunk_event(0U);
    slow_backend.chunk_event(2U);
    slow_service.on_chunk_interrupt();
    slow_backend.set_capture_status(true);
    slow_service.poll();
    assert(slow_service.status().capture_state == CaptureState::RUNNING);
    slow_service.poll();
    assert(slow_backend.camera_mask() == 0U);
    slow_backend.advance(ft::transport::START_TIMEOUT_US - 1U);
    slow_service.poll();
    assert(slow_backend.camera_mask() == 0x02U);
    slow_backend.advance(2U);
    slow_service.poll();
    assert(slow_backend.camera_mask() == 0x07U);

    // With no chunk from any camera, all of them are left out: the epoch runs on
    // without records, so that each can rejoin it.
    FakeBackend      quiet_backend;
    TransportService quiet_service(quiet_backend);
    quiet_service.initialize();
    static_cast<void>(quiet_backend.take_uart_tx()); // the start delimiter
    assert(quiet_service.request_start());
    quiet_service.poll();
    quiet_backend.advance(ft::transport::START_TIMEOUT_US + 1U);
    quiet_service.poll();
    assert(quiet_service.status().capture_state == CaptureState::RUNNING);
    assert(quiet_backend.camera_mask() == ft::transport::ALL_CAMERAS);
    assert(quiet_service.take_silent_cameras() == ft::transport::ALL_CAMERAS);
    // The same with every camera left out before the start.
    FakeBackend      none_backend;
    TransportService none_service(none_backend);
    none_service.initialize();
    none_service.set_camera_mask(ft::transport::ALL_CAMERAS);
    assert(none_backend.camera_mask() == ft::transport::ALL_CAMERAS);
    assert(none_service.request_start());
    none_service.poll();
    assert(none_service.status().capture_state == CaptureState::RUNNING);
    none_backend.advance(ft::transport::START_TIMEOUT_US + 1U);
    none_service.poll();
    assert(none_service.take_silent_cameras() == 0U);

    // An acknowledgment that never drops: the stop completes after 10 ms anyway
    // and the epoch faults with STOP_TIMEOUT.
    FakeBackend      stop_timeout_backend;
    TransportService stop_timeout_service(stop_timeout_backend);
    stop_timeout_service.initialize();
    static_cast<void>(stop_timeout_backend.take_uart_tx()); // the start delimiter
    assert(stop_timeout_service.request_start());
    stop_timeout_service.poll();
    assert(stop_timeout_service.status().capture_state == CaptureState::RUNNING);
    stop_timeout_backend.set_auto_acknowledge(false);
    assert(stop_timeout_service.request_stop());
    stop_timeout_service.poll();
    assert(!stop_timeout_backend.capture_ctrl());
    assert(stop_timeout_service.status().capture_state == CaptureState::STOPPING);
    stop_timeout_backend.advance(ft::transport::STOP_TIMEOUT_US + 1U);
    stop_timeout_service.poll();
    assert(stop_timeout_service.status().capture_state == CaptureState::FAULT);
    assert(stop_timeout_service.status().fault == ft::transport::CaptureFault::STOP_TIMEOUT);
    stop_timeout_backend.set_capture_status(false);
    stop_timeout_backend.set_auto_acknowledge(true);
    assert(stop_timeout_service.request_restart());
    for (unsigned int index = 0U; index < 4U; ++index) stop_timeout_service.poll();
    assert(stop_timeout_service.status().capture_state == CaptureState::RUNNING);

    // A sticky FPGA FIFO overflow aborts exactly one epoch. IRQ sampling
    // must not enqueue the coincident chunk, and polling must not recount it.
    FakeBackend      fifo_backend;
    TransportService fifo_service(fifo_backend);
    fifo_service.initialize();
    static_cast<void>(fifo_backend.take_uart_tx()); // the start delimiter
    assert(fifo_service.request_start());
    fifo_service.poll();
    fifo_backend.set_overflow(true);
    fifo_backend.chunk_event(0U);
    fifo_service.on_chunk_interrupt();
    fifo_service.poll();
    fifo_service.poll();
    assert(fifo_backend.crc_starts() == 0U);
    assert(fifo_service.status().capture_state == CaptureState::FAULT);
    assert(fifo_service.status().source_overruns == 1U);
    assert(fifo_service.status().queue_overruns == 0U);
    assert(!fifo_backend.capture_ctrl());
    // After RESTART, a new overflow while running counts a second source overrun and
    // faults the new epoch.
    assert(fifo_service.request_restart());
    fifo_service.poll();
    fifo_service.poll();
    fifo_backend.set_overflow(true);
    fifo_service.poll();
    assert(fifo_service.status().capture_state == CaptureState::FAULT);
    assert(fifo_service.status().source_overruns == 2U);

    return 0;
}
