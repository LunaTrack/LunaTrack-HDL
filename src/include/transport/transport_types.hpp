#pragma once

#include <array>
#include <atomic>
#include <cstddef>
#include <cstdint>

namespace ft::transport {

constexpr std::uint16_t TRANSPORT_MAGIC = 0xC532U;
constexpr std::uint8_t  TRANSPORT_VERSION = 2U;
constexpr std::size_t   TRANSPORT_STREAM_COUNT = 3U;
constexpr std::size_t   TRANSPORT_CHUNK_BYTES = 1400U;
constexpr std::size_t   TRANSPORT_HEADER_BYTES = 18U;
constexpr std::size_t   TRANSPORT_RECORD_BYTES = TRANSPORT_HEADER_BYTES + TRANSPORT_CHUNK_BYTES;
constexpr std::size_t   TRANSPORT_METADATA_BYTES = TRANSPORT_HEADER_BYTES - sizeof(std::uint32_t);
constexpr std::size_t   TRANSPORT_CRC_OFFSET = TRANSPORT_METADATA_BYTES;

constexpr std::uint8_t SPI_WRDMA_COMMAND = 0xA3U;
constexpr std::uint8_t SPI_WRDONE_COMMAND = 0x07U;

constexpr std::uint8_t CONTROL_VERSION = 1U;
constexpr std::size_t  CONTROL_MAX_PAYLOAD = 48U;
constexpr std::size_t  CONTROL_MIN_DECODED_BYTES = 8U;
constexpr std::size_t  CONTROL_ENCODED_MAX = 72U;
constexpr std::size_t  CONTROL_DECODED_MAX = CONTROL_MIN_DECODED_BYTES + CONTROL_MAX_PAYLOAD;

constexpr std::size_t   CAMERA_CHUNK_COUNT = 15U;
constexpr std::uint32_t CAMERA_SRAM_BASE = 0x20010000U;
constexpr std::size_t   CAMERA_REGION_BYTES = CAMERA_CHUNK_COUNT * TRANSPORT_CHUNK_BYTES;
constexpr std::size_t   TRANSPORT_QUEUE_CAPACITY = 14U;
constexpr std::uint8_t  GPIO4_CHUNK_MASK = 0x0EU;
constexpr std::uint8_t  GPIO4_CAPTURE_STATUS = 0x10U;
constexpr std::uint8_t  GPIO9_CAPTURE_CTRL = 0x02U;
constexpr std::uint8_t  GPIO9_AHB_OVF = 0x04U;
constexpr std::uint32_t START_TIMEOUT_US = 500000U;
constexpr std::uint32_t STOP_TIMEOUT_US = 10000U;
constexpr std::uint32_t WORKER_TIMEOUT_US = 1000U;

enum class ControlType : std::uint8_t {
    HELLO = 0x01U,
    STATUS = 0x02U,
    CONFIGURE_CAPTURE = 0x03U,
    START_CAPTURE = 0x04U,
    STOP_CAPTURE = 0x05U,
    RESTART_CAPTURE = 0x06U,
    ACK = 0x80U,
    NACK = 0x81U,
    EPOCH_STARTED = 0x82U
};

enum class CaptureState : std::uint8_t { STOPPED = 0U, STARTING = 1U, RUNNING = 2U, STOPPING = 3U, FAULT = 4U };

enum class BackendPoll : std::uint8_t { PENDING = 0U, DONE = 1U, ERROR = 2U };

struct TransportHeader {
    std::uint16_t magic = TRANSPORT_MAGIC;
    std::uint8_t  version = TRANSPORT_VERSION;
    std::uint8_t  stream_id = 0U;
    std::uint16_t capture_epoch = 0U;
    std::uint32_t sequence = 0U;
    std::uint16_t payload_bytes = 0U;
    std::uint32_t crc32_ieee = 0U;
};

struct ChunkDescriptor {
    std::uint8_t   stream_id = 0U;
    std::uint8_t   slot = 0U;
    std::uint16_t  capture_epoch = 0U;
    std::uint32_t  sequence = 0U;
    std::uintptr_t payload_address = 0U;
};

struct TransportStatus {
    std::uint32_t                                     records_sent = 0U;
    std::uint32_t                                     spi_errors = 0U;
    std::uint32_t                                     ready_low_polls = 0U;
    std::uint32_t                                     source_overruns = 0U;
    std::uint32_t                                     control_crc_errors = 0U;
    std::uint32_t                                     control_format_errors = 0U;
    std::array<std::uint32_t, TRANSPORT_STREAM_COUNT> pending_chunks {};
    std::array<std::uint32_t, TRANSPORT_STREAM_COUNT> next_sequence {};
    std::uint16_t                                     capture_epoch = 0U;
    CaptureState                                      capture_state = CaptureState::STOPPED;
    std::uint32_t                                     queue_overruns = 0U;
    std::uint32_t                                     crc_errors = 0U;
    std::uint32_t                                     dma_errors = 0U;
};

struct TransportState {
    TransportStatus                                  status {};
    std::array<std::uint8_t, TRANSPORT_STREAM_COUNT> next_chunk {};
    std::uint8_t                                     round_robin_stream = 0U;
};

static_assert(std::atomic<std::uint32_t>::is_always_lock_free, "transport queue requires lock-free 32-bit atomics");

static_assert(TRANSPORT_HEADER_BYTES == 18U, "v2 wire header size changed");
static_assert(TRANSPORT_RECORD_BYTES == 1418U, "v2 wire record size changed");
static_assert(TRANSPORT_METADATA_BYTES + sizeof(std::uint32_t) == TRANSPORT_HEADER_BYTES, "wire CRC offset changed");

} // namespace ft::transport
