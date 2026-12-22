#pragma once

#include <array>
#include <cstdint>

#include "transport/control_handler.hpp"
#include "transport/internal/control_channel.hpp"
#include "transport/internal/transport_backend.hpp"
#include "transport/transport_types.hpp"

namespace ft::transport {

// Owns the capture lifecycle and the record sender for the three camera streams.
// The main loop drives the service through initialize(), poll(), and the
// request_*() calls issued by the control channel. The only interrupt context is
// on_chunk_interrupt(), reached from GPIO4_isr when a camera stream toggles its
// chunk-done pin. initialize() must be called before poll().
class TransportService {
public:
    TransportService();
    explicit TransportService(internal::TransportBackend& backend);

    // Resets lifecycle and stream state, binds this service to GPIO4_isr, and
    // initializes the backend hardware. Must be called before poll().
    void initialize();
    // Main-loop entry point. Advances fault handling, the lifecycle, the control
    // channel, and the record sender.
    void poll();
    // Latest status snapshot, refreshed on every poll().
    const TransportStatus& status() const;

    // Binds the application's control handler (HELLO identity, CONFIGURE_CAPTURE,
    // SET_LOG_LEVEL, unsolicited frames). Call after initialize().
    void set_control_handler(ControlHandler& handler) {
        this->control_channel.set_handler(&handler);
    }

    // Sends one unsolicited frame (a LOG line) and waits until it is out. Only
    // for the start-up, before poll() runs; poll() sends everything after that.
    bool send_unsolicited_now(ControlType type, const std::uint8_t* payload, std::uint16_t payload_bytes) {
        return this->control_channel.send_now(type, payload, payload_bytes);
    }

    // Lifecycle requests from the control channel. Each returns true when the
    // request is accepted or already satisfied, and false when it is refused in
    // the current state.
    bool request_start();
    bool request_stop();
    bool request_restart();

    // Leaves exactly the cameras in mask (bit n is camera n) out of capture: the
    // FPGA neither gates them nor waits for them. A camera that joins a running
    // epoch continues its stream there, and has its silence limit to deliver.
    void         set_camera_mask(std::uint8_t mask);
    std::uint8_t camera_mask() const {
        return this->masked_cameras;
    }

    // How long a camera may complete no chunk before it counts as silent; never
    // less than START_TIMEOUT_US. A frame longer than that needs more.
    void set_silence_limit(std::size_t camera, std::uint32_t limit_us);

    // Cameras that went silent since the last call. The service has masked them
    // already, so the other cameras run on.
    std::uint8_t take_silent_cameras() {
        const std::uint8_t silent = this->silent_cameras;
        this->silent_cameras = 0U;
        return silent;
    }
    // Cameras that joined a running epoch and have completed their first chunk
    // since the last call.
    std::uint8_t take_resumed_cameras() {
        const std::uint8_t resumed = this->resumed_cameras;
        this->resumed_cameras = 0U;
        return resumed;
    }

    // Interrupt entry point for GPIO4 chunk toggles. Called only from GPIO4_isr.
    void on_chunk_interrupt();

private:
    friend class internal::ControlChannel;
    // Test-only state seeding for sequence/epoch wrap coverage.  The friend
    // has no production implementation or runtime register surface.
    friend class TransportServiceTestAccess;

    // Lifecycle helpers. The lifecycle moves STOPPED -> STARTING -> RUNNING ->
    // STOPPING -> STOPPED, and FAULT is latched until RESTART.
    CaptureState capture_state() const {
        return this->lifecycle;
    }

    // Updates the ISR-visible lifecycle and the status snapshot together.
    void set_capture_state(CaptureState value) {
        this->lifecycle = value;
        this->status_report.capture_state = value;
    }

    void reset_streams_for_new_epoch();
    void start_capture();
    void poll_lifecycle();
    // Finds the unmasked cameras that completed no chunk within their limit, or
    // that delivered their first one after joining the epoch.
    void watch_cameras();
    // The time a start waits for every camera: the longest limit among them.
    std::uint32_t start_limit_us() const;
    // Masks and records silent cameras.
    void leave_out(std::uint8_t silent);
    void lower_capture_ctrl();
    // Enters FAULT and records why, unless the epoch already has a fault cause.
    void enter_fault(CaptureFault cause);
    // Latches a fault for the next poll; called from the ISR and from poll().
    void latch_fault(CaptureFault cause);

    // Record sender. Sends one record at a time, cycling through the camera
    // streams. A stage that fails or times out ends the record through fail_stage().
    //
    // Stages, in order:
    enum class SendStage : std::uint8_t {
        IDLE = 0U,       // No record in flight. The next pending chunk may be started.
        CRC = 1U,        // CRC0 computes the CRC over the 14 metadata bytes and the payload by DMA.
        WAIT_READY = 2U, // Waits for the C5 READY pin to assert before writing.
        WRDMA = 3U,      // SPI quad DMA writes the header and payload to C5.
        WRDONE = 4U      // The WR_DONE command closes the record.
    };

