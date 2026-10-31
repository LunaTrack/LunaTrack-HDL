#include "hw_test/frame_decoder.hpp"

#include <cstdio>
#include <cstring>

namespace ft::hw_test {

namespace {

// Remaining codec constants from logic/rtl/common.sv and docs/SHARED_IMAGE_CODEC.md.
constexpr unsigned      RICE_K = 0U;
constexpr unsigned      WORD_BITS = 16U;
constexpr unsigned      DELIMITER_BITS = 32U;
constexpr std::uint32_t DELIMITER = 0x00000001U;

// Quotients from 9 (16 - SQ_SIZE) up use the escape, so a valid escape never
// holds a zigzag below 9, and a normal codeword never has 9 leading zeros.
constexpr unsigned ESCAPE_QUOTIENT = 9U;
constexpr unsigned ESCAPE_MIN_ZIGZAG = ESCAPE_QUOTIENT << RICE_K;
// Largest zigzag the quantizer produces: |q| = 38 for a residual of 255.
constexpr unsigned ESCAPE_MAX_ZIGZAG = 76U;
constexpr unsigned ESCAPE_VALUE_BITS = 7U;
constexpr unsigned ESCAPE_VALUE_MASK = (1U << ESCAPE_VALUE_BITS) - 1U;

constexpr int FIRST_PIXEL_PREDICTOR = 128;

int min_of(int first, int second) {
    return first < second ? first : second;
}

int max_of(int first, int second) {
    return first > second ? first : second;
}

// MED with the codec's border rules: 128 for the first pixel, A on the first
// row, B on the first column.
// NOLINTNEXTLINE(bugprone-easily-swappable-parameters): the codec's A, B, C neighbor order.
int predict(int left, int above, int above_left, std::uint32_t x, std::uint32_t y) {
    if (y == 0U) return x == 0U ? FIRST_PIXEL_PREDICTOR : left;
    if (x == 0U) return above;

    if (above_left >= max_of(left, above)) return min_of(left, above);
    if (above_left <= min_of(left, above)) return max_of(left, above);

    return left + above - above_left;
}

// Reconstruction offset of the non-uniform quantizer bins: |q| 0, 1 and 2
// give 0, 3 and 7, then each |q| adds 7.
int dequantize(int quantized) {
    const int magnitude = quantized < 0 ? -quantized : quantized;
    const int offset = magnitude == 0 ? 0 : magnitude == 1 ? 3 : magnitude == 2 ? 7 : 7 * magnitude - 8;

    return quantized < 0 ? -offset : offset;
}

int unzigzag(unsigned zigzag) {
    return (zigzag & 1U) != 0U ? -(int) ((zigzag + 1U) / 2U) : (int) (zigzag / 2U);
}

std::uint8_t clamp_pixel(int value) {
    if (value < 0) return 0U;
    if (value > 0xFF) return 0xFFU;

    return (std::uint8_t) value;
}

} // namespace

const char* to_string(FrameEnd end) {
    switch (end) {
    case FrameEnd::COMPLETE:
        return "complete";
    case FrameEnd::TRUNCATED:
        return "truncated";
    case FrameEnd::CORRUPT:
        return "CORRUPT";
    }

    return "?";
}

FrameStats FrameDecoder::decode_frame(bool print_rows) {
    FrameStats stats;

    stats.start_bit = this->position;

    std::uint32_t pixel = 0U;

    while (true) {
        if (this->position >= this->bit_count) {
            stats.end = FrameEnd::TRUNCATED;
            break;
        }

        const std::uint32_t remaining = this->bit_count - this->position;
        const std::uint32_t window = this->peek(WORD_BITS);
        unsigned            zigzag = 0U;

        if (window == 0U) {
            // Sixteen zeros only start the delimiter: an escape always holds a set bit.
            if (remaining < DELIMITER_BITS) {
                stats.end = FrameEnd::TRUNCATED;
            } else if (this->peek(DELIMITER_BITS) != DELIMITER) {
                stats.end = FrameEnd::CORRUPT;
            } else {
                this->position += DELIMITER_BITS;
                stats.end = FrameEnd::COMPLETE;
            }

            break;
        }

        if ((window >> ESCAPE_VALUE_BITS) == 0U) {
            if (remaining < WORD_BITS) {
                stats.end = FrameEnd::TRUNCATED;
                break;
            }

            zigzag = window & ESCAPE_VALUE_MASK;

            if (zigzag < ESCAPE_MIN_ZIGZAG || zigzag > ESCAPE_MAX_ZIGZAG) {
                stats.end = FrameEnd::CORRUPT;
                break;
            }

            this->position += WORD_BITS;
            stats.escapes++;
        } else {
            // Normal codeword: quotient zeros, a one, then the low K bits of the zigzag.
            unsigned quotient = 0U;

            while (((window >> (WORD_BITS - 1U - quotient)) & 1U) == 0U) quotient++;

            const unsigned length = quotient + 1U + RICE_K;

            if (remaining < length) {
                stats.end = FrameEnd::TRUNCATED;
                break;
            }

            const unsigned low_bits = (window >> (WORD_BITS - length)) & ((1U << RICE_K) - 1U);

            zigzag = (quotient << RICE_K) | low_bits;
            this->position += length;
        }

        const std::uint32_t x = pixel % CODEC_FRAME_SIZE;
        const std::uint32_t y = pixel / CODEC_FRAME_SIZE;

        const int left = x > 0U ? this->current[x - 1U] : 0;
        const int above_left = x > 0U ? this->above[x - 1U] : 0;
        const int predictor = predict(left, this->above[x], above_left, x, y);

        const std::uint8_t value = clamp_pixel(predictor + dequantize(unzigzag(zigzag)));

        this->current[x] = value;

        if (value < stats.min) stats.min = value;
        if (value > stats.max) stats.max = value;
        stats.sum += value;
        stats.hash = (stats.hash ^ value) * FrameStats::FNV_PRIME;

        if (y == 0U) {
            this->row0[x] = value;
        } else {
            const int          difference = (int) value - (int) this->row0[x];
            const std::uint8_t deviation = (std::uint8_t) (difference < 0 ? -difference : difference);

            if (deviation > stats.max_row0_deviation) stats.max_row0_deviation = deviation;
        }

        if (x == CODEC_FRAME_SIZE - 1U) {
            if (print_rows) {
                std::printf("IMG %03u ", (unsigned) y);
                for (const std::uint8_t row_pixel : this->current) std::printf("%02X", (unsigned) row_pixel);
                std::printf("\n");
            }

            std::memcpy(this->above, this->current, sizeof(this->above));
        }

        pixel++;
    }

    stats.end_bit = this->position;
    stats.pixels = pixel;

    return stats;
}

std::uint32_t FrameDecoder::peek(unsigned count) const {
    std::uint32_t value = 0U;

    for (unsigned bit = 0U; bit < count; bit++) value = (value << 1U) | this->bit_at(this->position + bit);

    return value;
}

std::uint32_t FrameDecoder::bit_at(std::uint32_t bit) const {
    if (bit >= this->bit_count) return 0U;

    // Halfwords are little-endian in SRAM and consumed from bit 15 down.
    const std::uint32_t half = bit / WORD_BITS;
    const std::uint32_t halfword = (std::uint32_t) this->data[2U * half] | ((std::uint32_t) this->data[2U * half + 1U] << 8U);
    const std::uint32_t shift = WORD_BITS - 1U - (bit % WORD_BITS);

    return (halfword >> shift) & 1U;
}

} // namespace ft::hw_test
