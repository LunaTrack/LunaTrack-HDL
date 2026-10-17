#pragma once

#include <algorithm>
#include <cstdint>
#include <cstdlib>
#include <vector>

namespace codec {

inline uint8_t med(int a, int b, int c, bool xeq0, bool yeq0) {
    if (yeq0) return xeq0 ? 128 : a;
    if (xeq0) return b;
    if (c >= std::max(a, b)) return std::min(a, b);
    if (c <= std::min(a, b)) return std::max(a, b);
    return a + b - c;
}

struct Quantized {
    int q;
    int reconstructed;
};

// Decoder arithmetic is independent of the encoder's correction-mask ROM.
inline Quantized quantize(int x, int predictor, int near_value) {
    const int residual = x - predictor;
    const int magnitude = (std::abs(residual) + near_value) / (2 * near_value + 1);
    const int q = residual < 0 ? -magnitude : magnitude;
    return {q, std::clamp(predictor + q * (2 * near_value + 1), 0, 255)};
}

struct Codeword {
    uint16_t data = 0;
    unsigned length = 0;
    bool valid = false;
    unsigned sel = 0;
};

inline Codeword rice(int q, unsigned sq_size, unsigned k, unsigned sel, bool valid, unsigned word_bits) {
    const unsigned zigzag = q >= 0 ? 2 * q : -2 * q - 1;
    const unsigned quotient = zigzag / (1U << k);
    if (quotient < word_bits - sq_size) {
        return {static_cast<uint16_t>((1U << k) + zigzag % (1U << k)),
                quotient + 1 + k, valid, sel};
    }
    return {static_cast<uint16_t>(zigzag), word_bits, valid, sel};
}

struct PackedWord {
    uint16_t data;
};

// Independent serial oracle: append MSB first, retain partial words across frames.
class Bitpacker {
public:
    explicit Bitpacker(unsigned width) : width(width) {}
    std::vector<PackedWord> accept(const Codeword& word) {
        std::vector<PackedWord> emitted;
        for (unsigned bit = word.length; bit != 0; --bit) {
            buffer = (buffer << 1) | ((word.data >> (bit-1)) & 1U);
            if (++count == width) {
                emitted.push_back({static_cast<uint16_t>(buffer)});
                buffer = 0;
                count = 0;
            }
        }
        return emitted;
    }

    unsigned bit_count() const { return count; }

private:
    uint64_t buffer = 0;
    unsigned count = 0;
    unsigned width;
};

} // namespace codec
