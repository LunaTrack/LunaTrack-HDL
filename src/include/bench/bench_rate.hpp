#pragma once

#include <array>
#include <cstddef>
#include <cstdint>

#include "bench/bench_mmio.hpp"

namespace ft::bench {

enum class CadenceStatus : std::uint8_t {
    OK,
    ZERO_SYSCLK,
    ZERO_REQUESTED_RATE,
    PERIOD_TOO_SHORT,
    PERIOD_TOO_LONG,
};

struct FixedCadencePlan {
    CadenceStatus status = CadenceStatus::ZERO_SYSCLK;
    std::uint16_t period_cycles = 0U;
    std::uint32_t actual_total_payload_bps = 0U;
    std::array<std::uint32_t, 3U> actual_stream_payload_bps{};

    constexpr bool valid() const {
        return status == CadenceStatus::OK;
    }
};

constexpr std::uint64_t divide_round_nearest(
    std::uint64_t numerator,
    std::uint64_t denominator
) {
    return denominator == 0U ? 0U :
        (numerator + denominator / 2U) / denominator;
}

inline FixedCadencePlan calculate_fixed_cadence(
    std::uint32_t actual_sysclk_hz,
    std::uint32_t requested_total_payload_bps,
    bool stream_skew
) {
    FixedCadencePlan plan;
    if (actual_sysclk_hz == 0U) {
        plan.status = CadenceStatus::ZERO_SYSCLK;
        return plan;
    }
    if (requested_total_payload_bps == 0U) {
        plan.status = CadenceStatus::ZERO_REQUESTED_RATE;
        return plan;
    }

    const std::uint64_t source_bit_cycles =
        static_cast<std::uint64_t>(actual_sysclk_hz) * 16ULL;
    const std::uint64_t period_cycles = divide_round_nearest(
        source_bit_cycles,
        requested_total_payload_bps
    );
    if (period_cycles < HeadlessProducerRegisters::k_min_period_cycles) {
        plan.status = CadenceStatus::PERIOD_TOO_SHORT;
        return plan;
    }
    if (period_cycles > HeadlessProducerRegisters::k_max_period_cycles) {
        plan.status = CadenceStatus::PERIOD_TOO_LONG;
        return plan;
    }

    plan.status = CadenceStatus::OK;
    plan.period_cycles = static_cast<std::uint16_t>(period_cycles);
    plan.actual_total_payload_bps = static_cast<std::uint32_t>(
        divide_round_nearest(source_bit_cycles, period_cycles)
    );

    const std::uint64_t slot_count = stream_skew ? 4U : 3U;
    const std::uint64_t stream_slots[] = {
        stream_skew ? 2U : 1U,
        1U,
        1U,
    };
    for (std::size_t stream = 0U; stream < plan.actual_stream_payload_bps.size(); ++stream) {
        const std::uint64_t rate_numerator =
            source_bit_cycles * stream_slots[stream];
        const std::uint64_t rate_denominator = period_cycles * slot_count;
        plan.actual_stream_payload_bps[stream] = static_cast<std::uint32_t>(
            divide_round_nearest(rate_numerator, rate_denominator)
        );
    }
    return plan;
}

}  // namespace ft::bench
