#pragma once

#include <cstddef>
#include <cstdint>

#include "camera/gc0308.hpp"
#include "hw_test/capture_test.hpp"
#include "hw_test/link_test.hpp"

namespace ft::hw_test {

// The camera driver is shared with the production firmware.
using camera::Gc0308;
using camera::Gc0308Result;
using camera::SccbBus;
using camera::SccbStatus;
using camera::to_string;

// Line-based UART0 console for poking camera registers and running captures.
// Arguments are hex. Commands:
//   r RR        read GC0308 register RR on the current page
//   w RR VV     write VV to register RR
//   p VV        write VV to 0xFE (page select in bit 0, CISCTL_restart_n in bit 4)
//   d           dump registers 0x00..0xFF of the current page
//   m VV        write the TCA9546A control byte (bit n enables channel n)
//   c [S]       run one FPGA capture and report the frames of stream S (default:
//               the last selected, DVP2 at boot)
//   s [N] [S]   run N captures (default 16) of stream S with a one-line summary each
//   i [N]       print frame N (default 0) of the last capture as hex rows
//   t [N]       send N synthetic records to the C5 (default 1000), with a software
//               CRC-32 check of CRC0 on each
//   f [N]       the same without the software check: the production record rate
//   k DD        set SPI1 SCLK to SYSCLK / DD (even; production: 6, 26.7 MHz) until reset
//   a           turn the automatic record bursts to the C5 on or off (on at boot)
//   o VV [N]    close each record with opcode VV and N zero bytes (address and
//               dummy clocks); `o 7 2` is the production WR_DONE and the default
//   y           print the C5 READY level and the control link counters
//   q           toggle the one-second heartbeat
//   h           list the commands
class Console {
public:
    Console(SccbBus& bus, CaptureTest& capture, LinkTest& link) : bus(bus), capture(capture), link(link) {}

    // Reads any pending UART0 bytes and runs a command on each completed line.
    // Never blocks, except while a command runs.
    void poll();

    bool heartbeat_enabled() const {
        return this->heartbeat;
    }

    void print_help() const;

private:
    void execute();

    SccbBus&     bus;
    CaptureTest& capture;
    LinkTest&    link;

    char        line[32] = {};
    std::size_t length = 0U;
    bool        heartbeat = true;
};

} // namespace ft::hw_test
