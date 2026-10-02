#include "transport/transport_service.hpp"

#include "transport/protocol/protocol_codec.hpp"

namespace ft::transport {
namespace {

TransportService* g_active_instance = nullptr;

bool deadline_expired(std::uint32_t now, std::uint32_t deadline) {
    return (std::int32_t) (now - deadline) >= 0;
}

}  // namespace

TransportService::TransportService()
    : backend_(&internal::sdk_transport_backend()) {}

TransportService::TransportService(
    internal::TransportBackend& backend,
    internal::TransportObserver* observer
)
    : backend_(&backend), observer_(observer) {}

void TransportService::initialize() {
    state_ = TransportState{};
    state_.status.pinmap_ready = true;
    state_.status.capture_state = CaptureState::STOPPED;
    lifecycle_state_.store(
        static_cast<std::uint32_t>(CaptureState::STOPPED),
        std::memory_order_relaxed
    );
    stop_requested_.store(0U, std::memory_order_relaxed);
    stop_signal_sent_.store(0U, std::memory_order_relaxed);
    fault_pending_.store(0U, std::memory_order_relaxed);
    source_overruns_.store(0U, std::memory_order_relaxed);
    queue_overruns_.store(0U, std::memory_order_relaxed);
    restart_after_stop_ = false;
    worker_state_ = WorkerState::IDLE;
    wrdma_started_ = false;
    has_current_ = false;
    next_slot_.fill(0U);
    next_frame_id_.fill(0U);
    epoch_stream_started_.fill(false);
    for (std::uint8_t stream = 0U; stream < k_transport_stream_count; ++stream) {
        outstanding_[stream].store(0U, std::memory_order_relaxed);
        next_sequence_[stream].store(0U, std::memory_order_relaxed);
        queues_[stream].reset();
    }
    control_channel_.reset();
    gpio_event_sampler_.reset();
    // Bind before enabling the GPIO interrupt in the backend.  A pending
    // edge during peripheral setup must target this service, never a stale
    // instance (or a null pointer).
    g_active_instance = this;
    backend_->initialize();
    gpio_event_sampler_.initialize_baseline(
        backend_->gpio4_levels(),
        backend_->gpio9_levels()
    );
    backend_->set_cam_stabilized(false);
}

void TransportService::poll() {
    if (fault_pending_.exchange(0U, std::memory_order_acq_rel) != 0U) {
        publish_capture_state(CaptureState::FAULT);
        state_.status.capture_active = false;
        stop_requested_.store(1U, std::memory_order_release);
        stop_signal_sent_.store(0U, std::memory_order_release);
        stop_deadline_us_ = backend_->now_us() + 10000U;
    }
    if (
        stop_requested_.load(std::memory_order_acquire) != 0U &&
        stop_signal_sent_.load(std::memory_order_acquire) == 0U
    ) {
        backend_->set_cam_stabilized(false);
        stop_signal_sent_.store(1U, std::memory_order_release);
        stop_deadline_us_ = backend_->now_us() + 10000U;
    }
    refresh_status_mirrors();
    control_channel_.poll(*this);
    poll_lifecycle();
    process_worker();
    control_channel_.flush_pending(*this);
}

const TransportStatus& TransportService::status() const {
    return state_.status;
}

void TransportService::set_observer(internal::TransportObserver* observer) {
    observer_ = observer;
}

bool TransportService::request_start() {
    if (capture_state() == CaptureState::FAULT) return false;
    if (
        capture_state() == CaptureState::RUNNING ||
        capture_state() == CaptureState::STARTING
    ) return true;
    if (!backend_->capture_stopped()) return false;

    start_epoch();
    return true;
}

bool TransportService::request_stop() {
    if (capture_state() == CaptureState::STOPPED) return true;
    if (stop_requested_.load(std::memory_order_acquire) != 0U) return true;

    stop_requested_.store(1U, std::memory_order_release);
    state_.status.capture_active = false;
    publish_capture_state(CaptureState::STOPPING);
    backend_->set_cam_stabilized(false);
    stop_signal_sent_.store(1U, std::memory_order_release);
    stop_deadline_us_ = backend_->now_us() + 10000U;
    return true;
}

bool TransportService::request_restart() {
    if (capture_state() == CaptureState::FAULT) {
        restart_after_stop_ = true;
        stop_requested_.store(1U, std::memory_order_release);
        state_.status.capture_active = false;
        backend_->set_cam_stabilized(false);
        stop_signal_sent_.store(1U, std::memory_order_release);
        stop_deadline_us_ = backend_->now_us() + 10000U;
        return true;
    }
    if (capture_state() == CaptureState::STOPPED) {
        return request_start();
    }
    restart_after_stop_ = true;
    return request_stop();
}

bool TransportService::crc32_hardware_qualification(
    const std::uint8_t* data,
    std::size_t bytes,
    std::uint32_t expected,
    std::uint32_t& actual
) {
    if (!backend_->crc32_qualification(data, bytes, actual)) return false;
    return actual == expected;
}

void TransportService::on_gpio4_interrupt() {
    struct IsrTimingScope {
        internal::TransportBackend* backend;
        internal::TransportObserver* observer;
        std::uint32_t entry_cycles;

        ~IsrTimingScope() {
            if (observer != nullptr) {
                observer->on_isr_timing(
                    entry_cycles,
                    backend->now_cycles()
                );
            }
        }
    } timing{backend_, observer_, backend_->now_cycles()};

    backend_->clear_gpio4_interrupt(k_gpio4_chunk_mask);
    const std::uint8_t levels4 = backend_->gpio4_levels();
    gpio_event_sampler_.sample(levels4, backend_->gpio9_levels());
    const std::uint8_t changed = gpio_event_sampler_.chunk_changes();
    const std::uint8_t frame_changed =
        gpio_event_sampler_.frame_snapshot_changes();

    if (
        capture_state() != CaptureState::STARTING &&
        capture_state() != CaptureState::RUNNING
    ) return;

    for (
        std::uint8_t stream = 0U;
        stream < k_transport_stream_count;
        ++stream
    ) {
        const std::uint8_t bit = (std::uint8_t) (1U << (stream + 1U));
        if ((changed & bit) == 0U) continue;
        const std::uint8_t frame_bit = (std::uint8_t) (1U << stream);
        if (enqueue_chunk(
            stream,
            (frame_changed & frame_bit) != 0U ? k_chunk_flag_frame_end : 0U
        )) gpio_event_sampler_.commit_frame_snapshot(frame_bit);
    }
}

void TransportService::begin_new_epoch() {
    ++state_.status.capture_epoch;
    if (state_.status.capture_epoch == 0U) ++state_.status.capture_epoch;
    backend_->enter_critical();
    for (
        std::uint8_t stream = 0U;
        stream < k_transport_stream_count;
        ++stream
    ) {
        queues_[stream].reset();
        next_sequence_[stream].store(0U, std::memory_order_relaxed);
        state_.status.pending_chunks[stream] = 0U;
        next_slot_[stream] = 0U;
        next_frame_id_[stream] = 0U;
        epoch_stream_started_[stream] = false;
        outstanding_[stream].store(0U, std::memory_order_relaxed);
    }
    backend_->leave_critical();
    state_.round_robin_stream = 0U;
    state_.status.capture_active = true;
    gpio_event_sampler_.initialize_baseline(
        backend_->gpio4_levels(),
        backend_->gpio9_levels()
    );
}

void TransportService::start_epoch() {
    begin_new_epoch();
    stop_requested_.store(0U, std::memory_order_release);
    stop_signal_sent_.store(0U, std::memory_order_release);
    fault_pending_.store(0U, std::memory_order_release);
    publish_capture_state(CaptureState::STARTING);
    backend_->set_cam_stabilized(true);
}

bool TransportService::enqueue_chunk(
    std::uint8_t stream,
    std::uint8_t flags
) {
    if (fault_pending_.load(std::memory_order_acquire) != 0U) return false;
    const std::uint32_t outstanding =
        outstanding_[stream].load(std::memory_order_acquire);
    if (outstanding >= k_transport_queue_capacity) {
        source_overruns_.fetch_add(1U, std::memory_order_relaxed);
        queue_overruns_.fetch_add(1U, std::memory_order_relaxed);
        fault_pending_.store(1U, std::memory_order_release);
        stop_requested_.store(1U, std::memory_order_release);
        stop_signal_sent_.store(0U, std::memory_order_release);
        return false;
    }

    ChunkDescriptor descriptor;
    descriptor.stream_id = stream;
    descriptor.slot = next_slot_[stream];
    descriptor.frame_id = next_frame_id_[stream];
    descriptor.flags = (std::uint8_t) flags;
    descriptor.sequence = next_sequence_[stream].load(
        std::memory_order_relaxed
    );
    if (!epoch_stream_started_[stream]) {
        descriptor.flags = (std::uint8_t) (
            descriptor.flags | k_chunk_flag_capture_start
        );
    }
    descriptor.capture_epoch = state_.status.capture_epoch;
    descriptor.payload_address = (std::uintptr_t) chunk_address(
        stream,
        descriptor.slot
    );
    descriptor.queued_at_us = backend_->now_us();

    backend_->enter_critical();
    const bool pushed = queues_[stream].push(descriptor);
    backend_->leave_critical();
    if (!pushed) {
        source_overruns_.fetch_add(1U, std::memory_order_relaxed);
        queue_overruns_.fetch_add(1U, std::memory_order_relaxed);
        fault_pending_.store(1U, std::memory_order_release);
        stop_requested_.store(1U, std::memory_order_release);
        stop_signal_sent_.store(0U, std::memory_order_release);
        return false;
    }

    outstanding_[stream].fetch_add(1U, std::memory_order_release);
    next_sequence_[stream].fetch_add(1U, std::memory_order_relaxed);
    next_slot_[stream] = (std::uint8_t) (
        (next_slot_[stream] + 1U) % k_camera_chunk_count
    );
    epoch_stream_started_[stream] = true;
    if ((flags & k_chunk_flag_frame_end) != 0U) ++next_frame_id_[stream];
    if (observer_ != nullptr) observer_->on_chunk_enqueued(descriptor);
    return true;
}

void TransportService::process_worker() {
    if (
        stop_requested_.load(std::memory_order_acquire) != 0U &&
        (worker_state_ == WorkerState::CRC ||
         (worker_state_ == WorkerState::WRDMA && !wrdma_started_))
    ) {
        const bool cancelled = worker_state_ == WorkerState::CRC
            ? backend_->cancel_crc()
            : backend_->cancel_wrdma();
        if (!cancelled) {
            publish_capture_state(CaptureState::FAULT);
            state_.status.capture_active = false;
            return;
        }
        discard_worker();
        return;
    }
    if (worker_state_ == WorkerState::IDLE && !has_current_) {
        if (
            stop_requested_.load(std::memory_order_acquire) != 0U &&
            !state_.status.capture_active
        ) return;
        for (
            std::uint8_t attempt = 0U;
            attempt < k_transport_stream_count;
            ++attempt
        ) {
            const std::uint8_t stream = (std::uint8_t) (
                (state_.round_robin_stream + attempt) %
                k_transport_stream_count
            );
            if (!queues_[stream].pop(current_descriptor_)) continue;
            state_.round_robin_stream = (std::uint8_t) (
                (stream + 1U) % k_transport_stream_count
            );
            has_current_ = true;
            TransportHeader fields;
            fields.stream_id = current_descriptor_.stream_id;
            fields.capture_epoch = current_descriptor_.capture_epoch;
            fields.sequence = current_descriptor_.sequence;
            fields.payload_bytes = k_transport_chunk_bytes;
            fields.frame_id = current_descriptor_.frame_id;
            fields.frame_flags = current_descriptor_.flags;
            protocol::ProtocolCodec::build_metadata(
                current_header_,
                fields
            );
            const std::uint8_t* payload =
                (const std::uint8_t*) current_descriptor_.payload_address;
            backend_->start_crc(
                current_header_.data(),
                k_transport_metadata_bytes,
                payload,
                k_transport_chunk_bytes
            );
            worker_state_ = WorkerState::CRC;
            worker_deadline_us_ = backend_->now_us() + 1000U;
            return;
        }
        return;
    }

    const std::uint32_t now = backend_->now_us();
    if (
        (worker_state_ == WorkerState::CRC ||
         worker_state_ == WorkerState::WRDMA ||
         worker_state_ == WorkerState::WRDONE) &&
        !(worker_state_ == WorkerState::WRDMA && !wrdma_started_) &&
        deadline_expired(now, worker_deadline_us_)
    ) {
        bool cancelled = true;
        if (worker_state_ == WorkerState::CRC) {
            cancelled = backend_->cancel_crc();
        } else if (worker_state_ == WorkerState::WRDMA) {
            cancelled = backend_->cancel_wrdma();
        } else {
            cancelled = backend_->cancel_wrdone();
        }
        if (!cancelled) {
            if (worker_state_ == WorkerState::CRC) {
                ++state_.status.crc_errors;
            } else if (worker_state_ == WorkerState::WRDMA) {
                ++state_.status.dma_errors;
            } else {
                ++state_.status.spi_errors;
            }
            publish_capture_state(CaptureState::FAULT);
            state_.status.capture_active = false;
            stop_requested_.store(1U, std::memory_order_release);
            stop_signal_sent_.store(1U, std::memory_order_release);
            return;
        }
        if (worker_state_ == WorkerState::CRC) {
            ++state_.status.crc_errors;
        } else if (worker_state_ == WorkerState::WRDMA) {
            ++state_.status.dma_errors;
        } else {
            ++state_.status.spi_errors;
        }
        complete_worker(false);
        return;
    }

    if (worker_state_ == WorkerState::CRC) {
        std::uint32_t crc = 0U;
        const BackendPoll result = backend_->poll_crc(crc);
        if (result == BackendPoll::ERROR) {
            ++state_.status.crc_errors;
            if (backend_->cancel_crc()) complete_worker(false);
            else {
                publish_capture_state(CaptureState::FAULT);
                stop_requested_.store(1U, std::memory_order_release);
                stop_signal_sent_.store(0U, std::memory_order_release);
            }
        } else if (result == BackendPoll::DONE) {
            protocol::ProtocolCodec::write_le32(
                current_header_.data() + k_transport_crc_offset,
                crc
            );
            const std::uint8_t* payload = (const std::uint8_t*)
                current_descriptor_.payload_address;
            worker_state_ = WorkerState::WRDMA;
            wrdma_started_ = false;
            if (ready_is_asserted()) {
                if (!backend_->start_wrdma(
                    current_header_.data(),
                    current_header_.size(),
                    payload,
                    k_transport_chunk_bytes
                )) {
                    ++state_.status.dma_errors;
                    complete_worker(false);
                    return;
                }
                wrdma_started_ = true;
                if (observer_ != nullptr) observer_->on_record_started(
                    current_descriptor_,
                    current_header_.data(),
                    current_header_.size(),
                    payload
                );
                worker_deadline_us_ = now + 1000U;
            }
        }
        return;
    }

    if (worker_state_ == WorkerState::WRDMA) {
        if (!wrdma_started_) {
            if (!ready_is_asserted()) {
                ++state_.status.ready_low_polls;
                return;
            }
            const std::uint8_t* payload = (const std::uint8_t*)
                current_descriptor_.payload_address;
            if (!backend_->start_wrdma(
                current_header_.data(),
                current_header_.size(),
                payload,
                k_transport_chunk_bytes
            )) {
                ++state_.status.dma_errors;
                complete_worker(false);
                return;
            }
            wrdma_started_ = true;
            if (observer_ != nullptr) observer_->on_record_started(
                current_descriptor_,
                current_header_.data(),
                current_header_.size(),
                payload
            );
            worker_deadline_us_ = now + 1000U;
            return;
        }
        const BackendPoll result = backend_->poll_wrdma();
        if (result == BackendPoll::ERROR) {
            ++state_.status.dma_errors;
            if (backend_->cancel_wrdma()) complete_worker(false);
            else {
                publish_capture_state(CaptureState::FAULT);
                stop_requested_.store(1U, std::memory_order_release);
                stop_signal_sent_.store(0U, std::memory_order_release);
            }
        } else if (result == BackendPoll::DONE) {
            if (!backend_->start_wrdone()) {
                ++state_.status.spi_errors;
                complete_worker(false);
            } else {
                worker_state_ = WorkerState::WRDONE;
                wrdma_started_ = false;
                worker_deadline_us_ = now + 1000U;
            }
        }
        return;
    }

    if (worker_state_ == WorkerState::WRDONE) {
        const BackendPoll result = backend_->poll_wrdone();
        if (result == BackendPoll::ERROR) {
            ++state_.status.spi_errors;
            if (backend_->cancel_wrdone()) complete_worker(false);
            else {
                publish_capture_state(CaptureState::FAULT);
                stop_requested_.store(1U, std::memory_order_release);
                stop_signal_sent_.store(0U, std::memory_order_release);
            }
        } else if (result == BackendPoll::DONE) {
            complete_worker(true);
        }
    }
}

void TransportService::complete_worker(bool success) {
    if (has_current_) {
        const std::uint8_t stream = current_descriptor_.stream_id;
        std::uint32_t outstanding =
            outstanding_[stream].load(std::memory_order_acquire);
        while (
            outstanding != 0U &&
            !outstanding_[stream].compare_exchange_weak(
                outstanding,
                outstanding - 1U,
                std::memory_order_acq_rel,
                std::memory_order_acquire
            )
        ) {}
        state_.status.pending_chunks[stream] =
            outstanding_[stream].load(std::memory_order_acquire);
        if (success) ++state_.status.records_sent;
        if (observer_ != nullptr) observer_->on_record_complete(
            current_descriptor_,
            success,
            backend_->now_us()
        );
    }
    if (!success) {
        state_.status.capture_active = false;
        publish_capture_state(CaptureState::FAULT);
        stop_requested_.store(1U, std::memory_order_release);
        backend_->set_cam_stabilized(false);
        stop_signal_sent_.store(1U, std::memory_order_release);
        stop_deadline_us_ = backend_->now_us() + 10000U;
    }
    current_descriptor_ = ChunkDescriptor{};
    current_header_.fill(0U);
    has_current_ = false;
    worker_state_ = WorkerState::IDLE;
    wrdma_started_ = false;
}

void TransportService::discard_worker() {
    if (has_current_) {
        const std::uint8_t stream = current_descriptor_.stream_id;
        std::uint32_t outstanding =
            outstanding_[stream].load(std::memory_order_acquire);
        while (
            outstanding != 0U &&
            !outstanding_[stream].compare_exchange_weak(
                outstanding,
                outstanding - 1U,
                std::memory_order_acq_rel,
                std::memory_order_acquire
            )
        ) {}
        state_.status.pending_chunks[stream] =
            outstanding_[stream].load(std::memory_order_acquire);
        if (observer_ != nullptr) observer_->on_record_discarded(
            current_descriptor_
        );
    }
    current_descriptor_ = ChunkDescriptor{};
    current_header_.fill(0U);
    has_current_ = false;
    worker_state_ = WorkerState::IDLE;
    wrdma_started_ = false;
}

void TransportService::poll_lifecycle() {
    if (capture_state() == CaptureState::STARTING) {
        if (fault_pending_.load(std::memory_order_acquire) != 0U) return;
        if (!backend_->capture_stopped()) {
            if (fault_pending_.load(std::memory_order_acquire) != 0U) return;
            std::uint32_t expected =
                static_cast<std::uint32_t>(CaptureState::STARTING);
            if (lifecycle_state_.compare_exchange_strong(
                expected,
                static_cast<std::uint32_t>(CaptureState::RUNNING),
                std::memory_order_acq_rel,
                std::memory_order_acquire
            )) {
                state_.status.capture_state = CaptureState::RUNNING;
            }
        }
        return;
    }
    if (stop_requested_.load(std::memory_order_acquire) == 0U) return;
    if (deadline_expired(backend_->now_us(), stop_deadline_us_)) {
        ++state_.status.lifecycle_timeouts;
        publish_capture_state(CaptureState::FAULT);
        return;
    }
    if (has_current_ || worker_state_ != WorkerState::IDLE) return;
    backend_->enter_critical();
    for (std::uint8_t stream = 0U; stream < k_transport_stream_count; ++stream) {
        if (queues_[stream].size() != 0U) {
            ChunkDescriptor discarded;
            while (queues_[stream].pop(discarded)) {
                std::uint32_t outstanding =
                    outstanding_[stream].load(std::memory_order_acquire);
                while (
                    outstanding != 0U &&
                    !outstanding_[stream].compare_exchange_weak(
                        outstanding,
                        outstanding - 1U,
                        std::memory_order_acq_rel,
                        std::memory_order_acquire
                    )
                ) {}
                if (observer_ != nullptr) {
                    observer_->on_record_discarded(discarded);
                }
            }
        }
        state_.status.pending_chunks[stream] = 0U;
        outstanding_[stream].store(0U, std::memory_order_release);
    }
    backend_->leave_critical();
    if (!backend_->capture_stopped()) return;
    state_.status.capture_active = false;
    const bool faulted = capture_state() == CaptureState::FAULT;
    stop_requested_.store(0U, std::memory_order_release);
    stop_signal_sent_.store(0U, std::memory_order_release);
    gpio_event_sampler_.initialize_baseline(
        backend_->gpio4_levels(),
        backend_->gpio9_levels()
    );
    if (faulted) {
        // Keep FAULT latched after the hardware is idle.  This prevents a
        // failed STOP from producing a normal ACK; only an explicit RESTART
        // may create the next epoch.
        if (restart_after_stop_) {
            restart_after_stop_ = false;
            start_epoch();
        }
        return;
    }
    publish_capture_state(CaptureState::STOPPED);
    if (restart_after_stop_) {
        restart_after_stop_ = false;
        start_epoch();
    }
}

void TransportService::refresh_status_mirrors() {
    state_.status.source_overruns =
        source_overruns_.load(std::memory_order_acquire);
    state_.status.queue_overruns =
        queue_overruns_.load(std::memory_order_acquire);
    for (
        std::uint8_t stream = 0U;
        stream < k_transport_stream_count;
        ++stream
    ) {
        state_.status.next_sequence[stream] =
            next_sequence_[stream].load(std::memory_order_acquire);
        state_.status.pending_chunks[stream] =
            outstanding_[stream].load(std::memory_order_acquire);
    }
}

bool TransportService::ready_is_asserted() const {
    return backend_->c5_ready();
}

const std::uint8_t* TransportService::chunk_address(
    std::uint8_t stream,
    std::uint8_t chunk
) const {
    return (const std::uint8_t*) (
        k_camera_sram_base +
        (std::uint32_t) stream * k_camera_region_bytes +
        (std::uint32_t) chunk * k_transport_chunk_bytes
    );
}

}  // namespace ft::transport

extern "C" void GPIO4_isr(void) {
    if (ft::transport::g_active_instance != nullptr) {
        ft::transport::g_active_instance->on_gpio4_interrupt();
    }
}
