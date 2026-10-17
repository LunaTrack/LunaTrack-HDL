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
    this->lifecycle = CaptureState::STOPPED;
    this->stop_requested = false;
    this->capture_ctrl_lowered = false;
    this->fault_pending = false;
    this->source_overruns = 0U;
    this->queue_overruns = 0U;
    this->restart_after_stop = false;
    this->start_ack_pending = false;
    this->send_stage = SendStage::IDLE;
    for (std::uint8_t stream = 0U; stream < TRANSPORT_STREAM_COUNT; ++stream) {
        this->stream_cursors[stream].next_sequence = 0U;
        this->stream_cursors[stream].next_slot = 0U;
        this->stream_cursors[stream].pending = 0U;
    }
    this->control_channel.reset(*this->backend);
    this->chunk_toggle_levels = 0U;
    // Bind before enabling the GPIO interrupt in the backend.  A pending
    // edge during peripheral setup must target this service, never a stale
    // instance (or a null pointer).
    active_service = this;
    this->backend->initialize();
    this->chunk_toggle_levels = this->backend->gpio4_levels() & GPIO4_CHUNK_MASK;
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
            this->enter_fault();
        }
    }
    if (this->stop_requested && !this->capture_ctrl_lowered) {
        this->lower_capture_ctrl();
    }
    this->update_status_report();
    this->control_channel.poll(*this);
    this->poll_lifecycle();
    this->poll_sender();
    this->control_channel.send_deferred_reply(*this);
}

const TransportStatus& TransportService::status() const {
    return this->status_report;
}

bool TransportService::request_start() {
    if (this->capture_state() == CaptureState::FAULT) return false;
    if (this->capture_state() == CaptureState::RUNNING || this->capture_state() == CaptureState::STARTING) return true;
    if (this->capture_state() != CaptureState::STOPPED || this->stop_requested
        || this->send_stage != SendStage::IDLE || this->backend->capture_status())
        return false;

    this->start_capture();
    return true;
}

bool TransportService::request_stop() {
    if (this->capture_state() == CaptureState::STOPPED) return true;
    if (this->stop_requested) return true;

    {
        CriticalSection critical(*this->backend);
        this->stop_requested = true;
    }
    if (this->capture_state() != CaptureState::FAULT) this->set_capture_state(CaptureState::STOPPING);
    this->lower_capture_ctrl();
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
        this->lower_capture_ctrl();
        return true;
    }
    if (this->capture_state() == CaptureState::STOPPED) {
        return this->request_start();
    }
    this->restart_after_stop = true;
    return this->request_stop();
}

void TransportService::on_chunk_interrupt() {
    this->backend->clear_gpio4_interrupt(GPIO4_CHUNK_MASK);
    const std::uint8_t levels = this->backend->gpio4_levels() & GPIO4_CHUNK_MASK;
    const std::uint8_t changed = levels ^ this->chunk_toggle_levels;
    this->chunk_toggle_levels = levels;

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
        this->accept_chunk(stream);
    }
}

void TransportService::reset_streams_for_new_epoch() {
    ++this->status_report.capture_epoch;
    if (this->status_report.capture_epoch == 0U) ++this->status_report.capture_epoch;
    {
        CriticalSection critical(*this->backend);
        for (std::uint8_t stream = 0U; stream < TRANSPORT_STREAM_COUNT; ++stream) {
            this->stream_cursors[stream].next_sequence = 0U;
            this->status_report.pending_chunks[stream] = 0U;
            this->stream_cursors[stream].next_slot = 0U;
            this->stream_cursors[stream].pending = 0U;
        }
    }
    this->next_stream_to_send = 0U;
    this->chunk_toggle_levels = this->backend->gpio4_levels() & GPIO4_CHUNK_MASK;
}

void TransportService::start_capture() {
    CriticalSection critical(*this->backend);
    this->backend->clear_gpio4_interrupt(GPIO4_CHUNK_MASK);
    this->reset_streams_for_new_epoch();
    this->stop_requested = false;
    this->capture_ctrl_lowered = false;
    this->fault_pending = false;
    this->start_ack_pending = true;
    this->start_deadline_us = this->backend->now_us() + START_TIMEOUT_US;
    this->set_capture_state(CaptureState::STARTING);
    this->backend->set_capture_ctrl(true);
}

void TransportService::lower_capture_ctrl() {
    if (this->capture_ctrl_lowered) return;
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
    this->capture_ctrl_lowered = true;
    this->stop_deadline_us = this->backend->now_us() + STOP_TIMEOUT_US;
}

