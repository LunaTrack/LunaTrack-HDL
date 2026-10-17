#pragma once

#include <cstddef>
#include <cstdint>

#include "transport/transport_types.hpp"

namespace ft::transport::internal {

class TransportBackend {
public:
    virtual ~TransportBackend() = default;

    virtual void         initialize() = 0;
    virtual std::uint8_t gpio4_levels() const = 0;
    virtual bool         capture_status() const = 0;
    virtual bool         ahb_overflow() const = 0;
    virtual bool         c5_ready() const = 0;
    virtual void         set_capture_ctrl(bool enabled) = 0;
    virtual void         clear_gpio4_interrupt(std::uint8_t mask) = 0;

    virtual bool uart_receive(std::uint8_t& value) = 0;
    // Sends at most the bytes currently accepted by the TX FIFO; never waits.
    virtual std::size_t uart_send(const std::uint8_t* data, std::size_t bytes) = 0;

    virtual std::uint32_t now_us() const = 0;

    virtual void        start_crc(const std::uint8_t* metadata,
                                  std::size_t         metadata_bytes,
                                  const std::uint8_t* payload,
                                  std::size_t         payload_bytes) = 0;
    virtual BackendPoll poll_crc(std::uint32_t& value) = 0;
    // Abort only after the peripheral/DMA reports idle.  A false result
    // keeps the descriptor owned by the service and leaves the lifecycle in
    // FAULT rather than releasing memory still used by hardware.
    virtual bool cancel_crc() = 0;

    virtual bool        start_wrdma(const std::uint8_t* header,
                                    std::size_t         header_bytes,
                                    const std::uint8_t* payload,
                                    std::size_t         payload_bytes) = 0;
    virtual BackendPoll poll_wrdma() = 0;
    virtual bool        cancel_wrdma() = 0;
    virtual bool        start_wrdone() = 0;
    virtual BackendPoll poll_wrdone() = 0;
    virtual bool        cancel_wrdone() = 0;

    virtual void enter_critical() = 0;
    virtual void leave_critical() = 0;
};

TransportBackend& sdk_transport_backend();

} // namespace ft::transport::internal
