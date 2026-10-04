#pragma once

#include <cstdint>

namespace ft::bench {

class HeadlessProducerRegisters final {
public:
    static constexpr std::uintptr_t k_base = 0x60000000U;

    explicit HeadlessProducerRegisters(volatile std::uint32_t* registers =
        reinterpret_cast<volatile std::uint32_t*>(k_base))
        : registers_(registers) {}

    static constexpr bool valid_cadence_cycles(std::uint64_t cycles) {
        return cycles >= 8U && cycles <= 0xFFFFU;
    }

    static constexpr std::uint32_t encode_cadence_reload(std::uint32_t cycles) {
        return cycles - 1U;
    }

    static constexpr std::uint32_t encode_burst_last(std::uint32_t cycles) {
        return (cycles - 1U) & 0x3FFFFFU;
    }

    static constexpr std::uint32_t encode_frame_last(std::uint32_t words) {
        return (words - 1U) & 0xFFFFU;
    }

    enum Offset : std::uint32_t {
        CADENCE_RELOAD = 0x00U,
        RATE_FRACTION = 0x04U,
        STREAM_OPTIONS = 0x08U,
        FRAME_LAST0 = 0x0CU,
        FRAME_LAST1 = 0x10U,
        FRAME_LAST2 = 0x14U,
        BURST_WINDOW_LAST = 0x18U,
        BURST_ACTIVE_LAST = 0x1CU,
        CLEAR_COMPLETED = 0x20U,
        COMPLETED0 = 0x24U,
        COMPLETED1 = 0x28U,
        COMPLETED2 = 0x2CU,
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