void TransportService::enter_fault() {
    this->set_capture_state(CaptureState::FAULT);
    {
        CriticalSection critical(*this->backend);
        this->stop_requested = true;
    }
    this->lower_capture_ctrl();
}

bool TransportService::accept_chunk(std::uint8_t stream) {
    if (this->fault_pending) return false;
    volatile StreamCursor& cursor = this->stream_cursors[stream];
    if (cursor.pending >= TRANSPORT_QUEUE_CAPACITY) {
        ++this->source_overruns;
        ++this->queue_overruns;
        this->fault_pending = true;
        // capture_ctrl_lowered is main-loop only: the ISR gets here only while
        // stop_requested is false, so no stop signal has been sent yet.
        this->stop_requested = true;
        return false;
    }

    cursor.pending = (std::uint8_t) (cursor.pending + 1U);
    cursor.next_sequence = cursor.next_sequence + 1U;
    cursor.next_slot = (std::uint8_t) ((cursor.next_slot + 1U) % CAMERA_CHUNK_COUNT);
    return true;
}

void TransportService::poll_sender() {
    if (this->stop_requested && (this->send_stage == SendStage::CRC || this->send_stage == SendStage::WAIT_READY)) {
        const bool cancelled
            = this->send_stage == SendStage::CRC ? this->backend->cancel_crc() : this->backend->cancel_wrdma();
        if (!cancelled) {
            this->enter_fault();
            return;
        }
        this->release_active_chunk();
        return;
    }
    if (this->send_stage == SendStage::IDLE) {
        this->start_next_chunk();
        return;
    }

    const std::uint32_t now = this->backend->now_us();
    if (this->handle_stage_timeout(now)) return;

    switch (this->send_stage) {
    case SendStage::CRC:
        this->poll_crc_stage(now);
        break;
    case SendStage::WAIT_READY:
        this->poll_wait_ready_stage(now);
        break;
    case SendStage::WRDMA:
        this->poll_wrdma_stage(now);
        break;
    case SendStage::WRDONE:
        this->poll_wrdone_stage(now);
        break;
    case SendStage::IDLE:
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
            next_sequence = this->stream_cursors[stream].next_sequence;
            next_slot = this->stream_cursors[stream].next_slot;
            pending = this->stream_cursors[stream].pending;
        }
        if (pending == 0U) continue;
        const std::uint8_t slot = (std::uint8_t) ((next_slot + CAMERA_CHUNK_COUNT - pending) % CAMERA_CHUNK_COUNT);
        this->active_chunk.stream_id = stream;
        this->active_chunk.capture_epoch = this->status_report.capture_epoch;
        this->active_chunk.sequence = next_sequence - pending;
        this->active_chunk.payload_address = (std::uintptr_t) this->chunk_address(stream, slot);
        this->next_stream_to_send = (std::uint8_t) ((stream + 1U) % TRANSPORT_STREAM_COUNT);
        TransportHeader fields;
        fields.stream_id = this->active_chunk.stream_id;
        fields.capture_epoch = this->active_chunk.capture_epoch;
        fields.sequence = this->active_chunk.sequence;
        fields.payload_bytes = TRANSPORT_CHUNK_BYTES;
        protocol::ProtocolCodec::build_metadata(this->active_header, fields);
        const std::uint8_t* payload = (const std::uint8_t*) this->active_chunk.payload_address;
        this->backend->start_crc(this->active_header.data(), TRANSPORT_METADATA_BYTES, payload, TRANSPORT_CHUNK_BYTES);
        this->send_stage = SendStage::CRC;
        this->stage_deadline_us = this->backend->now_us() + WORKER_TIMEOUT_US;
        return;
    }
}

void TransportService::try_start_wrdma(std::uint32_t now) {
    const std::uint8_t* payload = (const std::uint8_t*) this->active_chunk.payload_address;
    if (!this->backend->start_wrdma(
            this->active_header.data(), this->active_header.size(), payload, TRANSPORT_CHUNK_BYTES)) {
        ++this->status_report.dma_errors;
        this->fail_record();
        return;
    }
    this->send_stage = SendStage::WRDMA;
    this->stage_deadline_us = now + WORKER_TIMEOUT_US;
}

