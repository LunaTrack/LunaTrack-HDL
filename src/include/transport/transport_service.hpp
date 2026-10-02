#pragma once

#include <array>
#include <atomic>
#include <cstddef>
#include <cstdint>

#include "transport/internal/chunk_queue.hpp"
#include "transport/internal/control_channel.hpp"
#include "transport/internal/gpio_event_sampler.hpp"
#include "transport/internal/transport_backend.hpp"
#include "transport/transport_types.hpp"

namespace ft::transport {

class TransportService {
public:
    TransportService();
    explicit TransportService(
        internal::TransportBackend& backend,
        internal::TransportObserver* observer = nullptr
    );

    void initialize();
    void poll();
    const TransportStatus& status() const;

    void set_observer(internal::TransportObserver* observer);
    bool request_start();
    bool request_stop();
    bool request_restart();
    bool crc32_hardware_qualification(
        const std::uint8_t* data,
        std::size_t bytes,
        std::uint32_t expected,
        std::uint32_t& actual
    );

    void on_gpio4_interrupt();

private:
    friend class internal::ControlChannel;
    // Test-only state seeding for sequence/epoch wrap coverage.  The friend
    // has no production implementation or runtime register surface.
    friend class TransportServiceTestAccess;

    CaptureState capture_state() const {
        return static_cast<CaptureState>(
            lifecycle_state_.load(std::memory_order_acquire)
        );
    }

    void publish_capture_state(CaptureState state) {
        lifecycle_state_.store(
            static_cast<std::uint32_t>(state),
            std::memory_order_release
        );
        state_.status.capture_state = state;
    }

    enum class WorkerState : std::uint8_t {
        IDLE = 0U,
        CRC = 1U,
        WRDMA = 2U,
        WRDONE = 3U
    };

    void begin_new_epoch();
    void start_epoch();
    bool enqueue_chunk(std::uint8_t stream, std::uint8_t flags);
    void process_worker();
    void complete_worker(bool success);
    void discard_worker();
    void poll_lifecycle();
    void refresh_status_mirrors();
    bool ready_is_asserted() const;
    const std::uint8_t* chunk_address(
        std::uint8_t stream,
        std::uint8_t chunk
    ) const;

    internal::TransportBackend* backend_ = nullptr;
    internal::TransportObserver* observer_ = nullptr;
    TransportState state_{};
    internal::ControlChannel control_channel_{};
    internal::GpioEventSampler gpio_event_sampler_{};
    std::array<internal::ChunkQueue, k_transport_stream_count> queues_{};
    std::array<std::uint8_t, k_transport_stream_count> next_slot_{};
    std::array<std::uint8_t, k_transport_stream_count> next_frame_id_{};
    std::array<bool, k_transport_stream_count> epoch_stream_started_{};
    std::array<std::atomic<std::uint32_t>, k_transport_stream_count>
        next_sequence_{};
    std::array<std::atomic<std::uint32_t>, k_transport_stream_count> outstanding_{};
    std::atomic<std::uint32_t> source_overruns_{0U};
    std::atomic<std::uint32_t> queue_overruns_{0U};

    ChunkDescriptor current_descriptor_{};
    std::array<std::uint8_t, k_transport_header_bytes> current_header_{};
    WorkerState worker_state_ = WorkerState::IDLE;
    bool wrdma_started_ = false;
    bool has_current_ = false;
    std::atomic<std::uint32_t> lifecycle_state_{
        static_cast<std::uint32_t>(CaptureState::STOPPED)
    };
    std::atomic<std::uint32_t> stop_requested_{0U};
    std::atomic<std::uint32_t> stop_signal_sent_{0U};
    std::atomic<std::uint32_t> fault_pending_{0U};
    bool restart_after_stop_ = false;
    std::uint32_t worker_deadline_us_ = 0U;
    std::uint32_t stop_deadline_us_ = 0U;
};

}  // namespace ft::transport
