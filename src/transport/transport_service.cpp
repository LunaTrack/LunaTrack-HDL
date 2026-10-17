#include "transport/transport_service.hpp"

#include "assertions/assertion_handler.hpp"
#include "transport/protocol/protocol_codec.hpp"

namespace ft::transport {
namespace {

TransportService* active_service = nullptr;

bool deadline_expired(std::uint32_t now, std::uint32_t deadline) {
    return (std::int32_t) (now - deadline) >= 0;
}

class CriticalSection {
public:
    explicit CriticalSection(internal::TransportBackend& backend) : backend(backend) {
        this->backend.enter_critical();
    }
    ~CriticalSection() {
        this->backend.leave_critical();
    }
    CriticalSection(const CriticalSection&) = delete;
    CriticalSection& operator=(const CriticalSection&) = delete;

private:
    internal::TransportBackend& backend;
};

} // namespace

TransportService::TransportService() : backend(&internal::sdk_transport_backend()) {}

TransportService::TransportService(internal::TransportBackend& backend) : backend(&backend) {}

void TransportService::initialize() {
    this->status_report = TransportStatus {};
    this->next_stream_to_send = 0U;
    this->status_report.capture_state = CaptureState::STOPPED;
    this->lifecycle_state = CaptureState::STOPPED;
    this->stop_requested = false;
    this->stop_signal_sent = false;
    this->fault_pending = false;
    this->source_overruns = 0U;
    this->queue_overruns = 0U;
    this->restart_after_stop = false;
    this->start_ack_pending = false;
    this->worker_state = WorkerState::IDLE;
    for (std::uint8_t stream = 0U; stream < TRANSPORT_STREAM_COUNT; ++stream) {
        this->cursors[stream].next_sequence = 0U;
        this->cursors[stream].next_slot = 0U;
        this->cursors[stream].pending = 0U;
    }
    this->control_channel.reset(*this->backend);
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
    if (!this->stop_requested
        && (this->capture_state() == CaptureState::STARTING || this->capture_state() == CaptureState::RUNNING)
        && this->backend->ahb_overflow()) {
        CriticalSection critical(*this->backend);
        if (!this->fault_pending) {
            this->fault_pending = true;
            ++this->source_overruns;
        }
    }
    if (this->fault_pending) {
        bool abort_requested;
        {
            CriticalSection critical(*this->backend);
            abort_requested = this->fault_pending;
            this->fault_pending = false;
        }
        if (abort_requested) {
            this->request_abort();
        }
    }
    if (this->stop_requested && !this->stop_signal_sent) {
        this->send_stop_request();
    }
    this->refresh_status_mirrors();
    this->control_channel.poll(*this);
    this->poll_lifecycle();
    this->process_worker();
    this->control_channel.flush_pending(*this);
}

const TransportStatus& TransportService::status() const {
    return this->status_report;
}

bool TransportService::request_start() {
    if (this->capture_state() == CaptureState::FAULT) return false;
    if (this->capture_state() == CaptureState::RUNNING || this->capture_state() == CaptureState::STARTING) return true;
    if (this->capture_state() != CaptureState::STOPPED || this->stop_requested
        || this->worker_state != WorkerState::IDLE || this->backend->capture_status())
        return false;

    this->start_epoch();
    return true;
}

bool TransportService::request_stop() {
    if (this->capture_state() == CaptureState::STOPPED) return true;
    if (this->stop_requested) return true;

    {
        CriticalSection critical(*this->backend);
        this->stop_requested = true;
    }
    if (this->capture_state() != CaptureState::FAULT) this->publish_capture_state(CaptureState::STOPPING);
    this->send_stop_request();
    return true;
}

bool TransportService::request_restart() {
    if (this->capture_state() == CaptureState::FAULT) {
        this->restart_after_stop = true;
        {
            CriticalSection critical(*this->backend);
            this->stop_requested = true;
        }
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
    if (this->stop_requested) return;
    if (this->backend->ahb_overflow()) {
        if (!this->fault_pending) {
            this->fault_pending = true;
            ++this->source_overruns;
        }
        return;
    }

    for (std::uint8_t stream = 0U; stream < TRANSPORT_STREAM_COUNT; ++stream) {
        const std::uint8_t bit = (std::uint8_t) (1U << (stream + 1U));
        if ((changed & bit) == 0U) continue;
        this->enqueue_chunk(stream);
    }
}

void TransportService::begin_new_epoch() {
    ++this->status_report.capture_epoch;
    if (this->status_report.capture_epoch == 0U) ++this->status_report.capture_epoch;
    {
        CriticalSection critical(*this->backend);
        for (std::uint8_t stream = 0U; stream < TRANSPORT_STREAM_COUNT; ++stream) {
            this->cursors[stream].next_sequence = 0U;
            this->status_report.pending_chunks[stream] = 0U;
            this->cursors[stream].next_slot = 0U;
            this->cursors[stream].pending = 0U;
        }
    }
    this->next_stream_to_send = 0U;
    this->chunk_levels = this->backend->gpio4_levels() & GPIO4_CHUNK_MASK;
}

void TransportService::start_epoch() {
    CriticalSection critical(*this->backend);
    this->backend->clear_gpio4_interrupt(GPIO4_CHUNK_MASK);
    this->begin_new_epoch();
    this->stop_requested = false;
    this->stop_signal_sent = false;
    this->fault_pending = false;
    this->start_ack_pending = true;
    this->start_deadline_us = this->backend->now_us() + START_TIMEOUT_US;
    this->publish_capture_state(CaptureState::STARTING);
    this->backend->set_capture_ctrl(true);
}

void TransportService::send_stop_request() {
    if (this->stop_signal_sent) return;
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
    this->stop_signal_sent = true;
    this->stop_deadline_us = this->backend->now_us() + STOP_TIMEOUT_US;
}

void TransportService::request_abort() {
    this->publish_capture_state(CaptureState::FAULT);
    {
        CriticalSection critical(*this->backend);
        this->stop_requested = true;
    }
    this->send_stop_request();
}

bool TransportService::enqueue_chunk(std::uint8_t stream) {
    if (this->fault_pending) return false;
    volatile StreamCursor& cursor = this->cursors[stream];
    if (cursor.pending >= TRANSPORT_QUEUE_CAPACITY) {
        ++this->source_overruns;
        ++this->queue_overruns;
        this->fault_pending = true;
        // stop_signal_sent is main-loop only: the ISR gets here only while
        // stop_requested is false, so no stop signal has been sent yet.
        this->stop_requested = true;
        return false;
    }

    cursor.pending = (std::uint8_t) (cursor.pending + 1U);
    cursor.next_sequence = cursor.next_sequence + 1U;
    cursor.next_slot = (std::uint8_t) ((cursor.next_slot + 1U) % CAMERA_CHUNK_COUNT);
    return true;
}

void TransportService::process_worker() {
    if (this->stop_requested && (this->worker_state == WorkerState::CRC || this->worker_state == WorkerState::WAIT_READY)) {
        const bool cancelled
            = this->worker_state == WorkerState::CRC ? this->backend->cancel_crc() : this->backend->cancel_wrdma();
        if (!cancelled) {
            this->request_abort();
            return;
        }
        this->release_active_chunk();
        return;
    }
    if (this->worker_state == WorkerState::IDLE) {
        this->start_next_chunk();
        return;
    }

    const std::uint32_t now = this->backend->now_us();
    if (this->handle_stage_timeout(now)) return;

    switch (this->worker_state) {
    case WorkerState::CRC:
        this->poll_crc_stage(now);
        break;
    case WorkerState::WAIT_READY:
        this->poll_wait_ready_stage(now);
        break;
    case WorkerState::WRDMA:
        this->poll_wrdma_stage(now);
        break;
    case WorkerState::WRDONE:
        this->poll_wrdone_stage(now);
        break;
    case WorkerState::IDLE:
        break;
    }
}

void TransportService::start_next_chunk() {
    if (this->stop_requested && this->capture_state() != CaptureState::STARTING
        && this->capture_state() != CaptureState::RUNNING)
        return;
    for (std::uint8_t attempt = 0U; attempt < TRANSPORT_STREAM_COUNT; ++attempt) {
        const std::uint8_t stream = (std::uint8_t) ((this->next_stream_to_send + attempt) % TRANSPORT_STREAM_COUNT);
        std::uint32_t next_sequence;
        std::uint8_t  next_slot;
        std::uint8_t  pending;
        {
            CriticalSection critical(*this->backend);
            next_sequence = this->cursors[stream].next_sequence;
            next_slot = this->cursors[stream].next_slot;
            pending = this->cursors[stream].pending;
        }
        if (pending == 0U) continue;
        const std::uint8_t slot = (std::uint8_t) ((next_slot + CAMERA_CHUNK_COUNT - pending) % CAMERA_CHUNK_COUNT);
        this->current_descriptor.stream_id = stream;
        this->current_descriptor.capture_epoch = this->status_report.capture_epoch;
        this->current_descriptor.sequence = next_sequence - pending;
        this->current_descriptor.payload_address = (std::uintptr_t) this->chunk_address(stream, slot);
        this->next_stream_to_send = (std::uint8_t) ((stream + 1U) % TRANSPORT_STREAM_COUNT);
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
}

void TransportService::try_start_wrdma(std::uint32_t now) {
    const std::uint8_t* payload = (const std::uint8_t*) this->current_descriptor.payload_address;
    if (!this->backend->start_wrdma(
            this->current_header.data(), this->current_header.size(), payload, TRANSPORT_CHUNK_BYTES)) {
        ++this->status_report.dma_errors;
        this->fail_record();
        return;
    }
    this->worker_state = WorkerState::WRDMA;
    this->worker_deadline_us = now + WORKER_TIMEOUT_US;
}

bool TransportService::handle_stage_timeout(std::uint32_t now) {
    if (!deadline_expired(now, this->worker_deadline_us)) return false;
    bool cancelled;
    switch (this->worker_state) {
    case WorkerState::CRC:
        cancelled = this->backend->cancel_crc();
        ++this->status_report.crc_errors;
        break;
    case WorkerState::WRDMA:
        cancelled = this->backend->cancel_wrdma();
        ++this->status_report.dma_errors;
        break;
    case WorkerState::WRDONE:
        cancelled = this->backend->cancel_wrdone();
        ++this->status_report.spi_errors;
        break;
    default:
        return false;
    }
    this->fail_stage(cancelled);
    return true;
}

void TransportService::poll_crc_stage(std::uint32_t now) {
    std::uint32_t     crc = 0U;
    const BackendPoll result = this->backend->poll_crc(crc);
    if (result == BackendPoll::ERROR) {
        ++this->status_report.crc_errors;
        this->fail_stage(this->backend->cancel_crc());
    } else if (result == BackendPoll::DONE) {
        protocol::ProtocolCodec::write_le32(this->current_header.data() + TRANSPORT_CRC_OFFSET, crc);
        this->worker_state = WorkerState::WAIT_READY;
        if (this->backend->c5_ready()) this->try_start_wrdma(now);
    }
}

void TransportService::poll_wait_ready_stage(std::uint32_t now) {
    if (!this->backend->c5_ready()) {
        ++this->status_report.ready_low_polls;
        return;
    }
    this->try_start_wrdma(now);
}

void TransportService::poll_wrdma_stage(std::uint32_t now) {
    const BackendPoll result = this->backend->poll_wrdma();
    if (result == BackendPoll::ERROR) {
        ++this->status_report.dma_errors;
        this->fail_stage(this->backend->cancel_wrdma());
    } else if (result == BackendPoll::DONE) {
        if (!this->backend->start_wrdone()) {
            ++this->status_report.spi_errors;
            this->fail_record();
        } else {
            this->worker_state = WorkerState::WRDONE;
            this->worker_deadline_us = now + WORKER_TIMEOUT_US;
        }
    }
}

void TransportService::poll_wrdone_stage(std::uint32_t) {
    const BackendPoll result = this->backend->poll_wrdone();
    if (result == BackendPoll::ERROR) {
        ++this->status_report.spi_errors;
        this->fail_stage(this->backend->cancel_wrdone());
    } else if (result == BackendPoll::DONE) {
        this->finish_record();
    }
}

void TransportService::release_active_chunk() {
    this->retire_outstanding(this->current_descriptor.stream_id);
    this->current_descriptor = ChunkDescriptor {};
    this->current_header.fill(0U);
    this->worker_state = WorkerState::IDLE;
}

void TransportService::finish_record() {
    this->release_active_chunk();
    ++this->status_report.records_sent;
}

void TransportService::fail_record() {
    this->release_active_chunk();
    this->request_abort();
}

void TransportService::fail_stage(bool cancelled) {
    if (cancelled) this->fail_record();
    else this->request_abort();
}

void TransportService::retire_outstanding(std::uint8_t stream) {
    CriticalSection critical(*this->backend);
    if (this->cursors[stream].pending != 0U) {
        this->cursors[stream].pending = (std::uint8_t) (this->cursors[stream].pending - 1U);
    }
    this->status_report.pending_chunks[stream] = this->cursors[stream].pending;
}

void TransportService::poll_lifecycle() {
    if (this->capture_state() == CaptureState::STARTING) {
        if (this->fault_pending) return;
        if (this->backend->capture_status()) {
            if (this->fault_pending) return;
            this->start_ack_pending = false;
            if (this->capture_state() == CaptureState::STARTING) this->publish_capture_state(CaptureState::RUNNING);
            return;
        }
        if (deadline_expired(this->backend->now_us(), this->start_deadline_us))
            PANIC("capture start acknowledgment timeout");
        return;
    }
    if (!this->stop_requested) return;
    if (!this->stop_signal_sent) return;
    if (deadline_expired(this->backend->now_us(), this->stop_deadline_us))
        PANIC("capture stop acknowledgment timeout");
    if (this->worker_state != WorkerState::IDLE) return;
    {
        CriticalSection critical(*this->backend);
        for (std::uint8_t stream = 0U; stream < TRANSPORT_STREAM_COUNT; ++stream) {
            this->status_report.pending_chunks[stream] = 0U;
            this->cursors[stream].pending = 0U;
        }
    }
    if (this->backend->capture_status()) return;
    const bool faulted = this->capture_state() == CaptureState::FAULT;
    {
        CriticalSection critical(*this->backend);
        this->stop_requested = false;
    }
    this->stop_signal_sent = false;
    {
        CriticalSection critical(*this->backend);
        this->backend->clear_gpio4_interrupt(GPIO4_CHUNK_MASK);
        this->chunk_levels = this->backend->gpio4_levels() & GPIO4_CHUNK_MASK;
    }
    // Keep FAULT latched after the hardware is idle.  This prevents a
    // failed STOP from producing a normal ACK; only an explicit RESTART
    // may create the next epoch.
    if (!faulted) this->publish_capture_state(CaptureState::STOPPED);
    if (this->restart_after_stop) {
        this->restart_after_stop = false;
        this->start_epoch();
    }
}

void TransportService::refresh_status_mirrors() {
    this->status_report.source_overruns = this->source_overruns;
    this->status_report.queue_overruns = this->queue_overruns;
    for (std::uint8_t stream = 0U; stream < TRANSPORT_STREAM_COUNT; ++stream) {
        this->status_report.next_sequence[stream] = this->cursors[stream].next_sequence;
        this->status_report.pending_chunks[stream] = this->cursors[stream].pending;
    }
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
