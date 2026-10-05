#include <cassert>
#include <cstdint>
#include <iostream>

#include "bench/bench_mmio.hpp"
#include "bench/bench_rate.hpp"

using ft::bench::CadenceStatus;
using ft::bench::HeadlessProducerRegisters;
using ft::bench::calculate_fixed_cadence;

static_assert(HeadlessProducerRegisters::valid_period_cycles(8U));
static_assert(HeadlessProducerRegisters::valid_period_cycles(65535U));
static_assert(!HeadlessProducerRegisters::valid_period_cycles(7U));
static_assert(!HeadlessProducerRegisters::valid_period_cycles(65536U));
static_assert(HeadlessProducerRegisters::encode_stream_options(false, 0U) == 0U);
static_assert(HeadlessProducerRegisters::encode_stream_options(true, 7U) == 0x701U);
static_assert(HeadlessProducerRegisters::encode_frame_last(700U) == 699U);
static_assert(HeadlessProducerRegisters::encode_frame_last(65535U) == 65534U);
static_assert(HeadlessProducerRegisters::PERIOD_CYCLES == 0x00U);
static_assert(HeadlessProducerRegisters::STREAM_OPTIONS == 0x04U);
static_assert(HeadlessProducerRegisters::FRAME_LAST0 == 0x08U);
static_assert(HeadlessProducerRegisters::FRAME_LAST1 == 0x0CU);
static_assert(HeadlessProducerRegisters::FRAME_LAST2 == 0x10U);
static_assert(HeadlessProducerRegisters::CLEAR_COMPLETED == 0x14U);
static_assert(HeadlessProducerRegisters::COMPLETED0 == 0x18U);
static_assert(HeadlessProducerRegisters::COMPLETED1 == 0x1CU);
static_assert(HeadlessProducerRegisters::COMPLETED2 == 0x20U);

int main() {
    assert(!HeadlessProducerRegisters::valid_frame_halfwords(699U));
    assert(HeadlessProducerRegisters::valid_frame_halfwords(700U));
    assert(HeadlessProducerRegisters::valid_frame_halfwords(65535U));

    const auto balanced_38 = calculate_fixed_cadence(160000000U, 38000000U, false);
    assert(balanced_38.valid());
    assert(balanced_38.period_cycles == 67U);
    assert(balanced_38.actual_total_payload_bps == 38208955U);
    assert(balanced_38.actual_stream_payload_bps[0] == 12736318U);
    assert(balanced_38.actual_stream_payload_bps[1] == 12736318U);
    assert(balanced_38.actual_stream_payload_bps[2] == 12736318U);

    const auto skewed_38 = calculate_fixed_cadence(160000000U, 38000000U, true);
    assert(skewed_38.valid());
    assert(skewed_38.period_cycles == 67U);
    assert(skewed_38.actual_stream_payload_bps[0] == 19104478U);
    assert(skewed_38.actual_stream_payload_bps[1] == 9552239U);
    assert(skewed_38.actual_stream_payload_bps[2] == 9552239U);

    assert(calculate_fixed_cadence(160000000U, 40000000U, false).period_cycles == 64U);
    assert(calculate_fixed_cadence(160000000U, 48000000U, false).period_cycles == 53U);
    assert(calculate_fixed_cadence(160000000U, 60000000U, true).period_cycles == 43U);
    assert(calculate_fixed_cadence(160000000U, 500000U, false).period_cycles == 5120U);

    // Half-cycle ties round upward to the nearest representable interval.
    const auto half_tie = calculate_fixed_cadence(85U, 160U, false);
    assert(half_tie.valid());
    assert(half_tie.period_cycles == 9U);

    // Rate conversion uses the actual clock value supplied by the caller.
    const auto non_160_mhz = calculate_fixed_cadence(120000000U, 38000000U, false);
    assert(non_160_mhz.valid());
    assert(non_160_mhz.period_cycles == 51U);
    assert(non_160_mhz.actual_total_payload_bps == 37647059U);

    assert(calculate_fixed_cadence(1000000U, 2000000U, false).period_cycles == 8U);
    assert(calculate_fixed_cadence(1000000U, 245U, false).period_cycles == 65306U);
    assert(calculate_fixed_cadence(160000000U, 400000000U, false).status ==
           CadenceStatus::PERIOD_TOO_SHORT);
    assert(calculate_fixed_cadence(160000000U, 10000U, false).status ==
           CadenceStatus::PERIOD_TOO_LONG);
    assert(calculate_fixed_cadence(1000000U, 244U, false).status ==
           CadenceStatus::PERIOD_TOO_LONG);
    assert(calculate_fixed_cadence(0U, 38000000U, false).status ==
           CadenceStatus::ZERO_SYSCLK);
    assert(calculate_fixed_cadence(160000000U, 0U, false).status ==
           CadenceStatus::ZERO_REQUESTED_RATE);

    std::uint32_t register_words[9U]{};
    HeadlessProducerRegisters registers{register_words};
    registers.write(HeadlessProducerRegisters::PERIOD_CYCLES, 67U);
    registers.write(
        HeadlessProducerRegisters::STREAM_OPTIONS,
        HeadlessProducerRegisters::encode_stream_options(true, 3U)
    );
    registers.write(HeadlessProducerRegisters::FRAME_LAST2, 699U);
    registers.write(HeadlessProducerRegisters::CLEAR_COMPLETED, 0U);
    assert(register_words[0U] == 67U);
    assert(register_words[1U] == 0x301U);
    assert(register_words[4U] == 699U);
    for (std::uint8_t stream = 0U; stream < 3U; ++stream) {
        register_words[(HeadlessProducerRegisters::COMPLETED0 + stream * 4U) / 4U] =
            1U + stream;
        assert(registers.completed(stream) == 1U + stream);
    }

    std::cout << "BENCH_RATE PASS: fixed-period rounding, bounds, stream rates and MMIO map\n";
}
