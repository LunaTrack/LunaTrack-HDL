#pragma once

#include <array>
#include <cstddef>
#include <cstdint>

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
};

struct TransportState {
    TransportStatus status{};
    std::array<std::uint8_t, k_transport_stream_count> next_chunk{};
    std::array<std::uint8_t, k_transport_stream_count> frame_id{};
    std::array<bool, k_transport_stream_count> frame_end_pending{};
    std::array<bool, k_transport_stream_count> capture_start_pending{};
    std::uint8_t round_robin_stream = 0U;
};

static_assert(k_transport_header_bytes == 20U, "wire header size changed");
static_assert(k_transport_record_bytes == 1420U, "wire record size changed");
static_assert(k_transport_metadata_bytes + sizeof(std::uint32_t) ==
                  k_transport_header_bytes,
              "wire CRC offset changed");

}  // namespace ft::transport
