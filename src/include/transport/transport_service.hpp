#pragma once

#include <array>
#include <atomic>
#include <cstddef>
#include <cstdint>

#include "transport/internal/chunk_queue.hpp"
#include "transport/internal/control_channel.hpp"
#include "transport/internal/transport_backend.hpp"
#include "transport/transport_types.hpp"

namespace ft::transport {

class TransportService {
public:
    TransportService();
    explicit TransportService(internal::TransportBackend& backend);

    void                   initialize();
    void                   poll();
    const TransportStatus& status() const;

    bool request_start();
    bool request_stop();
    bool request_restart();

    void on_gpio4_interrupt();

private:
    friend class internal::ControlChannel;
    // Test-only state seeding for sequence/epoch wrap coverage.  The friend
    // has no production implementation or runtime register surface.
    friend class TransportServiceTestAccess;

    CaptureState capture_state() const {
        return static_cast<CaptureState>(this->lifecycle_state.load(std::memory_order_acquire));
    }

    void publish_capture_state(CaptureState value) {
        this->lifecycle_state.store(static_cast<std::uint32_t>(value), std::memory_order_release);
        this->state.status.capture_state = value;
    }

    enum class WorkerState : std::uint8_t { IDLE = 0U, CRC = 1U, WRDMA = 2U, WRDONE = 3U };

    void                begin_new_epoch();
    void                start_epoch();
    bool                enqueue_chunk(std::uint8_t stream);
    void                process_worker();
    void                complete_worker(bool success);
    void                discard_worker();
    void                retire_outstanding(std::uint8_t stream);
    void                poll_lifecycle();
    void                send_stop_request();
    void                request_abort();
    void                refresh_status_mirrors();
    bool                ready_is_asserted() const;
    const std::uint8_t* chunk_address(std::uint8_t stream, std::uint8_t chunk) const;

    internal::TransportBackend*                                    backend = nullptr;
    TransportState                                                 state {};
    internal::ControlChannel                                       control_channel {};
    std::uint8_t                                                   chunk_levels = 0U;
    std::array<internal::ChunkQueue, TRANSPORT_STREAM_COUNT>       queues {};
    std::array<std::uint8_t, TRANSPORT_STREAM_COUNT>               next_slot {};
    std::array<std::atomic<std::uint32_t>, TRANSPORT_STREAM_COUNT> next_sequence {};
    std::array<std::atomic<std::uint32_t>, TRANSPORT_STREAM_COUNT> outstanding {};
    std::atomic<std::uint32_t>                                     source_overruns { 0U };
    std::atomic<std::uint32_t>                                     queue_overruns { 0U };

    ChunkDescriptor                                  current_descriptor {};
    std::array<std::uint8_t, TRANSPORT_HEADER_BYTES> current_header {};
    WorkerState                                      worker_state = WorkerState::IDLE;
    bool                                             wrdma_started = false;
    bool                                             has_current = false;
    std::atomic<std::uint32_t>                       lifecycle_state { static_cast<std::uint32_t>(CaptureState::STOPPED) };
    std::atomic<std::uint32_t>                       stop_requested { 0U };
    std::atomic<std::uint32_t>                       stop_signal_sent { 0U };
    std::atomic<std::uint32_t>                       fault_pending { 0U };
    bool                                             restart_after_stop = false;
    bool                                             start_ack_pending = false;
    std::uint32_t                                    start_deadline_us = 0U;
    std::uint32_t                                    worker_deadline_us = 0U;
    std::uint32_t                                    stop_deadline_us = 0U;
};

} // namespace ft::transport
