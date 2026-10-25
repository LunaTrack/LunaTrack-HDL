#include "log/log_ring.hpp"

#include <cstdio>

namespace ft::log {

void LogRing::write(Level level, const char* format, ...) {
    va_list arguments;
    va_start(arguments, format);
    this->vwrite(level, format, arguments);
    va_end(arguments);
}

void LogRing::vwrite(Level level, const char* format, va_list arguments) {
    if ((std::uint8_t) level > (std::uint8_t) this->level) return;

    // Format into a bounded line; vsnprintf cuts it and terminates it.
    std::array<char, LINE_TEXT_MAX + 1U> text {};
    const int                            formatted = std::vsnprintf(text.data(), text.size(), format, arguments);
    if (formatted < 0) return;
    std::size_t text_bytes = (std::size_t) formatted < LINE_TEXT_MAX ? (std::size_t) formatted : LINE_TEXT_MAX;

    // A line ends at its text: drop a trailing newline the caller added.
    while (text_bytes != 0U && (text[text_bytes - 1U] == '\n' || text[text_bytes - 1U] == '\r')) --text_bytes;

    if (this->uart0_mirror) std::printf("%.*s\n", (int) text_bytes, text.data());

    // Make room by dropping the oldest lines, then append header and text.
    const std::size_t   line_bytes = LINE_HEADER_BYTES + text_bytes;
    const std::uint32_t timestamp = this->now_ms != nullptr ? this->now_ms() : 0U;
    while (RING_BYTES - this->used < line_bytes) this->drop_oldest();

    this->push_byte((std::uint8_t) level);
    for (unsigned int shift = 0U; shift < 32U; shift += 8U) this->push_byte((std::uint8_t) (timestamp >> shift));
    this->push_byte((std::uint8_t) text_bytes);
    for (std::size_t index = 0U; index < text_bytes; ++index) this->push_byte((std::uint8_t) text[index]);
}

bool LogRing::pop(LogLine& line) {
    if (this->used == 0U) return false;

    line.level = (Level) this->byte_at(0U);
    line.timestamp_ms = 0U;
    for (unsigned int index = 0U; index < 4U; ++index) {
        line.timestamp_ms |= (std::uint32_t) this->byte_at(1U + index) << (8U * index);
    }
    line.text_bytes = this->byte_at(5U);
    for (std::size_t index = 0U; index < line.text_bytes; ++index) {
        line.text[index] = (char) this->byte_at(LINE_HEADER_BYTES + index);
    }

    // Report the lines dropped since the last pop with this one.
    line.dropped_before = (std::uint16_t) (this->dropped_unreported > 0xFFFFU ? 0xFFFFU : this->dropped_unreported);
    this->dropped_unreported = 0U;

    const std::size_t line_bytes = LINE_HEADER_BYTES + line.text_bytes;
    this->head = (this->head + line_bytes) % RING_BYTES;
    this->used -= line_bytes;
    return true;
}

void LogRing::drop_oldest() {
    const std::size_t line_bytes = LINE_HEADER_BYTES + this->byte_at(5U);
    this->head = (this->head + line_bytes) % RING_BYTES;
    this->used -= line_bytes;
    ++this->dropped;
    ++this->dropped_unreported;
}

void LogRing::push_byte(std::uint8_t value) {
    this->ring[(this->head + this->used) % RING_BYTES] = value;
    ++this->used;
}

std::uint8_t LogRing::byte_at(std::size_t offset) const {
    return this->ring[(this->head + offset) % RING_BYTES];
}

LogRing& ring() {
    static LogRing instance;
    return instance;
}

} // namespace ft::log
