#include <array>
#include <cassert>
#include <cstdint>
#include <deque>
#include <vector>

#include "transport/internal/chunk_queue.hpp"
#include "transport/protocol/cobs_codec.hpp"
#include "transport/protocol/protocol_codec.hpp"
#include "transport/transport_service.hpp"

namespace {

using ft::transport::BackendPoll;
using ft::transport::CaptureState;
using ft::transport::ChunkDescriptor;
using ft::transport::k_chunk_flag_capture_start;
using ft::transport::TransportService;
using ft::transport::internal::TransportBackend;
using ft::transport::internal::TransportObserver;

class FakeBackend final : public TransportBackend {
public:
    void initialize() override {}
    std::uint8_t gpio4_levels() const override { return gpio4_; }
    std::uint8_t gpio9_levels() const override { return gpio9_; }
    bool capture_stopped() const override { return capture_stopped_; }
    bool c5_ready() const override { return ready_; }
    void set_cam_stabilized(bool enabled) override {
        cam_stabilized_ = enabled;
        capture_stopped_ = !enabled;
    }
    void clear_gpio4_interrupt(std::uint8_t) override {}

    bool uart_receive(std::uint8_t& value) override {
        if (rx_.empty()) return false;
        value = rx_.front();
        rx_.pop_front();
        return true;
    }
    std::size_t uart_send(
        const std::uint8_t* data,
        std::size_t bytes
    ) override {
        const std::size_t accepted =
            bytes < uart_tx_limit_ ? bytes : uart_tx_limit_;
        tx_.insert(tx_.end(), data, data + accepted);
        return accepted;
    }
    std::uint32_t now_us() const override { return now_; }

    void start_crc(
        const std::uint8_t* metadata,
        std::size_t metadata_bytes,
        const std::uint8_t*,
        std::size_t
    ) override {
        crc_ = ft::transport::protocol::ProtocolCodec::crc32_ieee(
            metadata,
            metadata_bytes
        );
        crc_pending_ = true;
    }
    BackendPoll poll_crc(std::uint32_t& value) override {
        if (!crc_pending_) return BackendPoll::ERROR;
        if (hold_crc_) return BackendPoll::PENDING;
        crc_pending_ = false;
        value = crc_;
        return BackendPoll::DONE;
    }
    bool cancel_crc() override {
        crc_pending_ = false;
        return true;
    }
    bool crc32_qualification(
        const std::uint8_t* data,
        std::size_t bytes,
        std::uint32_t& value
    ) override {
        value = ft::transport::protocol::ProtocolCodec::crc32_ieee(data, bytes);
        return true;
    }
    bool start_wrdma(
        const std::uint8_t*,
        std::size_t,
        const std::uint8_t*,
        std::size_t
    ) override {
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
        wrdma_pending_ = false;
        return true;
    }
    bool start_wrdone() override {
        wrdone_pending_ = true;
        return true;
    }
    BackendPoll poll_wrdone() override {
        if (!wrdone_pending_) return BackendPoll::ERROR;
        wrdone_pending_ = false;
        return BackendPoll::DONE;
    }
    bool cancel_wrdone() override {
        wrdone_pending_ = false;
        return true;
    }
    void enter_critical() override {}
    void leave_critical() override {}

    void chunk_event(std::uint8_t stream) {
        gpio4_ ^= (std::uint8_t) (1U << (stream + 1U));
    }
    void frame_snapshot(std::uint8_t stream) {
        gpio9_ ^= (std::uint8_t) (1U << stream);
    }
    void advance(std::uint32_t us) { now_ += us; }
    void set_ready(bool ready) { ready_ = ready; }
    void hold_crc(bool hold) { hold_crc_ = hold; }
    void hold_wrdma(bool hold) { hold_wrdma_ = hold; }
    void fail_wrdma(bool fail) { fail_wrdma_ = fail; }
    void push_uart(const std::vector<std::uint8_t>& frame) {
        for (const std::uint8_t byte : frame) rx_.push_back(byte);
    }
    void set_uart_tx_limit(std::size_t limit) { uart_tx_limit_ = limit; }
    std::vector<std::uint8_t> take_uart_tx() {
        std::vector<std::uint8_t> result = tx_;
        tx_.clear();
        return result;
    }

private:
    std::uint8_t gpio4_ = ft::transport::k_gpio4_capture_stopped;
    std::uint8_t gpio9_ = 0U;
    bool capture_stopped_ = true;
    bool cam_stabilized_ = false;
    bool ready_ = true;
    std::uint32_t now_ = 0U;
    std::uint32_t crc_ = 0U;
    bool crc_pending_ = false;
    bool hold_crc_ = false;
    bool wrdma_pending_ = false;
    bool hold_wrdma_ = false;
    bool fail_wrdma_ = false;
    bool wrdone_pending_ = false;
    std::deque<std::uint8_t> rx_{};
    std::vector<std::uint8_t> tx_{};
    std::size_t uart_tx_limit_ = 1024U;
};

class RecordingObserver final : public TransportObserver {
public:
    void on_descriptor(const ChunkDescriptor& descriptor) override {
        descriptors.push_back(descriptor);
    }

