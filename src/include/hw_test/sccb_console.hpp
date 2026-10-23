#pragma once

#include <cstddef>
#include <cstdint>

#include "hw_test/sccb_bus.hpp"

namespace ft::hw_test {

// Line-based UART0 console for poking camera registers while the S3 counter
// measures PCLK. Arguments are hex. Commands:
//   r RR        read GC0308 register RR on the current page
//   w RR VV     write VV to register RR
//   p VV        write VV to 0xFE (page select in bit 0, CISCTL_restart_n in bit 4)
//   d           dump registers 0x00..0xFF of the current page
//   m VV        write the TCA9546A control byte (bit n enables channel n)
//   q           toggle the one-second heartbeat
//   h           list the commands
class SccbConsole {
public:
    explicit SccbConsole(SccbBus& bus) : bus(bus) {}

    // Reads any pending UART0 bytes and runs a command on each completed line.
    // Never blocks.
    void poll();

    bool heartbeat_enabled() const {
        return this->heartbeat;
    }

    void print_help() const;

private:
    void execute();

    SccbBus& bus;

    char        line[32] = {};
    std::size_t length = 0U;
    bool        heartbeat = true;
};

} // namespace ft::hw_test
