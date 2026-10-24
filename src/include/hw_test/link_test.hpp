#pragma once

#include <cstdint>

#include "transport/transport_service.hpp"

namespace ft::hw_test {

// Stage 5: the AG32-to-C5 link with the production transport code. The
// production TransportService owns SPI1, UART1, CRC0, DMA and the GPIO lines;
// it stays STOPPED, so its control channel only answers the C5's HELLO and
// STATUS requests. Synthetic records go through the same SdkTransportBackend
// calls the record sender uses: CRC0 by DMA, WAIT_READY, WRDMA and WR_DONE.
class LinkTest {
public:
    // Initializes the transport hardware. Call once, before poll().
    void start();

    // Lets the control channel answer requests, and runs the automatic bursts.
    // Call often: the UART1 RX FIFO holds 16 bytes, about 170 us at 921600 baud.
    void poll();

    // Prints the C5 READY level, the burst mode and the transport status counters.
    void report() const;

    // Automatic bursts (on at boot): while READY is high, a burst of 1000 records
    // follows the previous one after a short pause. The board cannot show the
    // AG32 and C5 logs at once, so this lets the C5 log alone judge the link.
    void toggle_auto();

    // Sends count records on stream 2 with payload byte i = i + sequence, in a
    // new epoch. The CRC0 result goes on the wire, as in the record sender. With
    // verify, it is also compared with a software CRC-32, which costs about 1.2 ms
    // per record; without, the run measures the production rate and the C5's CRC
    // check alone covers CRC0. When quiet, only failures and CRC0 mismatches are
    // printed. The automatic bursts run without verify.
    void send_records(std::uint32_t count, bool quiet, bool verify);

    // Sets the SPI1 clock to SYSCLK / divider (even, 2..256) until the next reset, to
    // find the fastest clock the C5 receives cleanly. Production uses 6 (26.7 MHz).
    void set_spi_divider(std::uint32_t divider);

    // Sets how each record is closed, to find what the C5 slave accepts. Opcode
    // 0x07 with 2 trailing bytes (the default) is the production WR_DONE through
    // the backend; `o 7 0` reproduces the original bare opcode the C5 rejected.
    // Anything else is hw-test's own SPI1 transaction: the opcode on one line,
    // then trailing_bytes zero bytes (address and dummy clocks), on four lines
    // when the opcode has the QIO prefix 0xA0 and on one line otherwise.
    void set_wrdone(std::uint8_t opcode, std::uint8_t trailing_bytes);

private:
    bool uses_production_wrdone() const;
    bool send_custom_wrdone() const;

    std::uint8_t                wrdone_opcode = transport::SPI_WRDONE_COMMAND;
    std::uint8_t                wrdone_trailing = (std::uint8_t) transport::SPI_WRDONE_TRAILING_BYTES;
    transport::TransportService service {};
    std::uint16_t               epoch = 0U;
    bool                        auto_enabled = true;
    std::uint32_t               next_auto_us = 0U;
};

} // namespace ft::hw_test
