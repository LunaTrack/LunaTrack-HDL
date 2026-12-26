#pragma once

#include <cstddef>
#include <cstdint>

#include "transport/transport_types.hpp"

namespace ft::transport::internal {

// Hardware seam between TransportService and the AgRV SDK. The production
// implementation is SdkTransportBackend, returned by sdk_transport_backend();
// host tests substitute a fake. Every method is non-blocking except the
// bounded halt wait inside cancel_crc() (CRC_HALT_TIMEOUT_US).
class TransportBackend {
public:
    virtual ~TransportBackend() = default;

    // Lifecycle setup.

    // Configure clocks, GPIO directions, the chunk interrupt, SPI1, UART1 and its
    // receive interrupt, DMA and CRC0, then enable global interrupts. Call once
    // before any other method.
    virtual void initialize() = 0;

    // GPIO signals.

    // Return the GPIO4 input levels masked to the chunk-toggle and capture-status bits.
    virtual std::uint8_t gpio4_levels() const = 0;
    // Return the FPGA capture-status acknowledgment (GPIO4 bit 4).
    virtual bool capture_status() const = 0;
    // Return the sticky AHB FIFO overflow flag (GPIO9 bit 2).
    virtual bool ahb_overflow() const = 0;
    // Return the C5 READY input (GPIO3 bit 0); true means the C5 can accept a record.
    virtual bool c5_ready() const = 0;
    // Drive CAPTURE_CTRL (GPIO9 bit 1) to the FPGA: true requests capture, false requests stop.
    virtual void set_capture_ctrl(bool enabled) = 0;
    // Drive the camera mask (GPIO9 bits 3 to 5): bit n set leaves camera n out
    // of capture, so the FPGA neither gates it nor waits for it.
    virtual void set_camera_mask(std::uint8_t mask) = 0;
    // Clear the pending GPIO4 interrupt for the chunk-toggle bits in mask.
    virtual void clear_gpio4_interrupt(std::uint8_t mask) = 0;

    // Control UART.

    // Read one control byte without waiting. Returns false when no byte is available.
    // Bytes that arrive while the main loop is busy elsewhere wait in a buffer of at
    // least two of the longest frames.
    virtual bool uart_receive(std::uint8_t& value) = 0;
    // Sends at most the bytes currently accepted by the TX FIFO; never waits.
    // A return value below bytes means the FIFO filled up.
    virtual std::size_t uart_send(const std::uint8_t* data, std::size_t bytes) = 0;

    // Time.

    // Return a monotonic timestamp in microseconds, derived from the mcycle counter.
    virtual std::uint32_t now_us() const = 0;

    // Record CRC (CRC0 driven by DMA channel 1).

    // Start a CRC-32 job over the metadata bytes followed by the payload. A busy
    // DMA channel is reported as ERROR by the next poll_crc() call.
    virtual void start_crc(const std::uint8_t* metadata,
                           std::size_t         metadata_bytes,
                           const std::uint8_t* payload,
                           std::size_t         payload_bytes) = 0;
    // Advance the CRC job. Returns PENDING while running, DONE with the final CRC in
    // value, and ERROR on a DMA error or when no job is active.
    virtual BackendPoll poll_crc(std::uint32_t& value) = 0;
    // Abort only after the peripheral/DMA reports idle.  A false result
    // keeps the descriptor owned by the service and leaves the lifecycle in
    // FAULT rather than releasing memory still used by hardware.
    virtual bool cancel_crc() = 0;

    // SPI record write (WRDMA, then WRDONE).

    // Start a WRDMA transaction: header bytes on the command phases, payload by SPI DMA.
    // Returns false if a WRDMA is already pending.
    virtual bool start_wrdma(const std::uint8_t* header,
                             std::size_t         header_bytes,
                             const std::uint8_t* payload,
                             std::size_t         payload_bytes) = 0;
    // Advance the WRDMA transaction. Returns DONE when SPI and its DMA channel
    // finished cleanly, ERROR on an SPI or DMA error, and PENDING otherwise.
    virtual BackendPoll poll_wrdma() = 0;
    // Halt the SPI DMA channel and reset SPI1 if needed. Returns false while the
    // channel is still active, so the caller must keep the payload buffer owned.
    virtual bool cancel_wrdma() = 0;
    // Start the WRDONE command on SPI1. Returns false if WRDONE is already pending.
    virtual bool start_wrdone() = 0;
    // Advance the WRDONE command. Returns DONE on completion and ERROR on an SPI error.
    virtual BackendPoll poll_wrdone() = 0;
    // Abandon a pending WRDONE by resetting SPI1 if it is still busy. Always returns true.
    virtual bool cancel_wrdone() = 0;

    // Interrupt masking.

    // Enter a critical section. Calls nest; the outermost call masks interrupts.
    virtual void enter_critical() = 0;
    // Leave a critical section. The outermost call restores interrupts only if they
    // were enabled when the section was entered.
    virtual void leave_critical() = 0;
};

// Return the process-wide SDK-backed TransportBackend instance.
TransportBackend& sdk_transport_backend();

} // namespace ft::transport::internal