    void poll_sender();
    void start_next_chunk();
    void try_start_wrdma(std::uint32_t now);
    bool handle_stage_timeout(std::uint32_t now);
    // Each stage poll returns true while its hardware is still busy, the only
    // case in which the stage deadline applies.
    bool poll_crc_stage(std::uint32_t now);
    bool poll_wait_ready_stage(std::uint32_t now);
    bool poll_wrdma_stage(std::uint32_t now);
    bool poll_wrdone_stage(std::uint32_t now);
    void release_active_chunk();
    void finish_record();
    void fail_record(CaptureFault cause);
    void fail_stage(bool cancelled, CaptureFault cause);

    // Stream and chunk accounting. Chunks are counted by the ISR as they complete
    // and released by the sender after each record is finished or abandoned.
    bool                accept_chunk(std::uint8_t stream);
    void                retire_pending_chunk(std::uint8_t stream);
    const std::uint8_t* chunk_address(std::uint8_t stream, std::uint8_t chunk) const;

    // Per-stream cursor shared with the ISR. Tracks where the next completed chunk
    // lands in the FPGA SRAM ring and how many chunks the MCU still owns.
    struct StreamCursor {
        std::uint32_t next_sequence = 0U; // sequence of the next chunk the FPGA completes
        std::uint8_t  next_slot = 0U;     // SRAM slot of that chunk, modulo CAMERA_CHUNK_COUNT
        std::uint8_t  pending = 0U;       // chunks owned by the MCU, including the one being sent
    };

    // Identity and SRAM location of the chunk currently being sent. The fields
    // match the record header, plus the payload address for the DMA.
    struct ChunkDescriptor {
        std::uint8_t        stream_id = 0U;
        std::uint16_t       capture_epoch = 0U;
        std::uint32_t       sequence = 0U;
        const std::uint8_t* payload = nullptr;
    };

    // Status snapshot refresh.
    void update_status_report();

    // Lifecycle and sender flags, used only by the main loop.
    bool capture_ctrl_lowered = false;
    bool restart_after_stop = false;
    bool start_ack_pending = false;

    // Camera bit masks: out of capture, joined the epoch without a chunk yet, and
    // the silent and resumed ones not yet taken by the application.
    std::uint8_t masked_cameras = 0U;
    std::uint8_t joining_cameras = 0U;
    std::uint8_t silent_cameras = 0U;
    std::uint8_t resumed_cameras = 0U;

    // Progress of each stream as the main loop saw it last, and its limit.
    struct StreamWatch {
        std::uint32_t sequence = 0U;
        std::uint32_t progress_us = 0U; // time of the last new chunk
        std::uint32_t limit_us = START_TIMEOUT_US;
    };
    std::array<StreamWatch, TRANSPORT_STREAM_COUNT> stream_watch {};

    // Record sender state, used only by the main loop.
    ChunkDescriptor                                  active_chunk {};
    std::array<std::uint8_t, TRANSPORT_HEADER_BYTES> active_header {};
    SendStage                                        send_stage = SendStage::IDLE;

    // Timing deadlines, as microsecond timestamps from TransportBackend::now_us().
    // Each is compared with deadline_expired() so that counter wrap is handled.
    std::uint32_t start_deadline_us = 0U;   // START acknowledgment, bounded by start_limit_us()
    std::uint32_t stage_deadline_us = 0U;   // current sender stage, bounded by WORKER_TIMEOUT_US
    std::uint32_t stop_deadline_us = 0U;    // STOP drain and status drop, bounded by STOP_TIMEOUT_US
    std::uint32_t last_sender_poll_us = 0U; // previous poll_sender() with a record in flight

    // State shared with GPIO4_isr.  The ISR reads and writes these freely; main-loop
    // code writes them only inside a CriticalSection.
    //
    // The ISR is never preempted by main-loop code, but main-loop code can be
    // preempted by the ISR at any point, so every main-loop read-modify-write of a
    // field below must be inside a CriticalSection. The one exception is initialize(),
    // which writes these before the GPIO4 interrupt is enabled.
    //
    // The ISR (on_chunk_interrupt() and accept_chunk()) reads lifecycle,
    // stop_requested, and fault_pending. It writes chunk_toggle_levels,
    // stream_cursors, fault_pending, pending_fault, stop_requested,
    // source_overruns, and queue_overruns.
    volatile StreamCursor  stream_cursors[TRANSPORT_STREAM_COUNT] {};
    std::uint8_t           chunk_toggle_levels = 0U;
    volatile CaptureState  lifecycle = CaptureState::STOPPED;
    volatile bool          stop_requested = false;
    volatile bool          fault_pending = false;
    volatile CaptureFault  pending_fault = CaptureFault::NONE; // cause of the latched fault_pending
    volatile std::uint32_t source_overruns = 0U;
    volatile std::uint32_t queue_overruns = 0U;

    // Collaborators and the published status snapshot, owned by the main loop.
    internal::TransportBackend* backend = nullptr;
    TransportStatus             status_report {};
    std::uint8_t                next_stream_to_send = 0U;
    internal::ControlChannel    control_channel {};
};

} // namespace ft::transport
