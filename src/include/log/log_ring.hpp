#pragma once

#include <array>
#include <cstdarg>
#include <cstddef>
#include <cstdint>

namespace ft::log {

// Log levels, matching the UART and PC LOG frames.
enum class Level : std::uint8_t { ERROR = 0U, WARNING = 1U, INFO = 2U, DEBUG = 3U };

// Longest text of one line. It fits a UART LOG frame; a longer line is cut and
// ends with "..." (protocol/uart/CONTROL_UART.md).
constexpr std::size_t LINE_TEXT_MAX = 233U;

// One line taken from the ring.
struct LogLine {
    Level                           level = Level::INFO;
    std::uint16_t                   dropped_before = 0U; // lines dropped before this one, saturating
    std::uint32_t                   timestamp_ms = 0U;
    std::array<char, LINE_TEXT_MAX> text {};
    std::uint16_t                   text_bytes = 0U;
};

// Nonblocking log for the production firmware (protocol/uart/CONTROL_UART.md). Lines
// are appended to a byte ring and never block: when the ring is full the oldest
// lines are dropped and counted. The control channel drains it over UART1. Used
// from the main loop only, never from an interrupt.
class LogRing {
public:
    // Lines below level are discarded at once. uart0_mirror also prints each kept
    // line on the UART0 console through the blocking SDK printf.
    void set_level(Level level) {
        this->level = level;
    }
    Level current_level() const {
        return this->level;
    }
    void set_uart0_mirror(bool enabled) {
        this->uart0_mirror = enabled;
    }

    // Time source for the line timestamps, in milliseconds.
    void set_clock(std::uint32_t (*now_ms)()) {
        this->now_ms = now_ms;
    }

    // While set, sink is called after each kept line, so the start-up can send
    // lines at once while the main loop that drains the ring is not running yet.
    // A line the sink logs itself does not call it again. nullptr clears it.
    void set_sink(void (*sink)(void* context), void* context) {
        this->sink = sink;
        this->sink_context = context;
    }

    // Formats and appends one line.
    void write(Level level, const char* format, ...) __attribute__((format(printf, 3, 4)));
    void vwrite(Level level, const char* format, va_list arguments);

    // Takes the oldest line. Returns false when the ring is empty.
    bool pop(LogLine& line);

    // Lines dropped since start, because the ring was full.
    std::uint32_t dropped_total() const {
        return this->dropped;
    }

private:
    // Ring of encoded lines: level (1), timestamp (4 LE), text length (1), text.
    static constexpr std::size_t RING_BYTES = 2048U;
    static constexpr std::size_t LINE_HEADER_BYTES = 6U;

    void         drop_oldest();
    void         push_byte(std::uint8_t value);
    std::uint8_t byte_at(std::size_t offset) const;

    std::array<std::uint8_t, RING_BYTES> ring {};
    std::size_t                          head = 0U; // oldest byte
    std::size_t                          used = 0U;
    std::uint32_t                        dropped = 0U;
    std::uint32_t                        dropped_unreported = 0U; // reported with the next popped line
    Level                                level = Level::INFO;
    bool                                 uart0_mirror = false;
    bool                                 in_sink = false;
    std::uint32_t (*now_ms)() = nullptr;
    void (*sink)(void* context) = nullptr;
    void* sink_context = nullptr;
};

// The firmware's log.
LogRing& ring();

} // namespace ft::log

// Logging macros for the production firmware.
#define LOG_ERROR(...) ::ft::log::ring().write(::ft::log::Level::ERROR, __VA_ARGS__)
#define LOG_WARNING(...) ::ft::log::ring().write(::ft::log::Level::WARNING, __VA_ARGS__)
#define LOG_INFO(...) ::ft::log::ring().write(::ft::log::Level::INFO, __VA_ARGS__)
#define LOG_DEBUG(...) ::ft::log::ring().write(::ft::log::Level::DEBUG, __VA_ARGS__)
