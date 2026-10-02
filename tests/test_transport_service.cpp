#include <array>
#include <cassert>
#include <cstdint>
#include <deque>

#include "transport/internal/chunk_queue.hpp"
#include "transport/protocol/protocol_codec.hpp"
#include "transport/transport_service.hpp"

namespace {

using ft::transport::BackendPoll;
using ft::transport::ChunkDescriptor;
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
    std::size_t uart_send(const std::uint8_t*, std::size_t bytes) override {
        return bytes;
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

private:
    std::uint8_t gpio4_ = ft::transport::k_gpio4_capture_stopped;
    std::uint8_t gpio9_ = 0U;
    bool capture_stopped_ = true;
    bool cam_stabilized_ = false;
    bool ready_ = true;
    std::uint32_t now_ = 0U;
    std::uint32_t crc_ = 0U;
    bool crc_pending_ = false;
    bool wrdma_pending_ = false;
    bool wrdone_pending_ = false;
    std::deque<std::uint8_t> rx_{};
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

    void on_isr_timing(std::uint32_t, std::uint32_t) override {
        ++isr_count;
    }

    std::deque<ChunkDescriptor> descriptors{};
    std::deque<ChunkDescriptor> completed{};
    std::uint32_t isr_count = 0U;
};

}  // namespace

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
