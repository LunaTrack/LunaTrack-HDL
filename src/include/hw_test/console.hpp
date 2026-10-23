#pragma once

#include <cstddef>
#include <cstdint>

#include "hw_test/capture_test.hpp"
#include "hw_test/sccb_bus.hpp"

namespace ft::hw_test {

// Line-based UART0 console for poking camera registers and running captures.
// Arguments are hex. Commands:
//   r RR        read GC0308 register RR on the current page
//   w RR VV     write VV to register RR
//   p VV        write VV to 0xFE (page select in bit 0, CISCTL_restart_n in bit 4)
//   d           dump registers 0x00..0xFF of the current page
//   m VV        write the TCA9546A control byte (bit n enables channel n)
//   c           run one FPGA capture and report its frames
//   s [N]       run N captures (default 16) with a one-line summary each
//   i [N]       print frame N (default 0) of the last capture as hex rows
//   q           toggle the one-second heartbeat
//   h           list the commands
class Console {
public:
    Console(SccbBus& bus, CaptureTest& capture) : bus(bus), capture(capture) {}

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

    char        line[32] = {};
    std::size_t length = 0U;
    bool        heartbeat = true;
};

} // namespace ft::hw_test