bool TransportService::handle_stage_timeout(std::uint32_t now) {
    if (!deadline_expired(now, this->stage_deadline_us)) return false;
    bool cancelled;
    switch (this->send_stage) {
    case SendStage::CRC:
        cancelled = this->backend->cancel_crc();
        ++this->status_report.crc_errors;
        break;
    case SendStage::WRDMA:
        cancelled = this->backend->cancel_wrdma();
        ++this->status_report.dma_errors;
        break;
    case SendStage::WRDONE:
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
        protocol::ProtocolCodec::write_le32(this->active_header.data() + TRANSPORT_CRC_OFFSET, crc);
        this->send_stage = SendStage::WAIT_READY;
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
            this->send_stage = SendStage::WRDONE;
            this->stage_deadline_us = now + WORKER_TIMEOUT_US;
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
    this->retire_pending_chunk(this->active_chunk.stream_id);
    this->active_chunk = ChunkDescriptor {};
    this->active_header.fill(0U);
    this->send_stage = SendStage::IDLE;
}

void TransportService::finish_record() {
    this->release_active_chunk();
    ++this->status_report.records_sent;
}

void TransportService::fail_record() {
    this->release_active_chunk();
    this->enter_fault();
}

void TransportService::fail_stage(bool cancelled) {
    if (cancelled) this->fail_record();
    else this->enter_fault();
}

void TransportService::retire_pending_chunk(std::uint8_t stream) {
    CriticalSection critical(*this->backend);
    if (this->stream_cursors[stream].pending != 0U) {
        this->stream_cursors[stream].pending = (std::uint8_t) (this->stream_cursors[stream].pending - 1U);
    }
    this->status_report.pending_chunks[stream] = this->stream_cursors[stream].pending;
}

void TransportService::poll_lifecycle() {
    if (this->capture_state() == CaptureState::STARTING) {
        if (this->fault_pending) return;
        if (this->backend->capture_status()) {
            if (this->fault_pending) return;
            this->start_ack_pending = false;
            if (this->capture_state() == CaptureState::STARTING) this->set_capture_state(CaptureState::RUNNING);
            return;
        }
        if (deadline_expired(this->backend->now_us(), this->start_deadline_us))
            PANIC("capture start acknowledgment timeout");
        return;
    }
    if (!this->stop_requested) return;
    if (!this->capture_ctrl_lowered) return;
    if (deadline_expired(this->backend->now_us(), this->stop_deadline_us))
        PANIC("capture stop acknowledgment timeout");
    if (this->send_stage != SendStage::IDLE) return;
    {
        CriticalSection critical(*this->backend);
        for (std::uint8_t stream = 0U; stream < TRANSPORT_STREAM_COUNT; ++stream) {
            this->status_report.pending_chunks[stream] = 0U;
            this->stream_cursors[stream].pending = 0U;
        }
    }
    if (this->backend->capture_status()) return;
    const bool faulted = this->capture_state() == CaptureState::FAULT;
    {
        CriticalSection critical(*this->backend);
        this->stop_requested = false;
    }
    this->capture_ctrl_lowered = false;
    {
        CriticalSection critical(*this->backend);
        this->backend->clear_gpio4_interrupt(GPIO4_CHUNK_MASK);
        this->chunk_toggle_levels = this->backend->gpio4_levels() & GPIO4_CHUNK_MASK;
    }
    // Keep FAULT latched after the hardware is idle.  This prevents a
    // failed STOP from producing a normal ACK; only an explicit RESTART
    // may create the next epoch.
    if (!faulted) this->set_capture_state(CaptureState::STOPPED);
    if (this->restart_after_stop) {
        this->restart_after_stop = false;
        this->start_capture();
    }
}

void TransportService::update_status_report() {
    this->status_report.source_overruns = this->source_overruns;
    this->status_report.queue_overruns = this->queue_overruns;
    for (std::uint8_t stream = 0U; stream < TRANSPORT_STREAM_COUNT; ++stream) {
        this->status_report.next_sequence[stream] = this->stream_cursors[stream].next_sequence;
        this->status_report.pending_chunks[stream] = this->stream_cursors[stream].pending;
    }
}

const std::uint8_t* TransportService::chunk_address(std::uint8_t stream, std::uint8_t chunk) const {
    return (const std::uint8_t*) (CAMERA_SRAM_BASE + (std::uint32_t) stream * CAMERA_REGION_BYTES
                                  + (std::uint32_t) chunk * TRANSPORT_CHUNK_BYTES);
}

} // namespace ft::transport

extern "C" void GPIO4_isr(void) {
    if (ft::transport::active_service != nullptr) {
        ft::transport::active_service->on_chunk_interrupt();
    }
}
