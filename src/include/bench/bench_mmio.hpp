#pragma once

#include <cstdint>
#include <array>

namespace ft::bench {

class HeadlessDiagnostics final {
public:
    static constexpr std::uintptr_t k_base = 0x60000000U;
    explicit HeadlessDiagnostics(volatile std::uint32_t* registers =
        reinterpret_cast<volatile std::uint32_t*>(k_base))
        : registers_(registers) {}
    static constexpr std::uint32_t k_signature = 0x484C0003U;

    static constexpr std::uint32_t encode_cadence_reload(std::uint32_t cycles) {
        return cycles == 0U ? 0U : cycles - 1U;
    }

    static constexpr bool valid_cadence_cycles(std::uint64_t cycles) {
        return cycles >= 8U && cycles <= 0xFFFFU;
    }

    static constexpr std::uint32_t encode_burst_last(std::uint32_t cycles) {
        return (cycles - 1U) & 0x3FFFFFU;
    }

    static constexpr std::uint32_t encode_frame_last(std::uint32_t words) {
        return (words - 1U) & 0xFFFFU;
    }

    enum Offset : std::uint32_t {
        XCLK_PERIOD = 0x00U,
        CAPTURE_STATE = 0x04U,
        SIGNATURE = 0x08U,
        CYCLE = 0x0CU,
        CADENCE_RELOAD = 0x10U,
        RATE_REMAINDER = 0x14U,
        RATE_DENOMINATOR = 0x18U,
        STREAM_SKEW = 0x1CU,
        FRAME_LAST0 = 0x20U,
        FRAME_LAST1 = 0x24U,
        FRAME_LAST2 = 0x28U,
        BURST_WINDOW_LAST = 0x2CU,
        BURST_ACTIVE_LAST = 0x30U,
        MAX_CHUNKS = 0x34U,
        RESERVED38 = 0x38U,
        REJECTED_WRITES = 0x3CU,
        COMPLETED0 = 0x40U,
        COMPLETED1 = 0x44U,
        COMPLETED2 = 0x48U,
        LAST_CYCLE0 = 0x4CU,
        LAST_CYCLE1 = 0x50U,
        LAST_CYCLE2 = 0x54U,
        RESERVED58 = 0x58U,
        RESERVED5C = 0x5CU,
        RESERVED60 = 0x60U,
    };

    std::uint32_t read(Offset offset) const {
        return registers_[static_cast<std::uint32_t>(offset) >> 2U];
    }

    void write(Offset offset, std::uint32_t value) const {
        registers_[static_cast<std::uint32_t>(offset) >> 2U] = value;
    }

    bool valid() const { return read(SIGNATURE) == k_signature; }
    bool stopped() const { return read(CAPTURE_STATE) == 0U; }

    std::uint32_t completed(std::uint8_t stream) const {
        return read(static_cast<Offset>(COMPLETED0 + stream * 4U));
    }

    bool read_completed_coherent(
        std::array<std::uint32_t, 3U>& values,
        std::uint32_t& cycle
    ) const {
        for (unsigned int attempt = 0U; attempt < 3U; ++attempt) {
            std::array<std::uint32_t, 3U> first{};
            std::array<std::uint32_t, 3U> second{};
            first[0] = read(COMPLETED0);
            first[1] = read(COMPLETED1);
            first[2] = read(COMPLETED2);
            second[0] = read(COMPLETED0);
            second[1] = read(COMPLETED1);
            second[2] = read(COMPLETED2);
            if (first == second) {
                values = second;
                cycle = read(CYCLE);
                return true;
            }
        }
        cycle = read(CYCLE);
        values[0] = read(COMPLETED0);
        values[1] = read(COMPLETED1);
        values[2] = read(COMPLETED2);
        return false;
    }

private:
    volatile std::uint32_t* registers_;
};

}  // namespace ft::bench
