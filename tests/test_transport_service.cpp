#include <array>
#include <cassert>
#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <deque>
#include <vector>

#include "assertions/assertion_handler.hpp"
#include "transport/protocol/cobs_codec.hpp"
#include "transport/protocol/cobs_codec.hpp"
#include "transport/protocol/protocol_codec.hpp"
#include "transport/transport_service.hpp"

namespace {

using ft::transport::BackendPoll;
using ft::transport::CaptureState;
using ft::transport::TransportService;
using ft::transport::internal::TransportBackend;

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
    std::size_t decoded_bytes = 0U;
    const bool ok = ft::transport::protocol::CobsCodec::decode(tx.data(), length, decoded.data(), decoded.size(), decoded_bytes);
    assert(ok);
    return std::vector<std::uint8_t>(decoded.begin(), decoded.begin() + decoded_bytes);
}

class FakeBackend final : public TransportBackend {
public:
    void         initialize() override {}
    std::uint8_t gpio4_levels() const override {
        return gpio4_;
    }
    bool capture_status() const override {
        return capture_status_;
    }
    bool ahb_overflow() const override {
        return overflow_;
    }
    bool c5_ready() const override {
        return ready_;
    }
    void set_capture_ctrl(bool enabled) override {
        capture_ctrl_ = enabled;
        if (auto_acknowledge_) capture_status_ = enabled;
        if (!enabled) {
            gpio4_ = 0U;
            overflow_ = false;
        }
    }
    void clear_gpio4_interrupt(std::uint8_t) override {}

    bool uart_receive(std::uint8_t& value) override {
        if (rx_.empty()) return false;
        value = rx_.front();
        rx_.pop_front();
        return true;
    }
    std::size_t uart_send(const std::uint8_t* data, std::size_t bytes) override {
        const std::size_t accepted = bytes < uart_tx_limit_ ? bytes : uart_tx_limit_;
        tx_.insert(tx_.end(), data, data + accepted);
        return accepted;
    }
    std::uint32_t now_us() const override {
        return now_;
    }

    void start_crc(const std::uint8_t* metadata,
                   std::size_t         metadata_bytes,
                   const std::uint8_t* payload,
                   std::size_t         payload_bytes) override {
        (void) payload_bytes;
        crc_ = crc32_ieee(metadata, metadata_bytes);
        last_metadata_.assign(metadata, metadata + metadata_bytes);
        last_payload_ = reinterpret_cast<std::uintptr_t>(payload);
        ++crc_starts_;
        crc_pending_ = true;
    }
    BackendPoll poll_crc(std::uint32_t& value) override {
        if (!crc_pending_) return BackendPoll::ERROR;
        if (fail_crc_poll_) return BackendPoll::ERROR;
        if (hold_crc_) return BackendPoll::PENDING;
        crc_pending_ = false;
        value = crc_;
        return BackendPoll::DONE;
    }
    bool cancel_crc() override {
        if (refuse_cancel_crc_) return false;
        crc_pending_ = false;
        return true;
    }
    bool start_wrdma(const std::uint8_t*, std::size_t, const std::uint8_t*, std::size_t) override {
        if (fail_start_wrdma_) return false;
        wrdma_pending_ = true;
        return true;
    }
    BackendPoll poll_wrdma() override {
        if (!wrdma_pending_) return BackendPoll::ERROR;
        if (hold_wrdma_) return BackendPoll::PENDING;
        if (fail_wrdma_) {
            fail_wrdma_ = false;
            wrdma_pending_ = false;
            return BackendPoll::ERROR;
        }
        wrdma_pending_ = false;
        return BackendPoll::DONE;
    }
    bool cancel_wrdma() override {
        if (refuse_cancel_wrdma_) return false;
        wrdma_pending_ = false;
        return true;
    }
    bool start_wrdone() override {
        if (fail_start_wrdone_) return false;
        wrdone_pending_ = true;
        return true;
    }
    BackendPoll poll_wrdone() override {
        if (!wrdone_pending_) return BackendPoll::ERROR;
        if (fail_poll_wrdone_) return BackendPoll::ERROR;
        if (hold_wrdone_) return BackendPoll::PENDING;
        wrdone_pending_ = false;
        return BackendPoll::DONE;
    }
    bool cancel_wrdone() override {
        if (refuse_cancel_wrdone_) return false;
        wrdone_pending_ = false;
        return true;
    }
    void enter_critical() override {}
    void leave_critical() override {}

