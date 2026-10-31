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

// Non-uniform bins (docs/SHARED_IMAGE_CODEC.md): |X - P| of 0-1, 2-4 and 5-9
// map to |q| 0, 1 and 2, then every 7 values to the next |q|.
inline int quant_magnitude(int residual_magnitude) {
    if (residual_magnitude <= 1) return 0;
    if (residual_magnitude <= 4) return 1;
    if (residual_magnitude <= 9) return 2;
    return (residual_magnitude + 11) / 7;
}

inline int quant_offset(int magnitude) {
    static constexpr int FINE_OFFSETS[] = {0, 3, 7};
    return magnitude < 3 ? FINE_OFFSETS[magnitude] : 7 * magnitude - 8;
}

// Decoder arithmetic, independent of the encoder's correction-mask ROM.
inline int reconstruct(int predictor, int q) {
    const int offset = quant_offset(std::abs(q));
    return std::clamp(predictor + (q < 0 ? -offset : offset), 0, 255);
}

inline Quantized quantize(int x, int predictor) {
    const int residual = x - predictor;
    const int magnitude = quant_magnitude(std::abs(residual));
    const int q = residual < 0 ? -magnitude : magnitude;
    return {q, reconstruct(predictor, q)};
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