    void on_record_complete(
        const ChunkDescriptor& descriptor,
        bool success,
        std::uint32_t
    ) override {
        if (success) completed.push_back(descriptor);
    }

    void on_record_discarded(const ChunkDescriptor& descriptor) override {
        discarded.push_back(descriptor);
    }

    void on_isr_timing(std::uint32_t, std::uint32_t) override {
        ++isr_count;
    }

    std::deque<ChunkDescriptor> descriptors{};
    std::deque<ChunkDescriptor> completed{};
    std::deque<ChunkDescriptor> discarded{};
    std::uint32_t isr_count = 0U;
};

std::vector<std::uint8_t> make_control_frame(
    ft::transport::ControlType type,
    std::uint16_t transaction
) {
    std::array<std::uint8_t, ft::transport::k_control_decoded_max> decoded{};
    ft::transport::protocol::ProtocolCodec::write_le16(
        decoded.data() + 2U,
        transaction
    );
    decoded[0] = ft::transport::k_control_version;
    decoded[1] = static_cast<std::uint8_t>(type);
    ft::transport::protocol::ProtocolCodec::write_le16(
        decoded.data() + 4U,
        0U
    );
    const std::uint16_t crc =
        ft::transport::protocol::ProtocolCodec::crc16_ccitt(
            decoded.data(),
            6U
        );
    ft::transport::protocol::ProtocolCodec::write_le16(
        decoded.data() + 6U,
        crc
    );
    std::array<std::uint8_t, ft::transport::k_control_encoded_max> encoded{};
    std::size_t encoded_bytes = 0U;
    const bool encoded_ok = ft::transport::protocol::CobsCodec::encode(
        decoded.data(),
        8U,
        encoded.data(),
        encoded.size(),
        encoded_bytes
    );
    assert(encoded_ok);
    std::vector<std::uint8_t> result(
        encoded.begin(),
        encoded.begin() + encoded_bytes
    );
    result.push_back(0U);
    return result;
}

}  // namespace

namespace ft::transport {

// This accessor exists only in the host regression translation unit.  It
// seeds wrap-boundary state without adding a production register or method.
class TransportServiceTestAccess {
public:
    static void seed_sequence(
        TransportService& service,
        std::uint8_t stream,
        std::uint32_t sequence,
        bool stream_started
    ) {
        service.next_sequence_[stream].store(
            sequence,
            std::memory_order_relaxed
        );
        service.epoch_stream_started_[stream] = stream_started;
    }

    static void seed_epoch(TransportService& service, std::uint16_t epoch) {
        service.state_.status.capture_epoch = epoch;
    }
};

}  // namespace ft::transport

namespace ft::transport::internal {

TransportBackend& sdk_transport_backend() {
    static FakeBackend backend;
    return backend;
}

}  // namespace ft::transport::internal

