#pragma once

#include <array>
#include <cstddef>
#include <cstdint>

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

    void on_chunk_interrupt();

private:
    friend class internal::ControlChannel;
    // Test-only state seeding for sequence/epoch wrap coverage.  The friend
    // has no production implementation or runtime register surface.
    friend class TransportServiceTestAccess;

    CaptureState capture_state() const {
        return this->lifecycle;
    }

    void set_capture_state(CaptureState value) {
        this->lifecycle = value;
        this->status_report.capture_state = value;
    }

    enum class SendStage : std::uint8_t { IDLE = 0U, CRC = 1U, WAIT_READY = 2U, WRDMA = 3U, WRDONE = 4U };

    void                reset_streams_for_new_epoch();
    void                start_capture();
    bool                accept_chunk(std::uint8_t stream);
    void                poll_sender();
    void                start_next_chunk();
    void                try_start_wrdma(std::uint32_t now);
    bool                handle_stage_timeout(std::uint32_t now);
    void                poll_crc_stage(std::uint32_t now);
    void                poll_wait_ready_stage(std::uint32_t now);
    void                poll_wrdma_stage(std::uint32_t now);
    void                poll_wrdone_stage(std::uint32_t now);
    void                release_active_chunk();
    void                finish_record();
    void                fail_record();
    void                fail_stage(bool cancelled);
    void                retire_pending_chunk(std::uint8_t stream);
    void                poll_lifecycle();
    void                lower_capture_ctrl();
    void                enter_fault();
    void                update_status_report();
    const std::uint8_t* chunk_address(std::uint8_t stream, std::uint8_t chunk) const;

    struct StreamCursor {
        std::uint32_t next_sequence = 0U; // sequence of the next chunk the FPGA completes
        std::uint8_t  next_slot = 0U;     // SRAM slot of that chunk, modulo CAMERA_CHUNK_COUNT
        std::uint8_t  pending = 0U;       // chunks owned by the MCU, including the one being sent
    };

    struct ChunkDescriptor {
        std::uint8_t   stream_id = 0U;
        std::uint16_t  capture_epoch = 0U;
        std::uint32_t  sequence = 0U;
        std::uintptr_t payload_address = 0U;
    };

    internal::TransportBackend* backend = nullptr;
    TransportStatus             status_report {};
    std::uint8_t                next_stream_to_send = 0U;
    internal::ControlChannel    control_channel {};

    // Shared with GPIO4_isr.  The ISR reads and writes these freely; main-loop
    // code writes them only inside a CriticalSection.
    volatile StreamCursor stream_cursors[TRANSPORT_STREAM_COUNT] {};
    std::uint8_t          chunk_toggle_levels = 0U;
    volatile CaptureState lifecycle = CaptureState::STOPPED;
    volatile bool         stop_requested = false;
    volatile bool         fault_pending = false;
    volatile std::uint32_t source_overruns = 0U;
    volatile std::uint32_t queue_overruns = 0U;

    ChunkDescriptor                                  active_chunk {};
    std::array<std::uint8_t, TRANSPORT_HEADER_BYTES> active_header {};
    SendStage                                      send_stage = SendStage::IDLE;
    bool                                             capture_ctrl_lowered = false;
    bool                                             restart_after_stop = false;
    bool                                             start_ack_pending = false;
    std::uint32_t                                    start_deadline_us = 0U;
    std::uint32_t                                    stage_deadline_us = 0U;
    std::uint32_t                                    stop_deadline_us = 0U;
};

} // namespace ft::transport
