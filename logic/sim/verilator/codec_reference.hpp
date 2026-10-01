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
    bool frame_end = false;
    unsigned sel = 0;
};

inline Codeword rice(int q, unsigned sq_size, unsigned k, bool end, unsigned sel, bool valid) {
    const unsigned zigzag = q >= 0 ? 2 * q : -2 * q - 1;
    const unsigned quotient = zigzag / (1U << k);
    if (quotient < 16 - sq_size) {
        return {static_cast<uint16_t>((1U << k) + zigzag % (1U << k)),
                quotient + 1 + k, valid, end, sel};
    }
    return {static_cast<uint16_t>(zigzag), 16, valid, end, sel};
}

struct PackedWord {
    uint16_t data;
    bool frame_end;
};

// The authoritative TB consumes low nibbles, emits low 16 bits at every
// crossing and retains high bits. Appending a whole codeword is not equivalent.
class Bitpacker {
public:
    std::vector<PackedWord> accept(const Codeword& word) {
        std::vector<PackedWord> emitted;
        for (unsigned bit = 0; bit < word.length;) {
            const unsigned n = std::min(4U, word.length - bit);
            buffer = (buffer << n) | ((word.data >> bit) & ((1U << n) - 1));
            count += n;
            bit += n;
            if (count < 16) continue;
            emitted.push_back({static_cast<uint16_t>(buffer), word.frame_end && bit == word.length && count == 16});
            buffer >>= 16;
            count -= 16;
        }
        if (word.frame_end && count != 0) {
            emitted.push_back({static_cast<uint16_t>(buffer), true});
            buffer = 0;
            count = 0;
        }
        return emitted;
    }

    unsigned bit_count() const { return count; }

private:
    uint64_t buffer = 0;
    unsigned count = 0;
};

} // namespace codec