int main() {
    ft::transport::internal::ChunkQueue queue;
    ChunkDescriptor queued{};
    for (std::uint32_t index = 0U; index < 100000U; ++index) {
        queued.sequence = index;
        assert(queue.push(queued));
        ChunkDescriptor popped{};
        assert(queue.pop(popped));
        assert(popped.sequence == index);
    }

    FakeBackend backend;
    RecordingObserver observer;
    TransportService service(backend, &observer);
    service.initialize();
    assert(service.status().capture_state ==
           ft::transport::CaptureState::STOPPED);
    assert(service.request_start());
    service.poll();
    assert(service.status().capture_state ==
           ft::transport::CaptureState::RUNNING);

    backend.chunk_event(0U);
    service.on_gpio4_interrupt();
    assert(observer.isr_count == 1U);
    assert(observer.descriptors.size() == 1U);
    assert(
        (observer.descriptors.front().flags &
         ft::transport::k_chunk_flag_capture_start) != 0U
    );
    service.poll();
    service.poll();
    service.poll();
    service.poll();
    assert(observer.completed.size() == 1U);

    backend.frame_snapshot(0U);
    backend.chunk_event(1U);
    service.on_gpio4_interrupt();
    assert(observer.isr_count == 2U);
    assert(observer.descriptors.size() == 2U);
    assert(
        (observer.descriptors.back().flags &
         ft::transport::k_chunk_flag_frame_end) == 0U
    );
    backend.chunk_event(0U);
    service.on_gpio4_interrupt();
    assert(observer.descriptors.size() == 3U);
    assert(
        (observer.descriptors.back().flags &
         ft::transport::k_chunk_flag_frame_end) != 0U
    );
    service.poll();
    service.poll();
    service.poll();
    service.poll();
    service.poll();
    service.poll();
    service.poll();
    service.poll();
    assert(observer.completed.size() == 3U);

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
    assert(observer.completed.size() == 4U);

    assert(service.request_restart());
    for (unsigned int index = 0U; index < 4U; ++index) service.poll();
    assert(service.status().capture_state ==
           ft::transport::CaptureState::RUNNING);
    assert(service.status().capture_epoch == 2U);

    backend.chunk_event(1U);
    service.on_gpio4_interrupt();
    assert(service.request_stop());
    service.poll();
    assert(service.status().capture_state ==
           ft::transport::CaptureState::STOPPED);
    assert(service.status().pending_chunks[1] == 0U);

    // A stop during CRC discards the owned descriptor.  It is not a failed
    // record: the worker never started SPI and normal STOP must remain
    // successful.
    FakeBackend crc_stop_backend;
    RecordingObserver crc_stop_observer;
    TransportService crc_stop_service(crc_stop_backend, &crc_stop_observer);
    crc_stop_service.initialize();
    assert(crc_stop_service.request_start());
    crc_stop_service.poll();
    crc_stop_backend.chunk_event(0U);
    crc_stop_service.on_gpio4_interrupt();
    crc_stop_backend.hold_crc(true);
    crc_stop_service.poll();
    assert(crc_stop_service.request_stop());
    crc_stop_service.poll();
    assert(crc_stop_service.status().capture_state ==
           CaptureState::STOPPING);
    crc_stop_service.poll();
    assert(crc_stop_service.status().capture_state == CaptureState::STOPPED);
    assert(crc_stop_observer.completed.empty());
    assert(crc_stop_observer.discarded.size() == 1U);

    // State-changing commands are serialized.  A duplicate STOP received
    // while STOPPING is held until the one transition completes, then the
    // completed reply is safe to replay with the same transaction ID.
    FakeBackend control_backend;
    TransportService control_service(control_backend, nullptr);
    control_service.initialize();
    control_backend.push_uart(make_control_frame(
        ft::transport::ControlType::START_CAPTURE,
        10U
    ));
    control_service.poll();
    const std::vector<std::uint8_t> start_reply =
        control_backend.take_uart_tx();
    assert(!start_reply.empty());
    control_backend.hold_crc(true);
    control_backend.chunk_event(0U);
    control_service.on_gpio4_interrupt();
    control_service.poll();
    control_backend.push_uart(make_control_frame(
        ft::transport::ControlType::STOP_CAPTURE,
        11U
    ));
    control_service.poll();
    control_backend.push_uart(make_control_frame(
        ft::transport::ControlType::STOP_CAPTURE,
        11U
    ));
    control_service.poll();
    const std::vector<std::uint8_t> stop_reply =
        control_backend.take_uart_tx();
    assert(!stop_reply.empty());
    assert(control_service.status().capture_state == CaptureState::STOPPED);
    control_backend.push_uart(make_control_frame(
        ft::transport::ControlType::STOP_CAPTURE,
        11U
    ));
    control_service.poll();
    assert(control_backend.take_uart_tx() == stop_reply);

    // A one-byte TX FIFO never blocks the main loop; repeated polls drain a
    // complete bounded response without losing the command protocol state.
    control_backend.set_uart_tx_limit(1U);
    control_backend.push_uart(make_control_frame(
        ft::transport::ControlType::STATUS,
        12U
    ));
    for (unsigned int poll = 0U; poll < 128U; ++poll) {
        control_service.poll();
        if (!control_backend.take_uart_tx().empty()) {
            // The FIFO bound is exercised by each poll.  Continue until the
            // pending response has drained on a subsequent status request.
        }
    }
    control_backend.push_uart(make_control_frame(
        ft::transport::ControlType::STATUS,
        13U
    ));
    for (unsigned int poll = 0U; poll < 128U; ++poll) {
        control_service.poll();
    }
    assert(!control_backend.take_uart_tx().empty());

    // STOP preserves a descriptor after SPI DMA has started: WRDMA and
    // WR_DONE finish, then the lifecycle acknowledges STOP without a discard.
    FakeBackend inflight_backend;
    RecordingObserver inflight_observer;
    TransportService inflight_service(inflight_backend, &inflight_observer);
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
    assert(inflight_observer.completed.empty());
    inflight_backend.hold_wrdma(false);
    inflight_service.poll();
    inflight_service.poll();
    inflight_service.poll();
    assert(inflight_service.status().capture_state == CaptureState::STOPPED);
    assert(inflight_observer.completed.size() == 1U);
    assert(inflight_observer.discarded.empty());

    // A real SPI error and a deadline both fault the epoch.  An explicit
    // RESTART is then the only path that creates a new running epoch.
    FakeBackend error_backend;
    TransportService error_service(error_backend, nullptr);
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

    FakeBackend timeout_backend;
    TransportService timeout_service(timeout_backend, nullptr);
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
    assert(timeout_service.status().dma_errors != 0U);

    // A sequence wrap is not a new capture-start marker.  Epoch wrap skips
    // zero, which remains reserved as the uninitialized value.
    FakeBackend wrap_backend;
    RecordingObserver wrap_observer;
    TransportService wrap_service(wrap_backend, &wrap_observer);
    wrap_service.initialize();
    assert(wrap_service.request_start());
    wrap_service.poll();
    ft::transport::TransportServiceTestAccess::seed_sequence(
        wrap_service,
        0U,
        0xFFFFFFFFU,
        true
    );
    ft::transport::TransportServiceTestAccess::seed_epoch(
        wrap_service,
        0xFFFFU
    );
    wrap_backend.chunk_event(0U);
    wrap_service.on_gpio4_interrupt();
    assert(!wrap_observer.descriptors.empty());
    assert(wrap_observer.descriptors.back().sequence == 0xFFFFFFFFU);
    assert(wrap_observer.descriptors.back().capture_epoch == 0xFFFFU);
    assert((wrap_observer.descriptors.back().flags &
            k_chunk_flag_capture_start) == 0U);
    wrap_backend.chunk_event(0U);
    wrap_service.on_gpio4_interrupt();
    assert(wrap_observer.descriptors.back().sequence == 0U);
    assert((wrap_observer.descriptors.back().flags &
            k_chunk_flag_capture_start) == 0U);
    wrap_service.poll();
    wrap_service.poll();
    wrap_service.poll();
    wrap_service.poll();
    assert(wrap_service.request_stop());
    wrap_service.poll();
    wrap_service.poll();
    assert(wrap_service.request_start());
    wrap_service.poll();
    assert(wrap_service.status().capture_epoch == 1U);

    std::array<std::uint8_t, 9U> vector{
        '1', '2', '3', '4', '5', '6', '7', '8', '9'
    };
    std::uint32_t actual = 0U;
    assert(service.crc32_hardware_qualification(
        vector.data(),
        vector.size(),
        0xCBF43926U,
        actual
    ));

    FakeBackend overflow_backend;
    RecordingObserver overflow_observer;
    TransportService overflow_service(overflow_backend, &overflow_observer);
    overflow_service.initialize();
    assert(overflow_service.request_start());
    overflow_service.poll();
    for (unsigned int index = 0U; index < 15U; ++index) {
        overflow_backend.chunk_event(0U);
        overflow_service.on_gpio4_interrupt();
    }
    overflow_service.poll();
    assert(overflow_service.status().capture_state ==
           ft::transport::CaptureState::FAULT);
    overflow_service.poll();
    assert(overflow_service.status().capture_state ==
           ft::transport::CaptureState::FAULT);
    assert(overflow_service.request_restart());
    overflow_service.poll();
    overflow_service.poll();
    assert(overflow_service.status().capture_state ==
           ft::transport::CaptureState::RUNNING);
    return 0;
}
