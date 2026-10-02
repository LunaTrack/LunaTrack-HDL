#pragma once

#include <array>
#include <cstddef>
#include <cstdint>
#include <atomic>

namespace ft::transport {

constexpr std::uint16_t k_transport_magic = 0xC532U;
constexpr std::uint8_t k_transport_version = 1U;
constexpr std::size_t k_transport_stream_count = 3U;
constexpr std::size_t k_transport_chunk_bytes = 1400U;
constexpr std::size_t k_transport_header_bytes = 20U;
constexpr std::size_t k_transport_record_bytes =
    k_transport_header_bytes + k_transport_chunk_bytes;
constexpr std::size_t k_transport_metadata_bytes = 16U;
constexpr std::size_t k_transport_crc_offset = 16U;

constexpr std::uint8_t k_spi_wrdma_command = 0xA3U;
constexpr std::uint8_t k_spi_wrdone_command = 0x07U;

constexpr std::uint8_t k_chunk_flag_frame_end = 0x01U;
constexpr std::uint8_t k_chunk_flag_capture_start = 0x02U;
constexpr std::uint8_t k_chunk_flags_valid =
    k_chunk_flag_frame_end | k_chunk_flag_capture_start;

constexpr std::uint8_t k_control_version = 1U;
constexpr std::size_t k_control_max_payload = 48U;
constexpr std::size_t k_control_min_decoded_bytes = 8U;
constexpr std::size_t k_control_encoded_max = 72U;
constexpr std::size_t k_control_decoded_max =
    k_control_min_decoded_bytes + k_control_max_payload;

constexpr std::size_t k_camera_chunk_count = 15U;
constexpr std::uint32_t k_camera_sram_base = 0x20010000U;
constexpr std::size_t k_camera_region_bytes =
    k_camera_chunk_count * k_transport_chunk_bytes;
constexpr std::size_t k_transport_queue_capacity = 14U;
constexpr std::uint8_t k_gpio4_chunk_mask = 0x0EU;
constexpr std::uint8_t k_gpio4_capture_stopped = 0x10U;
constexpr std::uint8_t k_gpio9_frame_snapshot_mask = 0x07U;
constexpr std::uint8_t k_gpio9_cam_stabilized = 0x08U;

enum class ControlType : std::uint8_t {
    HELLO = 0x01U,
    STATUS = 0x02U,
    CONFIGURE_CAPTURE = 0x03U,
    START_CAPTURE = 0x04U,
    STOP_CAPTURE = 0x05U,
    RESTART_CAPTURE = 0x06U,
    OTA_STATUS = 0x20U,
    ACK = 0x80U,
    NACK = 0x81U,
    EPOCH_STARTED = 0x82U
};

enum class ChunkFlag : std::uint8_t {
    FRAME_END = k_chunk_flag_frame_end,
    CAPTURE_START = k_chunk_flag_capture_start
};

enum class CaptureState : std::uint8_t {
    STOPPED = 0U,
    STARTING = 1U,
    RUNNING = 2U,
    STOPPING = 3U,
    FAULT = 4U
};

enum class BackendPoll : std::uint8_t {
    PENDING = 0U,
    DONE = 1U,
    ERROR = 2U
};

struct TransportHeader {
    std::uint16_t magic = k_transport_magic;
    std::uint8_t version = k_transport_version;
    std::uint8_t stream_id = 0U;
    std::uint16_t capture_epoch = 0U;
    std::uint16_t flags = 0U;
    std::uint32_t sequence = 0U;
    std::uint16_t payload_bytes = 0U;
    std::uint8_t frame_id = 0U;
    std::uint8_t frame_flags = 0U;
    std::uint32_t crc32_ieee = 0U;
};

struct ChunkDescriptor {
    std::uint8_t stream_id = 0U;
    std::uint8_t slot = 0U;
    std::uint8_t frame_id = 0U;
    std::uint8_t flags = 0U;
    std::uint16_t capture_epoch = 0U;
    std::uint32_t sequence = 0U;
    std::uintptr_t payload_address = 0U;
    std::uint32_t queued_at_us = 0U;
};

struct TransportStatus {
    std::uint32_t records_sent = 0U;
    std::uint32_t spi_errors = 0U;
    std::uint32_t ready_low_polls = 0U;
    std::uint32_t source_overruns = 0U;
    std::uint32_t control_crc_errors = 0U;
    std::uint32_t control_format_errors = 0U;
    std::array<std::uint32_t, k_transport_stream_count> pending_chunks{};
    std::array<std::uint32_t, k_transport_stream_count> next_sequence{};
    std::uint16_t capture_epoch = 0U;
    bool capture_active = false;
    bool pinmap_ready = false;
    CaptureState capture_state = CaptureState::STOPPED;
    std::uint32_t queue_overruns = 0U;
    std::uint32_t crc_errors = 0U;
    std::uint32_t dma_errors = 0U;
    std::uint32_t lifecycle_timeouts = 0U;
};

struct TransportState {
    TransportStatus status{};
    std::array<std::uint8_t, k_transport_stream_count> next_chunk{};
    std::array<std::uint8_t, k_transport_stream_count> frame_id{};
    std::uint8_t round_robin_stream = 0U;
};

static_assert(std::atomic<std::uint32_t>::is_always_lock_free,
              "transport queue requires lock-free 32-bit atomics");

static_assert(k_transport_header_bytes == 20U, "wire header size changed");
static_assert(k_transport_record_bytes == 1420U, "wire record size changed");
static_assert(k_transport_metadata_bytes + sizeof(std::uint32_t) ==
                  k_transport_header_bytes,
              "wire CRC offset changed");

}  // namespace ft::transport
