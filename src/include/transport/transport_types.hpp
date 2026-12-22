#pragma once

#include <array>
#include <cstddef>
#include <cstdint>

namespace ft::transport {

// Wire format of a v2 data record: an 18-byte header followed by the 1,400-byte
// payload. The first 14 header bytes are metadata, and the CRC follows them.
constexpr std::uint16_t TRANSPORT_MAGIC = 0xC532U;
constexpr std::uint8_t  TRANSPORT_VERSION = 2U;
constexpr std::size_t   TRANSPORT_STREAM_COUNT = 3U;
constexpr std::size_t   TRANSPORT_CHUNK_BYTES = 1400U;
constexpr std::size_t   TRANSPORT_HEADER_BYTES = 18U;
constexpr std::size_t   TRANSPORT_RECORD_BYTES = TRANSPORT_HEADER_BYTES + TRANSPORT_CHUNK_BYTES;
constexpr std::size_t   TRANSPORT_METADATA_BYTES = TRANSPORT_HEADER_BYTES - sizeof(std::uint32_t);
constexpr std::size_t   TRANSPORT_CRC_OFFSET = TRANSPORT_METADATA_BYTES;

// SPI command bytes sent to C5 for the two record phases: the DMA write and WR_DONE.
constexpr std::uint8_t SPI_WRDMA_COMMAND = 0xA3U;
constexpr std::uint8_t SPI_WRDONE_COMMAND = 0x07U;

// WRDMA quad bytes between the command and the header: the 8-bit address (0) and
// the slave's 8 dummy clocks, which are 4 bytes on four lines.
constexpr std::uint8_t SPI_WRDMA_ADDRESS = 0x00U;
constexpr std::size_t  SPI_WRDMA_DUMMY_BYTES = 4U;
constexpr std::size_t  SPI_WRDMA_PREAMBLE_BYTES = 1U + SPI_WRDMA_DUMMY_BYTES;

// WR_DONE single-line bytes after the opcode: the address (0) and the 8 dummy clocks.
constexpr std::uint32_t SPI_WRDONE_TRAILING_BYTES = 2U;

// UART control v2 framing (protocol/uart/CONTROL_UART.md). Frames are COBS-encoded on
// the wire. A decoded frame is at least CONTROL_MIN_DECODED_BYTES long and carries at
// most CONTROL_MAX_PAYLOAD bytes of payload; its COBS form is at most
// CONTROL_ENCODED_MAX bytes before the 0x00 terminator.
constexpr std::uint8_t CONTROL_VERSION = 2U;
constexpr std::size_t  CONTROL_MAX_PAYLOAD = 240U;
constexpr std::size_t  CONTROL_MIN_DECODED_BYTES = 8U;
constexpr std::size_t  CONTROL_DECODED_MAX = CONTROL_MIN_DECODED_BYTES + CONTROL_MAX_PAYLOAD;
constexpr std::size_t  CONTROL_ENCODED_MAX = CONTROL_DECODED_MAX + 1U;

// Camera SRAM layout. Each stream owns a region of CAMERA_CHUNK_COUNT chunk slots
// starting at CAMERA_SRAM_BASE, written by the FPGA and read by the MCU.
// TRANSPORT_QUEUE_CAPACITY is the most chunks the MCU may own per stream. A chunk
// completed while that many are owned is a queue overrun and faults the epoch.
constexpr std::size_t   CAMERA_CHUNK_COUNT = 15U;
constexpr std::uint32_t CAMERA_SRAM_BASE = 0x20010000U;
constexpr std::size_t   CAMERA_REGION_BYTES = CAMERA_CHUNK_COUNT * TRANSPORT_CHUNK_BYTES;
constexpr std::size_t   TRANSPORT_QUEUE_CAPACITY = 14U;
// GPIO bit assignments. GPIO4 bits 1 to 3 are the per-stream chunk-done toggles.
// GPIO4 bit 4 is capture_status (FPGA to MCU). GPIO9 bit 1 is capture_ctrl
// (MCU to FPGA), GPIO9 bit 2 is the AHB overflow flag (ahb_ovf), and GPIO9
// bits 3 to 5 are the camera mask (MCU to FPGA; bit 3 + n leaves camera n out).
constexpr std::uint8_t GPIO4_CHUNK_MASK = 0x0EU;
constexpr std::uint8_t GPIO4_CAPTURE_STATUS = 0x10U;
constexpr std::uint8_t GPIO9_CAPTURE_CTRL = 0x02U;
constexpr std::uint8_t GPIO9_AHB_OVF = 0x04U;
constexpr unsigned     GPIO9_CAMERA_MASK_SHIFT = 3U;
constexpr std::uint8_t GPIO9_CAMERA_MASK = 0x38U;
// Camera mask bits: bit n is camera (stream) n.
constexpr std::uint8_t ALL_CAMERAS = (std::uint8_t) ((1U << TRANSPORT_STREAM_COUNT) - 1U);
// Timeouts in microseconds. START and STOP bound the capture handshakes with the
// FPGA. START is also the shortest time after which a camera without a chunk counts
// as silent (set_silence_limit() raises it for slow frame rates). WORKER bounds each
// active stage of the record sender.
constexpr std::uint32_t START_TIMEOUT_US = 500000U;
constexpr std::uint32_t STOP_TIMEOUT_US = 10000U;
constexpr std::uint32_t WORKER_TIMEOUT_US = 1000U;

// Control protocol message types. Requests from the C5 use 0x01 to 0x10. Replies use
// 0x80 to 0x82; LOG and EVENT are sent unsolicited with transaction id 0.
enum class ControlType : std::uint8_t {
    HELLO = 0x01U,
    STATUS = 0x02U,
    CONFIGURE_CAPTURE = 0x03U,
    START_CAPTURE = 0x04U,
    STOP_CAPTURE = 0x05U,
    RESTART_CAPTURE = 0x06U,
    SET_LOG_LEVEL = 0x10U,
    ACK = 0x80U,
    NACK = 0x81U,
    EPOCH_STARTED = 0x82U,
    LOG = 0x83U,
    EVENT = 0x84U
};

// NACK reason codes, shared with the PC control protocol.
enum class ControlReason : std::uint8_t { UNSUPPORTED = 5U, BUSY = 6U, FAILED = 7U, INVALID_STATE = 9U, INVALID_PARAM = 10U };

// NACK detail byte when no entry index or fault code applies.
constexpr std::uint8_t CONTROL_NO_DETAIL = 0xFFU;

// Unsolicited EVENT codes.
enum class ControlEvent : std::uint8_t {
    BOOTED = 1U,
    CAPTURE_STATE = 2U,
    CAPTURE_FAULT = 3U,
    CAMERA_FAULT = 4U,
    CAMERA_TIMING_MARGIN = 5U, // the drift watchdog raised a camera's Hb
    CAMERA_RECONNECT = 6U      // a camera left capture to be set up again, or is back
};

// Capture lifecycle reported in TransportStatus. FAULT is latched until RESTART.
enum class CaptureState : std::uint8_t { STOPPED = 0U, STARTING = 1U, RUNNING = 2U, STOPPING = 3U, FAULT = 4U };

// Why the epoch entered FAULT; the first fault of an epoch is kept until the next
// START or RESTART. START_TIMEOUT: the FPGA did not acknowledge every camera armed,
// although the silent ones were left out. STOP_TIMEOUT: it did not drop the
// acknowledgment in time (a camera whose PCLK stopped while armed).
enum class CaptureFault : std::uint8_t {
    NONE = 0U,
    START_TIMEOUT = 1U,
    STOP_TIMEOUT = 2U,
    AHB_OVERFLOW = 3U,
    QUEUE_OVERRUN = 4U,
    CRC_ERROR = 5U,
    DMA_ERROR = 6U,
    SPI_ERROR = 7U
};

// Result of polling an asynchronous backend operation. PENDING means still in progress.
enum class BackendPoll : std::uint8_t { PENDING = 0U, DONE = 1U, ERROR = 2U };

// Logical fields of the v2 record header. ProtocolCodec serializes them to the 18-byte
// wire layout, and crc32_ieee covers the 14 metadata bytes followed by the payload.
// The struct is not a memory image of the wire header.
struct TransportHeader {
    std::uint16_t magic = TRANSPORT_MAGIC;
    std::uint8_t  version = TRANSPORT_VERSION;
    std::uint8_t  stream_id = 0U;
    std::uint16_t capture_epoch = 0U;
    std::uint32_t sequence = 0U;
    std::uint16_t payload_bytes = 0U;
    std::uint32_t crc32_ieee = 0U;
};

// Status snapshot returned by TransportService::status(). Each trailing comment names
// the event that increments the counter, or what the mirrored value tracks.
struct TransportStatus {
    std::uint32_t                                     records_sent = 0U;          // record closed by WR_DONE
    std::uint32_t                                     spi_errors = 0U;            // WR_DONE start refused, error, or timeout
    std::uint32_t                                     ready_low_polls = 0U;       // WAIT_READY poll that found C5 READY low
    std::uint32_t                                     source_overruns = 0U;       // AHB FIFO overflow, or a queue overrun
    std::uint32_t                                     control_crc_errors = 0U;    // control frame that failed its CRC
    std::uint32_t                                     control_format_errors = 0U; // malformed control frame
    std::array<std::uint32_t, TRANSPORT_STREAM_COUNT> pending_chunks {};          // chunks owned by the MCU, per stream
    std::array<std::uint32_t, TRANSPORT_STREAM_COUNT> next_sequence {};           // next sequence the FPGA completes, per stream
    std::uint16_t                                     capture_epoch = 0U;         // advanced on each START or RESTART; never 0
    CaptureState                                      capture_state = CaptureState::STOPPED; // mirror of the capture lifecycle
    std::uint32_t                                     queue_overruns = 0U; // chunk completed while the stream queue was full
    std::uint32_t                                     crc_errors = 0U;     // CRC0 stage error or timeout
    std::uint32_t                                     dma_errors = 0U;     // WRDMA start refused, error, or timeout
    CaptureFault                                      fault = CaptureFault::NONE; // first fault of the epoch
};

static_assert(TRANSPORT_HEADER_BYTES == 18U, "v2 wire header size changed");
static_assert(TRANSPORT_RECORD_BYTES == 1418U, "v2 wire record size changed");
static_assert(TRANSPORT_METADATA_BYTES + sizeof(std::uint32_t) == TRANSPORT_HEADER_BYTES, "wire CRC offset changed");

} // namespace ft::transport
