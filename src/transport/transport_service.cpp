#include "transport/transport_service.hpp"

#include "assertions/assertion_handler.hpp"
#include "transport/protocol/protocol_codec.hpp"

namespace ft::transport {
namespace {

TransportService* active_service = nullptr;

bool deadline_expired(std::uint32_t now, std::uint32_t deadline) {
    return (std::int32_t) (now - deadline) >= 0;
}

} // namespace

TransportService::TransportService() : backend(&internal::sdk_transport_backend()) {}

TransportService::TransportService(internal::TransportBackend& backend) : backend(&backend) {}

void TransportService::initialize() {
    this->state = TransportState {};
    this->state.status.capture_state = CaptureState::STOPPED;
    this->lifecycle_state.store(static_cast<std::uint32_t>(CaptureState::STOPPED), std::memory_order_relaxed);
    this->stop_requested.store(0U, std::memory_order_relaxed);
    this->stop_signal_sent.store(0U, std::memory_order_relaxed);
    this->fault_pending.store(0U, std::memory_order_relaxed);
    this->source_overruns.store(0U, std::memory_order_relaxed);
    this->queue_overruns.store(0U, std::memory_order_relaxed);
    this->restart_after_stop = false;
    this->start_ack_pending = false;
    this->worker_state = WorkerState::IDLE;
    this->wrdma_started = false;
    this->has_current = false;
    this->next_slot.fill(0U);
    for (std::uint8_t stream = 0U; stream < TRANSPORT_STREAM_COUNT; ++stream) {
        this->outstanding[stream].store(0U, std::memory_order_relaxed);
        this->next_sequence[stream].store(0U, std::memory_order_relaxed);
        this->queues[stream].reset();
    }
    this->control_channel.reset();
    this->chunk_levels = 0U;
    // Bind before enabling the GPIO interrupt in the backend.  A pending
    // edge during peripheral setup must target this service, never a stale
    // instance (or a null pointer).
    active_service = this;
    this->backend->initialize();
    this->chunk_levels = this->backend->gpio4_levels() & GPIO4_CHUNK_MASK;
    this->backend->set_capture_ctrl(false);
}

void TransportService::poll() {
    if (this->stop_requested.load(std::memory_order_acquire) == 0U
        && (this->capture_state() == CaptureState::STARTING || this->capture_state() == CaptureState::RUNNING)
        && this->backend->ahb_overflow()) {
        if (this->fault_pending.exchange(1U, std::memory_order_acq_rel) == 0U)
            this->source_overruns.fetch_add(1U, std::memory_order_relaxed);
    }
    if (this->fault_pending.exchange(0U, std::memory_order_acq_rel) != 0U) {
        this->request_abort();
    }
    if (this->stop_requested.load(std::memory_order_acquire) != 0U
        && this->stop_signal_sent.load(std::memory_order_acquire) == 0U) {
        this->send_stop_request();
    }
    this->refresh_status_mirrors();
    this->control_channel.poll(*this);
    this->poll_lifecycle();
    this->process_worker();
    this->control_channel.flush_pending(*this);
}

const TransportStatus& TransportService::status() const {
    return this->state.status;
}

bool TransportService::request_start() {
    if (this->capture_state() == CaptureState::FAULT) return false;
    if (this->capture_state() == CaptureState::RUNNING || this->capture_state() == CaptureState::STARTING) return true;
    if (this->capture_state() != CaptureState::STOPPED || this->stop_requested.load(std::memory_order_acquire) != 0U
        || this->has_current || this->worker_state != WorkerState::IDLE || this->backend->capture_status())
        return false;

    this->start_epoch();
    return true;
}

bool TransportService::request_stop() {
    if (this->capture_state() == CaptureState::STOPPED) return true;
    if (this->stop_requested.load(std::memory_order_acquire) != 0U) return true;

    this->stop_requested.store(1U, std::memory_order_release);
    if (this->capture_state() != CaptureState::FAULT) this->publish_capture_state(CaptureState::STOPPING);
    this->send_stop_request();
    return true;
}

bool TransportService::request_restart() {
    if (this->capture_state() == CaptureState::FAULT) {
        this->restart_after_stop = true;
        this->stop_requested.store(1U, std::memory_order_release);
        this->stop_deadline_us = this->backend->now_us() + STOP_TIMEOUT_US;
        this->send_stop_request();
        return true;
    }
    if (this->capture_state() == CaptureState::STOPPED) {
        return this->request_start();
    }
    this->restart_after_stop = true;
    return this->request_stop();
}

void TransportService::on_gpio4_interrupt() {
    this->backend->clear_gpio4_interrupt(GPIO4_CHUNK_MASK);
    const std::uint8_t levels = this->backend->gpio4_levels() & GPIO4_CHUNK_MASK;
    const std::uint8_t changed = levels ^ this->chunk_levels;
    this->chunk_levels = levels;

    if (this->capture_state() != CaptureState::STARTING && this->capture_state() != CaptureState::RUNNING) return;
    if (this->stop_requested.load(std::memory_order_acquire) != 0U) return;
    if (this->backend->ahb_overflow()) {
        if (this->fault_pending.exchange(1U, std::memory_order_acq_rel) == 0U)
            this->source_overruns.fetch_add(1U, std::memory_order_relaxed);
        return;
    }

    for (std::uint8_t stream = 0U; stream < TRANSPORT_STREAM_COUNT; ++stream) {
        const std::uint8_t bit = (std::uint8_t) (1U << (stream + 1U));
        if ((changed & bit) == 0U) continue;
        this->enqueue_chunk(stream);
    }
}

void TransportService::begin_new_epoch() {
    ++this->state.status.capture_epoch;
    if (this->state.status.capture_epoch == 0U) ++this->state.status.capture_epoch;
    this->backend->enter_critical();
    for (std::uint8_t stream = 0U; stream < TRANSPORT_STREAM_COUNT; ++stream) {
        this->queues[stream].reset();
        this->next_sequence[stream].store(0U, std::memory_order_relaxed);
        this->state.status.pending_chunks[stream] = 0U;
        this->next_slot[stream] = 0U;
        this->outstanding[stream].store(0U, std::memory_order_relaxed);
    }
    this->backend->leave_critical();
    this->state.round_robin_stream = 0U;
    this->chunk_levels = this->backend->gpio4_levels() & GPIO4_CHUNK_MASK;
}

void TransportService::start_epoch() {
    this->backend->enter_critical();
    this->backend->clear_gpio4_interrupt(GPIO4_CHUNK_MASK);
    this->begin_new_epoch();
    this->stop_requested.store(0U, std::memory_order_release);
    this->stop_signal_sent.store(0U, std::memory_order_release);
    this->fault_pending.store(0U, std::memory_order_release);
    this->start_ack_pending = true;
    this->start_deadline_us = this->backend->now_us() + START_TIMEOUT_US;
    this->publish_capture_state(CaptureState::STARTING);
    this->backend->set_capture_ctrl(true);
    this->backend->leave_critical();
}

void TransportService::send_stop_request() {
    if (this->stop_signal_sent.load(std::memory_order_acquire) != 0U) return;
    // Finish the pending HIGH acknowledgment before issuing the LOW request.
    // The start deadline bounds this wait; the request is retried on later polls.
    if (this->start_ack_pending) {
        if (!this->backend->capture_status()) {
            if (deadline_expired(this->backend->now_us(), this->start_deadline_us))
                PANIC("capture start acknowledgment timeout");
            return;
        }
        this->start_ack_pending = false;
    }
    this->backend->set_capture_ctrl(false);
    this->stop_signal_sent.store(1U, std::memory_order_release);
    this->stop_deadline_us = this->backend->now_us() + STOP_TIMEOUT_US;
}

void TransportService::request_abort() {
    this->publish_capture_state(CaptureState::FAULT);
    this->stop_requested.store(1U, std::memory_order_release);
    this->send_stop_request();
}

bool TransportService::enqueue_chunk(std::uint8_t stream) {
    if (this->fault_pending.load(std::memory_order_acquire) != 0U) return false;
    const std::uint32_t pending_count = this->outstanding[stream].load(std::memory_order_acquire);
    if (pending_count >= TRANSPORT_QUEUE_CAPACITY) {
        this->source_overruns.fetch_add(1U, std::memory_order_relaxed);
        this->queue_overruns.fetch_add(1U, std::memory_order_relaxed);
        this->fault_pending.store(1U, std::memory_order_release);
        this->stop_requested.store(1U, std::memory_order_release);
        this->stop_signal_sent.store(0U, std::memory_order_release);
        return false;
    }

    ChunkDescriptor descriptor;
    descriptor.stream_id = stream;
    descriptor.slot = this->next_slot[stream];
    descriptor.sequence = this->next_sequence[stream].load(std::memory_order_relaxed);
    descriptor.capture_epoch = this->state.status.capture_epoch;
    descriptor.payload_address = (std::uintptr_t) this->chunk_address(stream, descriptor.slot);

    this->backend->enter_critical();
    const bool pushed = this->queues[stream].push(descriptor);
    this->backend->leave_critical();
    if (!pushed) {
        this->source_overruns.fetch_add(1U, std::memory_order_relaxed);
        this->queue_overruns.fetch_add(1U, std::memory_order_relaxed);
        this->fault_pending.store(1U, std::memory_order_release);
        this->stop_requested.store(1U, std::memory_order_release);
        this->stop_signal_sent.store(0U, std::memory_order_release);
        return false;
    }

    this->outstanding[stream].fetch_add(1U, std::memory_order_release);
    this->next_sequence[stream].fetch_add(1U, std::memory_order_relaxed);
    this->next_slot[stream] = (std::uint8_t) ((this->next_slot[stream] + 1U) % CAMERA_CHUNK_COUNT);
    return true;
}

void TransportService::process_worker() {
    if (this->stop_requested.load(std::memory_order_acquire) != 0U
        && (this->worker_state == WorkerState::CRC || (this->worker_state == WorkerState::WRDMA && !this->wrdma_started))) {
        const bool cancelled
            = this->worker_state == WorkerState::CRC ? this->backend->cancel_crc() : this->backend->cancel_wrdma();
        if (!cancelled) {
            this->request_abort();
            return;
        }
        this->discard_worker();
        return;
    }
    if (this->worker_state == WorkerState::IDLE && !this->has_current) {
        if (this->stop_requested.load(std::memory_order_acquire) != 0U && this->capture_state() != CaptureState::STARTING
            && this->capture_state() != CaptureState::RUNNING)
            return;
        for (std::uint8_t attempt = 0U; attempt < TRANSPORT_STREAM_COUNT; ++attempt) {
            const std::uint8_t stream = (std::uint8_t) ((this->state.round_robin_stream + attempt) % TRANSPORT_STREAM_COUNT);
            if (!this->queues[stream].pop(this->current_descriptor)) continue;
            this->state.round_robin_stream = (std::uint8_t) ((stream + 1U) % TRANSPORT_STREAM_COUNT);
            this->has_current = true;
            TransportHeader fields;
            fields.stream_id = this->current_descriptor.stream_id;
            fields.capture_epoch = this->current_descriptor.capture_epoch;
            fields.sequence = this->current_descriptor.sequence;
            fields.payload_bytes = TRANSPORT_CHUNK_BYTES;
            protocol::ProtocolCodec::build_metadata(this->current_header, fields);
            const std::uint8_t* payload = (const std::uint8_t*) this->current_descriptor.payload_address;
            this->backend->start_crc(this->current_header.data(), TRANSPORT_METADATA_BYTES, payload, TRANSPORT_CHUNK_BYTES);
            this->worker_state = WorkerState::CRC;
            this->worker_deadline_us = this->backend->now_us() + WORKER_TIMEOUT_US;
            return;
        }
        return;
    }

    const std::uint32_t now = this->backend->now_us();
    if ((this->worker_state == WorkerState::CRC || this->worker_state == WorkerState::WRDMA
         || this->worker_state == WorkerState::WRDONE)
        && !(this->worker_state == WorkerState::WRDMA && !this->wrdma_started)
        && deadline_expired(now, this->worker_deadline_us)) {
        bool           cancelled = false;
        std::uint32_t* error_counter = nullptr;
        if (this->worker_state == WorkerState::CRC) {
            cancelled = this->backend->cancel_crc();
            error_counter = &this->state.status.crc_errors;
        } else if (this->worker_state == WorkerState::WRDMA) {
            cancelled = this->backend->cancel_wrdma();
            error_counter = &this->state.status.dma_errors;
        } else {
            cancelled = this->backend->cancel_wrdone();
            error_counter = &this->state.status.spi_errors;
        }
        ++*error_counter;
        if (!cancelled) {
            this->request_abort();
            return;
        }
        this->complete_worker(false);
        return;
    }

    if (this->worker_state == WorkerState::CRC) {
        std::uint32_t     crc = 0U;
        const BackendPoll result = this->backend->poll_crc(crc);
        if (result == BackendPoll::ERROR) {
            ++this->state.status.crc_errors;
            if (this->backend->cancel_crc()) this->complete_worker(false);
            else {
                this->request_abort();
            }
        } else if (result == BackendPoll::DONE) {
            protocol::ProtocolCodec::write_le32(this->current_header.data() + TRANSPORT_CRC_OFFSET, crc);
            const std::uint8_t* payload = (const std::uint8_t*) this->current_descriptor.payload_address;
            this->worker_state = WorkerState::WRDMA;
            this->wrdma_started = false;
            if (this->ready_is_asserted()) {
                if (!this->backend->start_wrdma(
                        this->current_header.data(), this->current_header.size(), payload, TRANSPORT_CHUNK_BYTES)) {
                    ++this->state.status.dma_errors;
                    this->complete_worker(false);
                    return;
                }
                this->wrdma_started = true;
                this->worker_deadline_us = now + WORKER_TIMEOUT_US;
            }
        }
        return;
    }

    if (this->worker_state == WorkerState::WRDMA) {
        if (!this->wrdma_started) {
            if (!this->ready_is_asserted()) {
                ++this->state.status.ready_low_polls;
                return;
            }
            const std::uint8_t* payload = (const std::uint8_t*) this->current_descriptor.payload_address;
            if (!this->backend->start_wrdma(
                    this->current_header.data(), this->current_header.size(), payload, TRANSPORT_CHUNK_BYTES)) {
                ++this->state.status.dma_errors;
                this->complete_worker(false);
                return;
            }
            this->wrdma_started = true;
            this->worker_deadline_us = now + WORKER_TIMEOUT_US;
            return;
        }
        const BackendPoll result = this->backend->poll_wrdma();
        if (result == BackendPoll::ERROR) {
            ++this->state.status.dma_errors;
            if (this->backend->cancel_wrdma()) this->complete_worker(false);
            else {
                this->request_abort();
            }
        } else if (result == BackendPoll::DONE) {
            if (!this->backend->start_wrdone()) {
                ++this->state.status.spi_errors;
                this->complete_worker(false);
            } else {
                this->worker_state = WorkerState::WRDONE;
                this->wrdma_started = false;
                this->worker_deadline_us = now + WORKER_TIMEOUT_US;
            }
        }
        return;
    }

    if (this->worker_state == WorkerState::WRDONE) {
        const BackendPoll result = this->backend->poll_wrdone();
        if (result == BackendPoll::ERROR) {
            ++this->state.status.spi_errors;
            if (this->backend->cancel_wrdone()) this->complete_worker(false);
            else {
                this->request_abort();
            }
        } else if (result == BackendPoll::DONE) {
            this->complete_worker(true);
        }
    }
}

void TransportService::complete_worker(bool success) {
    if (this->has_current) {
        this->retire_outstanding(this->current_descriptor.stream_id);
        if (success) ++this->state.status.records_sent;
    }
    if (!success) this->request_abort();
    this->current_descriptor = ChunkDescriptor {};
    this->current_header.fill(0U);
    this->has_current = false;
    this->worker_state = WorkerState::IDLE;
    this->wrdma_started = false;
}

void TransportService::discard_worker() {
    if (this->has_current) this->retire_outstanding(this->current_descriptor.stream_id);
    this->current_descriptor = ChunkDescriptor {};
    this->current_header.fill(0U);
    this->has_current = false;
    this->worker_state = WorkerState::IDLE;
    this->wrdma_started = false;
}

void TransportService::retire_outstanding(std::uint8_t stream) {
    // Only the service context decrements; the ISR only increments, so a
    // non-zero load cannot reach zero concurrently before this fetch_sub.
    if (this->outstanding[stream].load(std::memory_order_acquire) != 0U) {
        this->outstanding[stream].fetch_sub(1U, std::memory_order_acq_rel);
    }
    this->state.status.pending_chunks[stream] = this->outstanding[stream].load(std::memory_order_acquire);
}

void TransportService::poll_lifecycle() {
    if (this->capture_state() == CaptureState::STARTING) {
        if (this->fault_pending.load(std::memory_order_acquire) != 0U) return;
        if (this->backend->capture_status()) {
            if (this->fault_pending.load(std::memory_order_acquire) != 0U) return;
            this->start_ack_pending = false;
            std::uint32_t expected = static_cast<std::uint32_t>(CaptureState::STARTING);
            if (this->lifecycle_state.compare_exchange_strong(expected,
                                                              static_cast<std::uint32_t>(CaptureState::RUNNING),
                                                              std::memory_order_acq_rel,
                                                              std::memory_order_acquire)) {
                this->state.status.capture_state = CaptureState::RUNNING;
            }
            return;
        }
        if (deadline_expired(this->backend->now_us(), this->start_deadline_us))
            PANIC("capture start acknowledgment timeout");
        return;
    }
    if (this->stop_requested.load(std::memory_order_acquire) == 0U) return;
    if (this->stop_signal_sent.load(std::memory_order_acquire) == 0U) return;
    if (deadline_expired(this->backend->now_us(), this->stop_deadline_us))
        PANIC("capture stop acknowledgment timeout");
    if (this->has_current || this->worker_state != WorkerState::IDLE) return;
    this->backend->enter_critical();
    for (std::uint8_t stream = 0U; stream < TRANSPORT_STREAM_COUNT; ++stream) {
        ChunkDescriptor discarded;
        while (this->queues[stream].pop(discarded)) {
        }
        this->state.status.pending_chunks[stream] = 0U;
        this->outstanding[stream].store(0U, std::memory_order_release);
    }
    this->backend->leave_critical();
    if (this->backend->capture_status()) return;
    const bool faulted = this->capture_state() == CaptureState::FAULT;
    this->stop_requested.store(0U, std::memory_order_release);
    this->stop_signal_sent.store(0U, std::memory_order_release);
    this->backend->enter_critical();
    this->backend->clear_gpio4_interrupt(GPIO4_CHUNK_MASK);
    this->chunk_levels = this->backend->gpio4_levels() & GPIO4_CHUNK_MASK;
    this->backend->leave_critical();
    if (faulted) {
        // Keep FAULT latched after the hardware is idle.  This prevents a
        // failed STOP from producing a normal ACK; only an explicit RESTART
        // may create the next epoch.
        if (this->restart_after_stop) {
            this->restart_after_stop = false;
            this->start_epoch();
        }
        return;
    }
    this->publish_capture_state(CaptureState::STOPPED);
    if (this->restart_after_stop) {
        this->restart_after_stop = false;
        this->start_epoch();
    }
}

void TransportService::refresh_status_mirrors() {
    this->state.status.source_overruns = this->source_overruns.load(std::memory_order_acquire);
    this->state.status.queue_overruns = this->queue_overruns.load(std::memory_order_acquire);
    for (std::uint8_t stream = 0U; stream < TRANSPORT_STREAM_COUNT; ++stream) {
        this->state.status.next_sequence[stream] = this->next_sequence[stream].load(std::memory_order_acquire);
        this->state.status.pending_chunks[stream] = this->outstanding[stream].load(std::memory_order_acquire);
    }
}

bool TransportService::ready_is_asserted() const {
    return this->backend->c5_ready();
}

const std::uint8_t* TransportService::chunk_address(std::uint8_t stream, std::uint8_t chunk) const {
    return (const std::uint8_t*) (CAMERA_SRAM_BASE + (std::uint32_t) stream * CAMERA_REGION_BYTES
                                  + (std::uint32_t) chunk * TRANSPORT_CHUNK_BYTES);
}

} // namespace ft::transport

extern "C" void GPIO4_isr(void) {
    if (ft::transport::active_service != nullptr) {
        ft::transport::active_service->on_gpio4_interrupt();
    }
}
