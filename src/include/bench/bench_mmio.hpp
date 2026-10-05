#pragma once

#include <cstdint>

namespace ft::bench {

class HeadlessProducerRegisters final {
public:
    static constexpr std::uintptr_t k_base = 0x60000000U;
    static constexpr std::uint32_t k_min_period_cycles = 8U;
    static constexpr std::uint32_t k_max_period_cycles = 0xFFFFU;
    static constexpr std::uint32_t k_min_frame_halfwords = 700U;
    static constexpr std::uint32_t k_max_frame_halfwords = 0xFFFFU;

    explicit HeadlessProducerRegisters(volatile std::uint32_t* registers =
        reinterpret_cast<volatile std::uint32_t*>(k_base))
        : registers_(registers) {}

    static constexpr bool valid_period_cycles(std::uint64_t cycles) {
        return cycles >= k_min_period_cycles && cycles <= k_max_period_cycles;
    }

    static constexpr bool valid_frame_halfwords(std::uint32_t halfwords) {
        return halfwords >= k_min_frame_halfwords &&
               halfwords <= k_max_frame_halfwords;
    }

    static constexpr std::uint32_t encode_stream_options(
        bool stream_skew,
        std::uint8_t max_chunks
    ) {
        return (stream_skew ? 1U : 0U) |
               (static_cast<std::uint32_t>(max_chunks) << 8U);
    }

    static constexpr std::uint32_t encode_frame_last(
        std::uint32_t frame_halfwords
    ) {
        return frame_halfwords - 1U;
    }

    enum Offset : std::uint32_t {
        PERIOD_CYCLES = 0x00U,
        STREAM_OPTIONS = 0x04U,
        FRAME_LAST0 = 0x08U,
        FRAME_LAST1 = 0x0CU,
        FRAME_LAST2 = 0x10U,
        CLEAR_COMPLETED = 0x14U,
        COMPLETED0 = 0x18U,
        COMPLETED1 = 0x1CU,
        COMPLETED2 = 0x20U,
    };

    std::uint32_t read(Offset offset) const {
        return registers_[static_cast<std::uint32_t>(offset) >> 2U];
    }

    void write(Offset offset, std::uint32_t value) const {
        registers_[static_cast<std::uint32_t>(offset) >> 2U] = value;
    }

    std::uint32_t completed(std::uint8_t stream) const {
        return read(static_cast<Offset>(COMPLETED0 + stream * 4U));
    }

private:
    volatile std::uint32_t* registers_;
};

}  // namespace ft::bench
