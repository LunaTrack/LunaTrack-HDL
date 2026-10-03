#pragma once

#include <cstddef>
#include <cstdint>

#include "transport/transport_types.hpp"

namespace ft::transport::internal {

class TransportBackend {
public:
    virtual ~TransportBackend() = default;

    virtual void initialize() = 0;
    virtual std::uint8_t gpio4_levels() const = 0;
    virtual std::uint8_t gpio9_levels() const = 0;
    virtual bool capture_stopped() const = 0;
    virtual bool c5_ready() const = 0;
    virtual void set_cam_stabilized(bool enabled) = 0;
    virtual void clear_gpio4_interrupt(std::uint8_t mask) = 0;

    virtual bool uart_receive(std::uint8_t& value) = 0;
    // Sends at most the bytes currently accepted by the TX FIFO; never waits.
    virtual std::size_t uart_send(
        const std::uint8_t* data,
        std::size_t bytes
    ) = 0;

    virtual std::uint32_t now_us() const = 0;
    // A 32-bit cycle sample is sufficient for ISR entry/exit subtraction;
    // implementations may use the low mcycle CSR when available.
    virtual std::uint32_t now_cycles() const { return now_us(); }

    virtual void start_crc(
        const std::uint8_t* metadata,
        std::size_t metadata_bytes,
        const std::uint8_t* payload,
        std::size_t payload_bytes
    ) = 0;
    virtual BackendPoll poll_crc(std::uint32_t& value) = 0;
    // Abort only after the peripheral/DMA reports idle.  A false result
    // keeps the descriptor owned by the service and leaves the lifecycle in
    // FAULT rather than releasing memory still used by hardware.
    virtual bool cancel_crc() = 0;
    // Qualification is synchronous but must stay bounded. A false result
    // means hardware CRC/DMA qualification did not complete successfully.
    // Implementations that use DMA must keep the source storage and exclusive
    // CRC/DMA ownership valid until the channel is confirmed idle.
    // The SDK implementation copies qualification input through aligned
    // 256-byte blocks, so it does not cover direct unaligned DMA sources or
    // the SDK's 4,092-byte single-transfer boundary.
    virtual bool crc32_qualification(
        const std::uint8_t* data,
        std::size_t bytes,
        std::uint32_t& value
    ) = 0;

    virtual bool start_wrdma(
        const std::uint8_t* header,
        std::size_t header_bytes,
        const std::uint8_t* payload,
        std::size_t payload_bytes
    ) = 0;
    virtual BackendPoll poll_wrdma() = 0;
    virtual bool cancel_wrdma() = 0;
    virtual bool start_wrdone() = 0;
    virtual BackendPoll poll_wrdone() = 0;
    virtual bool cancel_wrdone() = 0;

    virtual void enter_critical() = 0;
    virtual void leave_critical() = 0;
};

class TransportObserver {
public:
    virtual ~TransportObserver() = default;

    virtual void on_chunk_enqueued(const ChunkDescriptor& descriptor) {
        on_descriptor(descriptor);
    }

    virtual void on_descriptor(const ChunkDescriptor& descriptor) {
        (void) descriptor;
    }

    virtual void on_record_started(
        const ChunkDescriptor& descriptor,
        const std::uint8_t* header,
        std::size_t header_bytes,
        const std::uint8_t* payload
    ) {
        (void) descriptor;
        (void) header;
        (void) header_bytes;
        (void) payload;
    }

    virtual void on_record_complete(
        const ChunkDescriptor& descriptor,
        bool success,
        std::uint32_t completed_at_us
    ) {
        (void) descriptor;
        (void) success;
        (void) completed_at_us;
    }

    // A record discarded because capture is stopping never reached SPI/DMA.
    // Keep this separate from on_record_complete(false), which denotes a
    // transport error and transitions the service to FAULT.
    virtual void on_record_discarded(const ChunkDescriptor& descriptor) {
        (void) descriptor;
    }

    virtual void on_isr_timing(
        std::uint32_t entry_cycles,
        std::uint32_t exit_cycles
    ) {
        (void) entry_cycles;
        (void) exit_cycles;
    }
};

TransportBackend& sdk_transport_backend();

}  // namespace ft::transport::internal
