#pragma once

#include <cstdint>

namespace ft::bench {

struct RateFraction {
    std::uint32_t remainder;
    std::uint32_t denominator;

    bool fits_registers() const {
        return denominator != 0U && denominator <= 0xFFFFU &&
               remainder < denominator;
    }
};

inline RateFraction reduce_rate_fraction(
    std::uint32_t remainder,
    std::uint32_t denominator
) {
    if (denominator == 0U) return {0U, 0U};
    std::uint32_t left = remainder;
    std::uint32_t right = denominator;
    while (right != 0U) {
        const std::uint32_t next = left % right;
        left = right;
        right = next;
    }
    return {remainder / left, denominator / left};
}

}  // namespace ft::bench
