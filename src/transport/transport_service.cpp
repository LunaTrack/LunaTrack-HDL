#include "transport/transport_service.hpp"

#include "log/log_ring.hpp"

#include "transport/protocol/protocol_codec.hpp"

namespace ft::transport {
namespace {

// The service bound to the GPIO4 interrupt. GPIO4_isr forwards to it, and it is
// null until initialize() has run.
TransportService* active_service = nullptr;

// Returns true once `now` has reached or passed `deadline`. The unsigned difference
// is reinterpreted as signed, so the comparison stays correct across the 32-bit
// microsecond counter wrap, provided the two times are less than 2^31 us apart.
bool deadline_expired(std::uint32_t now, std::uint32_t deadline) {
    return (std::int32_t) (now - deadline) >= 0;
}

// RAII guard that masks interrupts through the backend for its lifetime. Main-loop
// code uses it around every write of an ISR-shared field and around reads that must
// see several fields consistently, so the ISR cannot interleave with them. Guards
// may be nested.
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
    // Start from a clean STOPPED status with no stream selected for sending.
    this->status_report = TransportStatus {};
    this->next_stream_to_send = 0U;
    this->status_report.capture_state = CaptureState::STOPPED;
    this->lifecycle = CaptureState::STOPPED;

    // Clear the ISR-shared flags and overrun counters. The GPIO4 interrupt is not
    // enabled yet, so plain stores are safe here without a CriticalSection.
    this->stop_requested = false;
    this->capture_ctrl_lowered = false;
    this->fault_pending = false;
    this->pending_fault = CaptureFault::NONE;
    this->source_overruns = 0U;
    this->queue_overruns = 0U;

    // No restart is pending, no start acknowledgment is outstanding, and no record is in flight.
    this->restart_after_stop = false;
    this->start_ack_pending = false;
    this->send_stage = SendStage::IDLE;

    // Every camera stream starts at sequence 0, slot 0, with no chunks owned by the MCU.
    for (std::uint8_t stream = 0U; stream < TRANSPORT_STREAM_COUNT; ++stream) {
        this->stream_cursors[stream].next_sequence = 0U;
        this->stream_cursors[stream].next_slot = 0U;
        this->stream_cursors[stream].pending = 0U;
    }

    // Reset the control channel to idle. Toggle levels are cleared here and resampled
    // below, once the backend is initialized.
    this->control_channel.reset(*this->backend);
    this->chunk_toggle_levels = 0U;

    // Bind before enabling the GPIO interrupt in the backend.  A pending
    // edge during peripheral setup must target this service, never a stale
    // instance (or a null pointer).
    active_service = this;
    this->backend->initialize();
    this->control_channel.start_line();

