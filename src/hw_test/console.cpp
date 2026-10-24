#include "hw_test/console.hpp"

#include <board.h>
#include <uart.h>

#include <cstdio>
#include <cstdlib>

#include "hw_test/gc0308.hpp"

namespace ft::hw_test {

namespace {

constexpr std::uint8_t MUX_ADDRESS = 0x70U;
constexpr std::uint8_t REG_PAGE = 0xFEU;

// A soak without an argument runs 16 captures.
constexpr std::uint32_t DEFAULT_SOAK_CAPTURES = 16U;

// A link run without an argument sends 1000 records, about a quarter of a second.
constexpr std::uint32_t DEFAULT_LINK_RECORDS = 1000U;

// Parses up to two hex arguments after the command letter. Returns how many it found.
int parse_args(const char* text, unsigned& first, unsigned& second) {
    char* end = nullptr;

    first = (unsigned) std::strtoul(text, &end, 16);
    if (end == text) return 0;

    const char* next = end;

    second = (unsigned) std::strtoul(next, &end, 16);
    if (end == next) return 1;

    return 2;
}

} // namespace

void Console::print_help() const {
    std::printf(
        "console: r RR | w RR VV | p VV (0xFE) | d (dump page) | m VV (mux) | c [S] (capture DVPS) | s [N] [S] (N captures)\n"
        "         i [N] (print frame) | t [N] (send records) | f [N] (no software CRC) | k DD (SPI divider) | a (auto bursts) | "
        "o VV [N] (WR_DONE opcode + N bytes) | y "
        "(link) | q "
        "(heartbeat on/off) | h\n");
}

void Console::poll() {
    // The console shares UART0 with the logger (logger_if = UART0, J1 pins 4 and 6).
    UART_TypeDef* uart = UART0;

    while (!UART_IsRxFifoEmpty(uart)) {
        const char ch = (char) UART_ReceiveData(uart);

        if (ch == '\r' || ch == '\n') {
            std::printf("\n");
            this->line[this->length] = '\0';
            if (this->length > 0U) this->execute();
            this->length = 0U;
            continue;
        }

        if (this->length + 1U < sizeof(this->line)) {
            this->line[this->length++] = ch;
            std::printf("%c", ch);
        }
    }
}

void Console::execute() {
    unsigned   first = 0U;
    unsigned   second = 0U;
    const int  args = parse_args(this->line + 1, first, second);
    const char command = this->line[0];

    if (command == 'r' && args == 1) {
        std::uint8_t     value = 0U;
        const SccbStatus status = this->bus.read_reg(Gc0308::ADDRESS, (std::uint8_t) first, value);

        std::printf("0x%02X = 0x%02X (%s)\n", first, (unsigned) value, to_string(status));
    } else if (command == 'w' && args == 2) {
        const SccbStatus status = this->bus.write_reg(Gc0308::ADDRESS, (std::uint8_t) first, (std::uint8_t) second);
        std::uint8_t     value = 0U;

        this->bus.read_reg(Gc0308::ADDRESS, (std::uint8_t) first, value);
        std::printf("0x%02X <- 0x%02X (%s), reads 0x%02X\n", first, second, to_string(status), (unsigned) value);
    } else if (command == 'p' && args == 1) {
        const SccbStatus status = this->bus.write_reg(Gc0308::ADDRESS, REG_PAGE, (std::uint8_t) first);

        std::printf("0xFE <- 0x%02X (%s)\n", first, to_string(status));
    } else if (command == 'd' && args == 0) {
        for (unsigned row = 0U; row < 0x100U; row += 0x10U) {
            std::printf("%02X:", row);

            for (unsigned col = 0U; col < 0x10U; col++) {
                std::uint8_t value = 0U;

                this->bus.read_reg(Gc0308::ADDRESS, (std::uint8_t) (row + col), value);
                std::printf(" %02X", (unsigned) value);
            }

            std::printf("\n");
        }
    } else if (command == 'm' && args == 1) {
        const SccbStatus status = this->bus.write_byte(MUX_ADDRESS, (std::uint8_t) first);

        std::printf("mux <- 0x%02X (%s)\n", first, to_string(status));
    } else if ((command == 'c' || command == 's') && this->link.capturing()) {
        // Both drive capture_ctrl themselves, which would break the service's epoch.
        std::printf("the transport service is capturing (stage 7); stop it from the PC first\n");
    } else if (command == 'c' && args <= 1) {
        if (args == 0 || this->capture.select_stream((std::uint8_t) first)) this->capture.run(true);
    } else if (command == 's' && args <= 2) {
        if (args < 2 || this->capture.select_stream((std::uint8_t) second)) {
            this->capture.soak(args >= 1 ? (std::uint32_t) first : DEFAULT_SOAK_CAPTURES);
        }
    } else if (command == 't' && args <= 1) {
        this->link.send_records(args == 1 ? (std::uint32_t) first : DEFAULT_LINK_RECORDS, false, true);
    } else if (command == 'f' && args <= 1) {
        this->link.send_records(args == 1 ? (std::uint32_t) first : DEFAULT_LINK_RECORDS, false, false);
    } else if (command == 'k' && args == 1) {
        this->link.set_spi_divider((std::uint32_t) first);
    } else if (command == 'o' && args >= 1) {
        this->link.set_wrdone((std::uint8_t) first, args == 2 ? (std::uint8_t) second : 0U);
    } else if (command == 'a' && args == 0) {
        this->link.toggle_auto();
    } else if (command == 'y' && args == 0) {
        this->link.report();
    } else if (command == 'i' && args <= 1) {
        this->capture.dump_frame(args == 1 ? (std::uint32_t) first : 0U);
    } else if (command == 'q' && args == 0) {
        this->heartbeat = !this->heartbeat;
        std::printf("heartbeat %s\n", this->heartbeat ? "on" : "off");
    } else {
        this->print_help();
    }
}

} // namespace ft::hw_test
