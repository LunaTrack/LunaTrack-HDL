#pragma once

#include <array>
#include <cstddef>
#include <cstdint>

#include "transport/transport_types.hpp"

namespace ft::transport {

// One reply frame of the control channel: its type and payload. Every reply payload
// starts with the request type (protocol/uart/CONTROL_UART.md).
struct ControlReply {
    ControlType                                   type = ControlType::NACK;
    std::array<std::uint8_t, CONTROL_MAX_PAYLOAD> payload {};
    std::uint16_t                                 payload_bytes = 0U;

    // ACK with no result bytes yet; append() adds them.
    void ack(std::uint8_t request_type);
    // NACK with a reason and a detail byte (an entry index, a fault code or CONTROL_NO_DETAIL).
    void nack(std::uint8_t request_type, ControlReason reason, std::uint8_t detail = CONTROL_NO_DETAIL);
    // Appends bytes; returns false, appending nothing, when they do not fit.
    bool append(const std::uint8_t* bytes, std::size_t count);
    bool append_u8(std::uint8_t value);
    bool append_le16(std::uint16_t value);
    bool append_le32(std::uint32_t value);
};

// Camera status bits reported in HELLO and STATUS. The fault code of a faulted
// camera sits above them.
constexpr std::uint8_t CAMERA_PRESENT = 0x01U;
constexpr std::uint8_t CAMERA_CONFIGURED = 0x02U;
constexpr std::uint8_t CAMERA_FAULT = 0x04U;
constexpr std::uint8_t CAMERA_RECONNECTING = 0x08U;
constexpr unsigned     CAMERA_FAULT_CODE_SHIFT = 4U;

// Identity and board state the application reports in HELLO.
struct ControlIdentity {
    std::uint32_t                                    boot_id = 0U;
    std::uint8_t                                     reset_cause = 0U;
    std::uint32_t                                    xclk_hz = 0U;
    std::array<std::uint8_t, TRANSPORT_STREAM_COUNT> camera_status {};
    std::array<std::uint8_t, TRANSPORT_STREAM_COUNT> chip_id {};
    std::array<std::uint8_t, 8U>                     bitstream_sha256_prefix {};
    const char*                                      firmware_version = "";
};

// Result of a configure request handed to the application.
enum class ConfigureProgress : std::uint8_t {
    DONE,   // The reply is filled in.
    PENDING // Still applying; poll_configure() is called until it is DONE.
};

// The control requests the transport does not own: identity, camera configuration,
// log level and the unsolicited frames of the application. TransportService calls
// these from its main-loop poll, never from an interrupt.
class ControlHandler {
public:
    virtual ~ControlHandler() = default;

    // Fills the HELLO identity.
    virtual void identity(ControlIdentity& identity) = 0;
    // Per-camera status bits for STATUS.
    virtual std::array<std::uint8_t, TRANSPORT_STREAM_COUNT> camera_status() = 0;
    // Log lines dropped since boot, for STATUS.
    virtual std::uint32_t log_lines_dropped() = 0;

    // Starts a CONFIGURE_CAPTURE request: payload is the request payload (op, count,
    // entries) and state the capture state now. Fills reply when it returns DONE.
    virtual ConfigureProgress configure(const std::uint8_t* payload,
                                        std::size_t         payload_bytes,
                                        CaptureState        state,
                                        ControlReply&       reply) = 0;
    // Advances a PENDING configure request.
    virtual ConfigureProgress poll_configure(ControlReply& reply) = 0;

    // SET_LOG_LEVEL. Returns false for an invalid level.
    virtual bool set_log_level(std::uint8_t level, bool uart0_mirror) = 0;

    // Takes the next unsolicited frame of the application, EVENTs before LOG lines.
    // Returns false when there is none. Called only when the UART is free.
    virtual bool next_unsolicited(ControlType& type, std::uint8_t* payload, std::uint16_t& payload_bytes) = 0;
};

} // namespace ft::transport