    std::uint32_t crc_starts() const {
        return crc_starts_;
    }
    std::uint32_t last_epoch() const {
        return ft::transport::protocol::ProtocolCodec::read_le16(last_metadata_.data() + 4U);
    }
    std::uint32_t last_sequence() const {
        return ft::transport::protocol::ProtocolCodec::read_le32(last_metadata_.data() + 8U);
    }
    std::uintptr_t last_payload() const {
        return last_payload_;
    }

    void chunk_event(std::uint8_t stream) {
        gpio4_ ^= (std::uint8_t) (1U << (stream + 1U));
    }
    void set_auto_acknowledge(bool enabled) {
        auto_acknowledge_ = enabled;
    }
    void set_capture_status(bool enabled) {
        capture_status_ = enabled;
    }
    bool capture_ctrl() const {
        return capture_ctrl_;
    }
    void set_overflow(bool enabled) {
        overflow_ = enabled;
    }
    void advance(std::uint32_t us) {
        now_ += us;
    }
    void set_ready(bool ready) {
        ready_ = ready;
    }
    void hold_crc(bool hold) {
        hold_crc_ = hold;
    }
    void hold_wrdma(bool hold) {
        hold_wrdma_ = hold;
    }
    void fail_wrdma(bool fail) {
        fail_wrdma_ = fail;
    }
    void fail_crc_poll(bool fail) {
        fail_crc_poll_ = fail;
    }
    void fail_start_wrdma(bool fail) {
        fail_start_wrdma_ = fail;
    }
    void fail_start_wrdone(bool fail) {
        fail_start_wrdone_ = fail;
    }
    void fail_poll_wrdone(bool fail) {
        fail_poll_wrdone_ = fail;
    }
    void hold_wrdone(bool hold) {
        hold_wrdone_ = hold;
    }
    void refuse_cancel_crc(bool refuse) {
        refuse_cancel_crc_ = refuse;
    }
    void refuse_cancel_wrdma(bool refuse) {
        refuse_cancel_wrdma_ = refuse;
    }
    void refuse_cancel_wrdone(bool refuse) {
        refuse_cancel_wrdone_ = refuse;
    }
    void push_uart(const std::vector<std::uint8_t>& frame) {
        for (const std::uint8_t byte : frame) rx_.push_back(byte);
    }
    void set_uart_tx_limit(std::size_t limit) {
        uart_tx_limit_ = limit;
    }
    std::vector<std::uint8_t> take_uart_tx() {
        std::vector<std::uint8_t> result = tx_;
        tx_.clear();
        return result;
    }

private:
    std::uint8_t              gpio4_ = 0U;
    bool                      capture_status_ = false;
    bool                      capture_ctrl_ = false;
    bool                      auto_acknowledge_ = true;
    bool                      overflow_ = false;
    bool                      ready_ = true;
    std::uint32_t             now_ = 0U;
    std::uint32_t             crc_ = 0U;
    std::uint32_t             crc_starts_ = 0U;
    std::vector<std::uint8_t> last_metadata_ {};
    std::uintptr_t            last_payload_ = 0U;
    bool                      crc_pending_ = false;
    bool                      hold_crc_ = false;
    bool                      wrdma_pending_ = false;
    bool                      hold_wrdma_ = false;
    bool                      fail_wrdma_ = false;
    bool                      wrdone_pending_ = false;
    bool                      fail_crc_poll_ = false;
    bool                      fail_start_wrdma_ = false;
    bool                      fail_start_wrdone_ = false;
    bool                      fail_poll_wrdone_ = false;
    bool                      hold_wrdone_ = false;
    bool                      refuse_cancel_crc_ = false;
    bool                      refuse_cancel_wrdma_ = false;
    bool                      refuse_cancel_wrdone_ = false;
    std::deque<std::uint8_t>  rx_ {};
    std::vector<std::uint8_t> tx_ {};
    std::size_t               uart_tx_limit_ = 1024U;
};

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


// Running service with one chunk on stream 0 queued.
struct WorkerRig {
    FakeBackend      backend;
    TransportService service {backend};