    // Sample the chunk-toggle pins after backend setup so the first interrupt reacts
    // only to real edges. CAPTURE_CTRL stays LOW until a START request arrives.
    this->chunk_toggle_levels = this->backend->gpio4_levels() & GPIO4_CHUNK_MASK;
    this->backend->set_capture_ctrl(false);
}

// Main-loop step, in this order:
//   1. Fault detection. An AHB FIFO overflow while capturing latches a source overrun,
//      and a latched fault (from the ISR or from this poll) enters FAULT.
//   2. Pending stop. Lowers CAPTURE_CTRL when a stop was requested and not yet acted on.
//   3. Status refresh. Copies the ISR-shared counters and cursors into status_report.
//   4. Control commands. Dispatches requests from the control channel, which may call
//      request_start(), request_stop(), or request_restart().
//   5. Lifecycle. Completes START and STOP handshakes and the restart that follows them.
//   6. Sender. Advances the current record one stage, or starts the next chunk.
//   7. Deferred replies. Sends any control reply that was held until the state settled.
void TransportService::poll() {
    // Source overrun: an AHB FIFO overflow during an active capture latches a fault.
    if (!this->stop_requested
        && (this->capture_state() == CaptureState::STARTING || this->capture_state() == CaptureState::RUNNING)
        && this->backend->ahb_overflow()) {
        CriticalSection critical(*this->backend);
        if (!this->fault_pending) {
            this->latch_fault(CaptureFault::AHB_OVERFLOW);
            ++this->source_overruns;
        }
    }

    // Consume a latched fault. It is cleared under the critical section and the
    // transition to FAULT happens outside it.
    if (this->fault_pending) {
        bool         abort_requested;
        CaptureFault cause;
        {
            CriticalSection critical(*this->backend);
            abort_requested = this->fault_pending;
            cause = this->pending_fault;
            this->fault_pending = false;
        }
        if (abort_requested) {
            this->enter_fault(cause);
        }
    }

    // A stop that was requested but has not yet lowered CAPTURE_CTRL is acted on here.
    if (this->stop_requested && !this->capture_ctrl_lowered) {
        this->lower_capture_ctrl();
    }

    this->update_status_report();
    this->control_channel.poll(*this);
    this->poll_lifecycle();
    this->poll_sender();
    this->control_channel.send_pending(*this);
}

const TransportStatus& TransportService::status() const {
    return this->status_report;
}

bool TransportService::request_start() {
    // FAULT is latched, so only RESTART can leave it.
    if (this->capture_state() == CaptureState::FAULT) return false;

    // Already starting or running. The request is satisfied.
    if (this->capture_state() == CaptureState::RUNNING || this->capture_state() == CaptureState::STARTING) return true;

    // Refuse unless the service is fully STOPPED, no stop or record is still draining,
    // and the FPGA is not still reporting an active capture. With every camera masked
    // the epoch runs without records until one joins.
    if (this->capture_state() != CaptureState::STOPPED || this->stop_requested || this->send_stage != SendStage::IDLE
        || this->backend->capture_status())
        return false;

    this->start_capture();
    return true;
}

void TransportService::set_camera_mask(std::uint8_t mask) {
    const std::uint8_t joining = (std::uint8_t) ((unsigned) this->masked_cameras & ~(unsigned) mask);

    this->masked_cameras = (std::uint8_t) (mask & ALL_CAMERAS);
    this->joining_cameras = (std::uint8_t) (((unsigned) this->joining_cameras | joining) & ~(unsigned) mask);

    // A camera that joins gets its full limit from now, and only chunks completed
    // from now on count.
    for (std::uint8_t stream = 0U; stream < TRANSPORT_STREAM_COUNT; ++stream) {
        if ((joining & (1U << stream)) == 0U) continue;
        this->stream_watch[stream].sequence = this->stream_cursors[stream].next_sequence;
        this->stream_watch[stream].progress_us = this->backend->now_us();
    }

    this->backend->set_camera_mask(this->masked_cameras);
}

void TransportService::set_silence_limit(std::size_t camera, std::uint32_t limit_us) {
    this->stream_watch[camera].limit_us = limit_us > START_TIMEOUT_US ? limit_us : START_TIMEOUT_US;
}

std::uint32_t TransportService::start_limit_us() const {
    std::uint32_t limit = START_TIMEOUT_US;

    for (std::uint8_t stream = 0U; stream < TRANSPORT_STREAM_COUNT; ++stream) {
        if ((this->masked_cameras & (1U << stream)) != 0U) continue;
        if (this->stream_watch[stream].limit_us > limit) limit = this->stream_watch[stream].limit_us;
    }
    return limit;
}

void TransportService::leave_out(std::uint8_t silent) {
    this->set_camera_mask((std::uint8_t) (this->masked_cameras | silent));
    this->silent_cameras = (std::uint8_t) (this->silent_cameras | silent);
}

void TransportService::watch_cameras() {
    const std::uint32_t now = this->backend->now_us();
    std::uint8_t        silent = 0U;

    for (std::uint8_t stream = 0U; stream < TRANSPORT_STREAM_COUNT; ++stream) {
        const std::uint8_t bit = (std::uint8_t) (1U << stream);
        if ((this->masked_cameras & bit) != 0U) continue;

        StreamWatch&        watch = this->stream_watch[stream];
        const std::uint32_t sequence = this->stream_cursors[stream].next_sequence;
        if (sequence != watch.sequence) {
            watch.sequence = sequence;
            watch.progress_us = now;
            this->resumed_cameras = (std::uint8_t) (this->resumed_cameras | ((unsigned) this->joining_cameras & bit));
            this->joining_cameras = (std::uint8_t) (this->joining_cameras & ~(unsigned) bit);
            continue;
        }
        if (now - watch.progress_us > watch.limit_us) silent = (std::uint8_t) (silent | bit);
    }

    if (silent != 0U) this->leave_out(silent);
}

bool TransportService::request_stop() {
    // Already stopped, or a stop is already in progress.
    if (this->capture_state() == CaptureState::STOPPED) return true;
    if (this->stop_requested) return true;

    {
        CriticalSection critical(*this->backend);
        this->stop_requested = true;
    }

    // A FAULT stays latched rather than becoming STOPPING.
    if (this->capture_state() != CaptureState::FAULT) this->set_capture_state(CaptureState::STOPPING);
    this->lower_capture_ctrl();
    return true;
}

bool TransportService::request_restart() {
    if (this->capture_state() == CaptureState::FAULT) {
        // A faulted epoch is stopped first. The restart runs once the hardware is idle.
        this->restart_after_stop = true;
        {
            CriticalSection critical(*this->backend);
            this->stop_requested = true;
        }
        this->stop_deadline_us = this->backend->now_us() + STOP_TIMEOUT_US;
        this->lower_capture_ctrl();
        return true;
    }

    // Stopped: a restart is simply a start.
    if (this->capture_state() == CaptureState::STOPPED) {
        return this->request_start();
    }

    // Otherwise stop the running epoch, then restart it when the stop completes.
    this->restart_after_stop = true;
    return this->request_stop();
}

void TransportService::on_chunk_interrupt() {
    // Acknowledge the GPIO4 chunk bits and sample the toggle levels. Only a change
    // relative to the previous level is a completed chunk.
    this->backend->clear_gpio4_interrupt(GPIO4_CHUNK_MASK);
    const std::uint8_t levels = this->backend->gpio4_levels() & GPIO4_CHUNK_MASK;
    const std::uint8_t changed = levels ^ this->chunk_toggle_levels;
    this->chunk_toggle_levels = levels;

    // Chunks are accepted only while capturing and not stopping or faulted.
    if (this->capture_state() != CaptureState::STARTING && this->capture_state() != CaptureState::RUNNING) return;
    if (this->stop_requested) return;

    // A FIFO overflow means chunk data is no longer trustworthy, so the epoch faults
    // instead of accepting this chunk.
    if (this->backend->ahb_overflow()) {
        if (!this->fault_pending) {
            this->latch_fault(CaptureFault::AHB_OVERFLOW);
            ++this->source_overruns;
        }
        return;
    }

    // Each stream owns one toggle bit, starting at GPIO4 bit 1. Accept a chunk for
    // every stream whose bit changed.
    for (std::uint8_t stream = 0U; stream < TRANSPORT_STREAM_COUNT; ++stream) {
        const std::uint8_t bit = (std::uint8_t) (1U << (stream + 1U));
        if ((changed & bit) == 0U) continue;
        this->accept_chunk(stream);
    }
}

void TransportService::reset_streams_for_new_epoch() {
    // Advance the epoch. Zero is reserved for "uninitialized", so skip it on wrap.
    ++this->status_report.capture_epoch;
    if (this->status_report.capture_epoch == 0U) ++this->status_report.capture_epoch;

    // Clear every stream's cursor and owned count. The ISR may be advancing them, so
    // this runs under a CriticalSection.
    {
        CriticalSection critical(*this->backend);
        for (std::uint8_t stream = 0U; stream < TRANSPORT_STREAM_COUNT; ++stream) {
            this->stream_cursors[stream].next_sequence = 0U;
            this->status_report.pending_chunks[stream] = 0U;
            this->stream_cursors[stream].next_slot = 0U;
            this->stream_cursors[stream].pending = 0U;
        }
    }

    // Every camera has its silence limit from here to deliver its first chunk.
    for (StreamWatch& watch : this->stream_watch) {
        watch.sequence = 0U;
        watch.progress_us = this->backend->now_us();
    }

    // Reset the sender's round-robin position and resample the toggle baseline so
    // the first interrupt of the new epoch reacts only to real edges.
    this->next_stream_to_send = 0U;
    this->chunk_toggle_levels = this->backend->gpio4_levels() & GPIO4_CHUNK_MASK;
}

void TransportService::start_capture() {
    // Set up the new epoch with interrupts masked, so no chunk from the previous
    // epoch can be accepted into the new one.
    CriticalSection critical(*this->backend);

    // Discard any chunk toggle left pending from before this start.
    this->backend->clear_gpio4_interrupt(GPIO4_CHUNK_MASK);
    this->reset_streams_for_new_epoch();

    // Clear the stop and fault state and arm the START acknowledgment timeout.
    this->stop_requested = false;
    this->capture_ctrl_lowered = false;
    this->fault_pending = false;
    this->pending_fault = CaptureFault::NONE;
    this->status_report.fault = CaptureFault::NONE;
    this->start_ack_pending = true;
    this->start_deadline_us = this->backend->now_us() + this->start_limit_us();

    // Raise CAPTURE_CTRL. The FPGA acknowledges through capture_status, which
    // poll_lifecycle() watches for while STARTING.
    this->set_capture_state(CaptureState::STARTING);
    this->backend->set_capture_ctrl(true);
}

void TransportService::lower_capture_ctrl() {
    if (this->capture_ctrl_lowered) return;

    // Finish the pending HIGH acknowledgment before issuing the LOW request.
    // The start deadline bounds this wait; the request is retried on later polls.
    // Past the deadline the acknowledgment will not come (a camera without PCLK
    // never arms), and the FPGA takes the LOW request without it.
    if (this->start_ack_pending) {
        if (!this->backend->capture_status() && !deadline_expired(this->backend->now_us(), this->start_deadline_us)) return;
        this->start_ack_pending = false;
    }

    // Drop CAPTURE_CTRL and start the STOP timeout. Completion is seen in poll_lifecycle().
    this->backend->set_capture_ctrl(false);
    this->capture_ctrl_lowered = true;
    this->stop_deadline_us = this->backend->now_us() + STOP_TIMEOUT_US;
}

void TransportService::latch_fault(CaptureFault cause) {
    this->fault_pending = true;
    this->pending_fault = cause;
}

void TransportService::enter_fault(CaptureFault cause) {
    // Keep the first cause of the epoch; later faults are consequences of it.
    if (this->status_report.fault == CaptureFault::NONE) this->status_report.fault = cause;
    this->set_capture_state(CaptureState::FAULT);

    // Mark the epoch for a stop so that new chunks are refused while it drains.
    {
        CriticalSection critical(*this->backend);
        this->stop_requested = true;
    }
    this->lower_capture_ctrl();
}

bool TransportService::accept_chunk(std::uint8_t stream) {
    // Once a fault is latched, no further chunks are accepted for this epoch.
    if (this->fault_pending) return false;
    volatile StreamCursor& cursor = this->stream_cursors[stream];

    // All 14 usable slots are owned by the MCU. A 15th chunk would reuse a slot the
    // sender still holds, so the epoch faults.
    if (cursor.pending >= TRANSPORT_QUEUE_CAPACITY) {
        ++this->source_overruns;
        ++this->queue_overruns;
        this->latch_fault(CaptureFault::QUEUE_OVERRUN);

        // capture_ctrl_lowered is main-loop only: the ISR gets here only while
        // stop_requested is false, so no stop signal has been sent yet.
        this->stop_requested = true;
        return false;
    }

    // Take ownership of the completed chunk and advance the cursor to the next one.
    cursor.pending = (std::uint8_t) (cursor.pending + 1U);
    cursor.next_sequence = cursor.next_sequence + 1U;
    cursor.next_slot = (std::uint8_t) ((cursor.next_slot + 1U) % CAMERA_CHUNK_COUNT);
    return true;
}

void TransportService::poll_sender() {
    // A stop while the CRC or the READY wait is in progress: cancel the hardware
    // first. The chunk is released only once cancel succeeds.
    if (this->stop_requested && (this->send_stage == SendStage::CRC || this->send_stage == SendStage::WAIT_READY)) {
        const bool crc_stage = this->send_stage == SendStage::CRC;
        const bool cancelled = crc_stage ? this->backend->cancel_crc() : this->backend->cancel_wrdma();
        if (!cancelled) {
            // The hardware did not go idle, so its memory is still in use. Fault the
            // epoch and keep the chunk owned.
            this->enter_fault(crc_stage ? CaptureFault::CRC_ERROR : CaptureFault::DMA_ERROR);
            return;
        }
        this->release_active_chunk();
        return;
    }

    // No record in flight: try to start the next one.
    if (this->send_stage == SendStage::IDLE) {
        this->start_next_chunk();
        return;
    }

    // A record is in flight. Advance it first, and enforce the stage deadline only
    // when the hardware is still busy: after a main-loop stall longer than the
    // deadline (a blocking log line, for example), a stage that finished during
    // the stall must complete rather than count as a timeout and fault the epoch.
    // A stage with several DMA steps can still be busy after such a stall, when
    // this poll started its next step (the CRC payload after the metadata), so a
    // poll gap longer than the deadline restarts the deadline instead. A real
    // hang still times out once the loop polls regularly again.
    const std::uint32_t now = this->backend->now_us();
    bool                busy = false;

    switch (this->send_stage) {
    case SendStage::CRC:
        busy = this->poll_crc_stage(now);
        break;
    case SendStage::WAIT_READY:
        busy = this->poll_wait_ready_stage(now);
        break;
    case SendStage::WRDMA:
        busy = this->poll_wrdma_stage(now);
        break;
    case SendStage::WRDONE:
        busy = this->poll_wrdone_stage(now);
        break;
    case SendStage::IDLE:
        break;
    }

    if (busy) {
        if (now - this->last_sender_poll_us > WORKER_TIMEOUT_US) this->stage_deadline_us = now + WORKER_TIMEOUT_US;
        else this->handle_stage_timeout(now);
    }

    this->last_sender_poll_us = now;
}

void TransportService::start_next_chunk() {
    // Do not begin a record once a stop is in effect, unless the lifecycle still runs.
    if (this->stop_requested && this->capture_state() != CaptureState::STARTING && this->capture_state() != CaptureState::RUNNING)
        return;

    // Round-robin over the streams, starting after the one sent last. The first
    // stream with an owned chunk wins.
    for (std::uint8_t attempt = 0U; attempt < TRANSPORT_STREAM_COUNT; ++attempt) {
        const std::uint8_t stream = (std::uint8_t) ((this->next_stream_to_send + attempt) % TRANSPORT_STREAM_COUNT);

        // Snapshot the cursor atomically. The ISR may advance it between reads.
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

        // The oldest owned chunk is `pending` chunks behind the next one to complete.
        // Its slot is `pending` slots behind next_slot, wrapped modulo the ring size.
        const std::uint8_t slot = (std::uint8_t) ((next_slot + CAMERA_CHUNK_COUNT - pending) % CAMERA_CHUNK_COUNT);
        this->active_chunk.stream_id = stream;
        this->active_chunk.capture_epoch = this->status_report.capture_epoch;
        this->active_chunk.sequence = next_sequence - pending;
        this->active_chunk.payload = this->chunk_address(stream, slot);
        this->next_stream_to_send = (std::uint8_t) ((stream + 1U) % TRANSPORT_STREAM_COUNT);

        // Build the metadata (magic through payload length) and start the CRC over it
        // and the payload. The CRC is written into the header later.
        TransportHeader fields;
        fields.stream_id = this->active_chunk.stream_id;
        fields.capture_epoch = this->active_chunk.capture_epoch;
        fields.sequence = this->active_chunk.sequence;
        fields.payload_bytes = TRANSPORT_CHUNK_BYTES;
        protocol::ProtocolCodec::build_metadata(this->active_header, fields);
        this->backend->start_crc(this->active_header.data(),
                                 TRANSPORT_METADATA_BYTES,
                                 this->active_chunk.payload,
                                 TRANSPORT_CHUNK_BYTES);
        this->send_stage = SendStage::CRC;
        this->stage_deadline_us = this->backend->now_us() + WORKER_TIMEOUT_US;
        return;
    }
}

void TransportService::try_start_wrdma(std::uint32_t now) {
    // Start the SPI quad write of the header and payload. A refused start is a DMA
    // error and ends the record.
    if (!this->backend->start_wrdma(this->active_header.data(),
                                    this->active_header.size(),
                                    this->active_chunk.payload,
                                    TRANSPORT_CHUNK_BYTES)) {
        ++this->status_report.dma_errors;
        this->fail_record(CaptureFault::DMA_ERROR);
        return;
    }
    this->send_stage = SendStage::WRDMA;
    this->stage_deadline_us = now + WORKER_TIMEOUT_US;
}

bool TransportService::handle_stage_timeout(std::uint32_t now) {
    if (!deadline_expired(now, this->stage_deadline_us)) return false;

    // Cancel the hardware for the stage that timed out. `cancelled` reports whether it
    // went idle, which decides between ending the record and faulting the epoch.
    bool         cancelled;
    CaptureFault cause;
    switch (this->send_stage) {
    case SendStage::CRC:
        cancelled = this->backend->cancel_crc();
        cause = CaptureFault::CRC_ERROR;
        ++this->status_report.crc_errors;
        break;
    case SendStage::WRDMA:
        cancelled = this->backend->cancel_wrdma();
        cause = CaptureFault::DMA_ERROR;
        ++this->status_report.dma_errors;
        break;
    case SendStage::WRDONE:
        cancelled = this->backend->cancel_wrdone();
        cause = CaptureFault::SPI_ERROR;
        ++this->status_report.spi_errors;
        break;
    default:
        return false;
    }
    this->fail_stage(cancelled, cause);
    return true;
}

bool TransportService::poll_crc_stage(std::uint32_t now) {
    std::uint32_t     crc = 0U;
    const BackendPoll result = this->backend->poll_crc(crc);
    if (result == BackendPoll::PENDING) return true;
    if (result == BackendPoll::ERROR) {
        ++this->status_report.crc_errors;
        this->fail_stage(this->backend->cancel_crc(), CaptureFault::CRC_ERROR);
    } else if (result == BackendPoll::DONE) {
        // Store the CRC in the header, then wait for C5 READY. If READY is already
        // asserted, start the write in this same poll.
        protocol::ProtocolCodec::write_le32(this->active_header.data() + TRANSPORT_CRC_OFFSET, crc);
        this->send_stage = SendStage::WAIT_READY;
        if (this->backend->c5_ready()) this->try_start_wrdma(now);
    }
    return false;
}

bool TransportService::poll_wait_ready_stage(std::uint32_t now) {
    // C5 is not ready to receive. Count the low poll and try again on the next one.
    // The READY wait has no deadline.
    if (!this->backend->c5_ready()) {
        ++this->status_report.ready_low_polls;
        return false;
    }
    this->try_start_wrdma(now);
    return false;
}

bool TransportService::poll_wrdma_stage(std::uint32_t now) {
    const BackendPoll result = this->backend->poll_wrdma();
    if (result == BackendPoll::PENDING) return true;
    if (result == BackendPoll::ERROR) {
        ++this->status_report.dma_errors;
        this->fail_stage(this->backend->cancel_wrdma(), CaptureFault::DMA_ERROR);
    } else if (result == BackendPoll::DONE) {
        // The payload is on the wire. Close the record with WR_DONE.
        if (!this->backend->start_wrdone()) {
            ++this->status_report.spi_errors;
            this->fail_record(CaptureFault::SPI_ERROR);
        } else {
            this->send_stage = SendStage::WRDONE;
            this->stage_deadline_us = now + WORKER_TIMEOUT_US;
        }
    }
    return false;
}

bool TransportService::poll_wrdone_stage(std::uint32_t) {
    const BackendPoll result = this->backend->poll_wrdone();
    if (result == BackendPoll::PENDING) return true;
    if (result == BackendPoll::ERROR) {
        ++this->status_report.spi_errors;
        this->fail_stage(this->backend->cancel_wrdone(), CaptureFault::SPI_ERROR);
    } else {
        this->finish_record();
    }
    return false;
}

void TransportService::release_active_chunk() {
    // Return the chunk's slot to the stream, clear the in-flight state, and go idle.
    this->retire_pending_chunk(this->active_chunk.stream_id);
    this->active_chunk = ChunkDescriptor {};
    this->active_header.fill(0U);
    this->send_stage = SendStage::IDLE;
}

void TransportService::finish_record() {
    this->release_active_chunk();
    ++this->status_report.records_sent;
}

void TransportService::fail_record(CaptureFault cause) {
    // A record that fails in the middle of a stage faults the epoch and releases the chunk.
    this->release_active_chunk();
    this->enter_fault(cause);
}

void TransportService::fail_stage(bool cancelled, CaptureFault cause) {
    // If the hardware went idle, the chunk can be released and the epoch faulted.
    // If it did not, the chunk stays owned and only the epoch is faulted.
    if (cancelled) this->fail_record(cause);
    else this->enter_fault(cause);
}

void TransportService::retire_pending_chunk(std::uint8_t stream) {
    // The ISR may advance pending concurrently, so the decrement and the status mirror
    // are updated under a CriticalSection.
    CriticalSection critical(*this->backend);
    if (this->stream_cursors[stream].pending != 0U) {
        this->stream_cursors[stream].pending = (std::uint8_t) (this->stream_cursors[stream].pending - 1U);
    }
    this->status_report.pending_chunks[stream] = this->stream_cursors[stream].pending;
}

void TransportService::poll_lifecycle() {
    // STARTING: wait for the FPGA's HIGH acknowledgment, which needs every camera
    // armed. Without it in time the epoch faults; the MCU keeps serving requests.
    if (this->capture_state() == CaptureState::STARTING) {
        if (this->fault_pending) return;
        if (this->backend->capture_status()) {
            // Acknowledged. A fault that arrived during the check still wins.
            if (this->fault_pending) return;
            this->start_ack_pending = false;
            if (this->capture_state() == CaptureState::STARTING) this->set_capture_state(CaptureState::RUNNING);
            return;
        }
        if (deadline_expired(this->backend->now_us(), this->start_deadline_us)) {
            // The FPGA reports only that not every camera armed. A camera arms
            // on its first VSYNC after the gate opens and only then completes
            // chunks, so the one with none is the camera that did not. The FPGA
            // stops waiting for it once it is masked.
            std::uint8_t silent = 0U;
            for (std::uint8_t stream = 0U; stream < TRANSPORT_STREAM_COUNT; ++stream)
                if (this->stream_cursors[stream].next_sequence == 0U) silent = (std::uint8_t) (silent | (1U << stream));
            silent = (std::uint8_t) (silent & ~(unsigned) this->masked_cameras);

            if (silent != 0U) {
                this->leave_out(silent);
                this->start_deadline_us = this->backend->now_us() + START_TIMEOUT_US;
                return;
            }

            LOG_ERROR("capture start not acknowledged; chunks per camera: %u/%u/%u",
                      (unsigned) this->stream_cursors[0].next_sequence,
                      (unsigned) this->stream_cursors[1].next_sequence,
                      (unsigned) this->stream_cursors[2].next_sequence);
            this->enter_fault(CaptureFault::START_TIMEOUT);
        }
        return;
    }

    // RUNNING: a camera can arm on a VSYNC and still complete no chunk, or stop
    // delivering later (a loose cable). It is left out the same way, before the
    // PC's stall detection would restart capture for every camera.
    if (this->capture_state() == CaptureState::RUNNING) this->watch_cameras();

    // Stop completion needs a stop request with CAPTURE_CTRL already lowered.
    if (!this->stop_requested) return;
    if (!this->capture_ctrl_lowered) return;

    // A camera whose PCLK stopped while armed never drops its acknowledgment.
    // Past the deadline the stop completes without it, and the epoch faults
    // unless it already has.
    const bool overdue = deadline_expired(this->backend->now_us(), this->stop_deadline_us);
    if (overdue && this->capture_state() != CaptureState::FAULT) this->enter_fault(CaptureFault::STOP_TIMEOUT);

    // Wait for the sender to go idle. No record may still be using SRAM when the
    // stream owned counts are dropped.
    if (this->send_stage != SendStage::IDLE) return;

    // Drop every owned chunk. Nothing is being sent, so the chunks are safe to release.
    {
        CriticalSection critical(*this->backend);
        for (std::uint8_t stream = 0U; stream < TRANSPORT_STREAM_COUNT; ++stream) {
            this->status_report.pending_chunks[stream] = 0U;
            this->stream_cursors[stream].pending = 0U;
        }
    }

    // Wait for the FPGA to drop its acknowledgment before completing the stop.
    if (this->backend->capture_status() && !overdue) return;

    // The stop has completed. Record whether it was entered from a fault, so FAULT stays latched.
    const bool faulted = this->capture_state() == CaptureState::FAULT;
    {
        CriticalSection critical(*this->backend);
        this->stop_requested = false;
    }
    this->capture_ctrl_lowered = false;

    // Clear the chunk events that the stop itself generated, then resample the toggle
    // baseline so the next start sees only real edges.
    {
        CriticalSection critical(*this->backend);
        this->backend->clear_gpio4_interrupt(GPIO4_CHUNK_MASK);
        this->chunk_toggle_levels = this->backend->gpio4_levels() & GPIO4_CHUNK_MASK;
    }

    // Keep FAULT latched after the hardware is idle.  This prevents a
    // failed STOP from producing a normal ACK; only an explicit RESTART
    // may create the next epoch.
    if (!faulted) this->set_capture_state(CaptureState::STOPPED);

    // A restart requested during the stop begins a new epoch now.
    if (this->restart_after_stop) {
        this->restart_after_stop = false;
        this->start_capture();
    }
}

void TransportService::update_status_report() {
    // Mirror the ISR-shared counters and cursors into the snapshot the control
    // channel reports.
    this->status_report.source_overruns = this->source_overruns;
    this->status_report.queue_overruns = this->queue_overruns;
    for (std::uint8_t stream = 0U; stream < TRANSPORT_STREAM_COUNT; ++stream) {
        this->status_report.next_sequence[stream] = this->stream_cursors[stream].next_sequence;
        this->status_report.pending_chunks[stream] = this->stream_cursors[stream].pending;
    }
}

const std::uint8_t* TransportService::chunk_address(std::uint8_t stream, std::uint8_t chunk) const {
    // Each stream owns one contiguous SRAM region of CAMERA_CHUNK_COUNT chunks.
    const std::uint32_t address
        = CAMERA_SRAM_BASE + (std::uint32_t) stream * CAMERA_REGION_BYTES + (std::uint32_t) chunk * TRANSPORT_CHUNK_BYTES;

    // The camera SRAM is a fixed FPGA-mapped bus address, so this is the one place the
    // transport turns an integer address into a pointer.
    return reinterpret_cast<const std::uint8_t*>(address); // NOLINT(performance-no-int-to-ptr)
}

} // namespace ft::transport

// GPIO4 interrupt vector. Forwards the chunk toggle event to the bound service. Does
// nothing before initialize() has bound one. The SDK vector table fixes this name.
// NOLINTNEXTLINE(readability-identifier-naming)
extern "C" void GPIO4_isr(void) {
    if (ft::transport::active_service != nullptr) {
        ft::transport::active_service->on_chunk_interrupt();
    }
}