    WorkerRig() {
        this->service.initialize();
        assert(this->service.request_start());
        this->service.poll();
    }
    void queue_chunk() {
        this->backend.chunk_event(0U);
        this->service.on_gpio4_interrupt();
    }
    void poll(unsigned int count) {
        for (unsigned int index = 0U; index < count; ++index) this->service.poll();
    }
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

void test_worker_transitions() {
    // CRC poll error.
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
    // READY low after CRC: wait without a timeout, then complete.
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
    // WRDMA poll error.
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
    // start_wrdone failure.
    {
        WorkerRig rig;
        rig.backend.fail_start_wrdone(true);
        rig.queue_chunk();
        rig.poll(3U);
        rig.expect(0U, 0U, 1U, 0U, 0U, CaptureState::FAULT);
    }
    // WRDONE poll error.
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
    // Stage timeouts with the cancel accepted and refused.
    for (unsigned int refuse = 0U; refuse < 2U; ++refuse) {
        const std::uint32_t pending = refuse != 0U ? 1U : 0U;
        {
            WorkerRig rig;
            rig.backend.hold_crc(true);
            rig.backend.refuse_cancel_crc(refuse != 0U);
            rig.queue_chunk();
            rig.poll(2U);
            rig.expect(0U, 0U, 0U, 0U, 1U, CaptureState::RUNNING);
            rig.backend.advance(1001U);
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
            rig.backend.advance(1001U);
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
            rig.backend.advance(1001U);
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

// This accessor exists only in the host regression translation unit.  It
// seeds wrap-boundary state without adding a production register or method.
class TransportServiceTestAccess {
public:
    static void seed_sequence(TransportService& service, std::uint8_t stream, std::uint32_t sequence) {
        service.cursors[stream].next_sequence = sequence;
    }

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

TransportBackend& sdk_transport_backend() {
    static FakeBackend backend;
    return backend;
}

} // namespace ft::transport::internal

int main() {
    test_worker_transitions();

    FakeBackend      backend;
    TransportService service(backend);
    service.initialize();
    assert(service.status().capture_state == ft::transport::CaptureState::STOPPED);
    assert(service.request_start());
    service.poll();
    assert(service.status().capture_state == ft::transport::CaptureState::RUNNING);

    backend.chunk_event(0U);
    service.on_gpio4_interrupt();
    for (unsigned int index = 0U; index < 4U; ++index) service.poll();
    assert(service.status().records_sent == 1U);

    backend.chunk_event(1U);
    service.on_gpio4_interrupt();
    backend.chunk_event(0U);
    service.on_gpio4_interrupt();
    for (unsigned int index = 0U; index < 8U; ++index) service.poll();
    assert(service.status().records_sent == 3U);

    backend.set_ready(false);
    backend.chunk_event(2U);
    service.on_gpio4_interrupt();
    service.poll();
    service.poll();
    service.poll();
    assert(service.status().ready_low_polls != 0U);
    backend.set_ready(true);
    service.poll();
    service.poll();
    service.poll();
    assert(service.status().records_sent == 4U);

    assert(service.request_restart());
    for (unsigned int index = 0U; index < 4U; ++index) service.poll();
    assert(service.status().capture_state == ft::transport::CaptureState::RUNNING);
    assert(service.status().capture_epoch == 2U);

    backend.chunk_event(1U);
    service.on_gpio4_interrupt();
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
    assert(crc_stop_service.request_start());
    crc_stop_service.poll();
    crc_stop_backend.chunk_event(0U);
    crc_stop_service.on_gpio4_interrupt();
    crc_stop_backend.hold_crc(true);
    crc_stop_service.poll();
    assert(crc_stop_service.request_stop());
    crc_stop_service.poll();
    assert(crc_stop_service.status().capture_state == CaptureState::STOPPING);
    crc_stop_service.poll();
    assert(crc_stop_service.status().capture_state == CaptureState::STOPPED);
    assert(crc_stop_service.status().records_sent == 0U);
    assert(crc_stop_service.status().pending_chunks[0] == 0U);

    // State-changing commands are serialized.  A duplicate STOP received
    // while STOPPING is held until the one transition completes, then the
    // completed reply is safe to replay with the same transaction ID.
    FakeBackend      control_backend;
    TransportService control_service(control_backend);
    control_service.initialize();
    control_backend.push_uart(make_control_frame(ft::transport::ControlType::START_CAPTURE, 10U));
    control_service.poll();
    const std::vector<std::uint8_t> start_reply = control_backend.take_uart_tx();
    assert(!start_reply.empty());
    control_backend.hold_crc(true);
    control_backend.chunk_event(0U);
    control_service.on_gpio4_interrupt();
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
    pending_backend.push_uart(make_control_frame(ft::transport::ControlType::START_CAPTURE, 30U));
    pending_service.poll();
    assert(pending_backend.take_uart_tx().empty());
    assert(pending_service.status().capture_state == CaptureState::STARTING);
    pending_backend.push_uart(make_control_frame(ft::transport::ControlType::STATUS, 31U));
    pending_service.poll();
    const std::vector<std::uint8_t> status_reply = decode_reply(pending_backend.take_uart_tx());
    assert(status_reply[1] == static_cast<std::uint8_t>(ft::transport::ControlType::ACK));
    assert(status_reply[6 + 6] == 1U); // capture active while STARTING
    assert(status_reply[6 + 7] == 1U); // pinmap ready
    pending_backend.push_uart(make_control_frame(ft::transport::ControlType::HELLO, 32U));
    pending_service.poll();
    const std::vector<std::uint8_t> hello_reply = decode_reply(pending_backend.take_uart_tx());
    assert(hello_reply[1] == static_cast<std::uint8_t>(ft::transport::ControlType::ACK));
    pending_backend.push_uart(make_control_frame(ft::transport::ControlType::STOP_CAPTURE, 33U));
    pending_service.poll();
    const std::vector<std::uint8_t> nack_reply = decode_reply(pending_backend.take_uart_tx());
    assert(nack_reply[1] == static_cast<std::uint8_t>(ft::transport::ControlType::NACK));
    pending_backend.set_capture_status(true);
    pending_service.poll();
    assert(pending_service.status().capture_state == CaptureState::RUNNING);

    // A one-byte TX FIFO never blocks the main loop; repeated polls drain a
    // complete bounded response without losing the command protocol state.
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
    assert(inflight_service.request_start());
    inflight_service.poll();
    inflight_backend.hold_wrdma(true);
    inflight_backend.chunk_event(0U);
    inflight_service.on_gpio4_interrupt();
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
    assert(error_service.request_start());
    error_service.poll();
    error_backend.fail_wrdma(true);
    error_backend.chunk_event(0U);
    error_service.on_gpio4_interrupt();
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
    assert(timeout_service.request_start());
    timeout_service.poll();
    timeout_backend.hold_wrdma(true);
    timeout_backend.chunk_event(0U);
    timeout_service.on_gpio4_interrupt();
    timeout_service.poll();
    timeout_service.poll();
    timeout_backend.advance(1001U);
    timeout_service.poll();
    assert(timeout_service.status().capture_state == CaptureState::FAULT);
    assert(timeout_service.status().dma_errors == 1U);

    // Sequence wrap stays in the same epoch. Epoch wrap skips zero, which
    // remains reserved as the uninitialized value.
    FakeBackend      wrap_backend;
    TransportService wrap_service(wrap_backend);
    wrap_service.initialize();
    assert(wrap_service.request_start());
    wrap_service.poll();
    ft::transport::TransportServiceTestAccess::seed_sequence(wrap_service, 0U, 0xFFFFFFFFU);
    ft::transport::TransportServiceTestAccess::seed_epoch(wrap_service, 0xFFFFU);
    wrap_backend.chunk_event(0U);
    wrap_service.on_gpio4_interrupt();
    for (unsigned int index = 0U; index < 4U; ++index) wrap_service.poll();
    assert(wrap_backend.crc_starts() == 1U);
    assert(wrap_backend.last_sequence() == 0xFFFFFFFFU);
    assert(wrap_backend.last_epoch() == 0xFFFFU);
    wrap_backend.chunk_event(0U);
    wrap_service.on_gpio4_interrupt();
    for (unsigned int index = 0U; index < 4U; ++index) wrap_service.poll();
    assert(wrap_backend.last_sequence() == 0U);
    assert(wrap_service.request_stop());
    wrap_service.poll();
    wrap_service.poll();
    assert(wrap_service.request_start());
    wrap_service.poll();
    assert(wrap_service.status().capture_epoch == 1U);

    FakeBackend      overflow_backend;
    TransportService overflow_service(overflow_backend);
    overflow_service.initialize();
    assert(overflow_service.request_start());
    overflow_service.poll();
    for (unsigned int index = 0U; index < 15U; ++index) {
        overflow_backend.chunk_event(0U);
        overflow_service.on_gpio4_interrupt();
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
    assert(limit_service.request_start());
    limit_service.poll();
    limit_backend.hold_crc(true);
    for (unsigned int index = 0U; index < 14U; ++index) {
        limit_backend.chunk_event(0U);
        limit_service.on_gpio4_interrupt();
    }
    limit_service.poll();
    assert(limit_service.status().pending_chunks[0] == 14U);
    assert(limit_service.status().capture_state == CaptureState::RUNNING);
    assert(limit_service.status().queue_overruns == 0U);
    limit_backend.chunk_event(0U);
    limit_service.on_gpio4_interrupt();
    limit_service.poll();
    assert(limit_service.status().queue_overruns == 1U);
    assert(limit_service.status().source_overruns == 1U);
    assert(limit_service.status().capture_state == CaptureState::FAULT);

    // Slots wrap modulo the 15 SRAM chunks while a backlog is pending; the
    // sequence advances by one for every record.
    FakeBackend      slot_backend;
    TransportService slot_service(slot_backend);
    slot_service.initialize();
    assert(slot_service.request_start());
    slot_service.poll();
    std::uint32_t slot_seen = 0U;
    std::uint32_t slot_sent = 0U;
    for (unsigned int round = 0U; round < 8U; ++round) {
        slot_backend.hold_crc(true);
        for (unsigned int index = 0U; index < 3U; ++index) {
            slot_backend.chunk_event(2U);
            slot_service.on_gpio4_interrupt();
        }
        slot_service.poll();
        slot_backend.hold_crc(false);
        slot_sent += 3U;
        for (unsigned int guard = 0U; guard < 100U && slot_service.status().records_sent < slot_sent; ++guard) {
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
    assert(wrap3_service.request_start());
    wrap3_service.poll();
    ft::transport::TransportServiceTestAccess::seed_sequence(wrap3_service, 0U, 0xFFFFFFFFU);
    wrap3_backend.hold_crc(true);
    for (unsigned int index = 0U; index < 3U; ++index) {
        wrap3_backend.chunk_event(0U);
        wrap3_service.on_gpio4_interrupt();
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
    assert(delayed_service.request_start());
    delayed_service.poll();
    assert(delayed_service.status().capture_state == CaptureState::STARTING);
    assert(delayed_backend.capture_ctrl());
    delayed_backend.chunk_event(0U);
    delayed_service.on_gpio4_interrupt();
    assert(delayed_service.request_stop());
    delayed_service.poll();
    assert(delayed_backend.capture_ctrl());
    assert(delayed_service.status().capture_state == CaptureState::STOPPING);
    assert(!delayed_service.request_start());
    delayed_backend.set_capture_status(true);
    delayed_service.poll();
    assert(!delayed_backend.capture_ctrl());
    // Reset edges while the stop acknowledgment propagates are ignored.
    delayed_service.on_gpio4_interrupt();
    delayed_service.poll();
    assert(delayed_service.status().capture_state == CaptureState::STOPPING);
    delayed_backend.set_capture_status(false);
    delayed_service.poll();
    assert(delayed_service.status().capture_state == CaptureState::STOPPED);
    assert(delayed_service.status().records_sent == 0U);
    assert(delayed_service.request_start());
    delayed_backend.chunk_event(0U);
    delayed_service.on_gpio4_interrupt();
    for (unsigned int index = 0U; index < 8U; ++index) delayed_service.poll();
    assert(delayed_backend.last_sequence() == 0U);
    assert(delayed_backend.last_epoch() == 2U);
    assert(delayed_backend.last_payload() == ft::transport::CAMERA_SRAM_BASE);
    assert(delayed_service.status().records_sent == 1U);
    delayed_backend.set_capture_status(true);
    delayed_service.poll();
    assert(delayed_service.status().capture_state == CaptureState::RUNNING);

    FakeBackend      uart_ack_backend;
    uart_ack_backend.set_auto_acknowledge(false);
    TransportService uart_ack_service(uart_ack_backend);
    uart_ack_service.initialize();
    uart_ack_backend.push_uart(make_control_frame(ft::transport::ControlType::START_CAPTURE, 20U));
    uart_ack_service.poll();
    assert(uart_ack_backend.take_uart_tx().empty());
    uart_ack_service.poll();
    assert(uart_ack_backend.take_uart_tx().empty());
    uart_ack_backend.set_capture_status(true);
    uart_ack_service.poll();
    assert(!uart_ack_backend.take_uart_tx().empty());

    // A sticky FPGA FIFO overflow aborts exactly one epoch. IRQ sampling
    // must not enqueue the coincident chunk, and polling must not recount it.
    FakeBackend      fifo_backend;
    TransportService fifo_service(fifo_backend);
    fifo_service.initialize();
    assert(fifo_service.request_start());
    fifo_service.poll();
    fifo_backend.set_overflow(true);
    fifo_backend.chunk_event(0U);
    fifo_service.on_gpio4_interrupt();
    fifo_service.poll();
    fifo_service.poll();
    assert(fifo_backend.crc_starts() == 0U);
    assert(fifo_service.status().capture_state == CaptureState::FAULT);
    assert(fifo_service.status().source_overruns == 1U);
    assert(fifo_service.status().queue_overruns == 0U);
    assert(!fifo_backend.capture_ctrl());
    assert(fifo_service.request_restart());
    fifo_service.poll();
    fifo_service.poll();
    fifo_backend.set_overflow(true);
    fifo_service.poll();
    assert(fifo_service.status().capture_state == CaptureState::FAULT);
    assert(fifo_service.status().source_overruns == 2U);

    return 0;
}
