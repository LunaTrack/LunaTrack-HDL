#include <array>
#include <cassert>
#include <cstdint>
#include <iostream>

#include "bench/bench_observer.hpp"
#include "bench/bench_rate_fraction.hpp"
#include "transport/protocol/protocol_codec.hpp"

using ft::bench::BenchObserver;
using ft::bench::HeadlessDiagnostics;
using namespace ft::transport;

static_assert(HeadlessDiagnostics::encode_cadence_reload(0U) == 0U);
static_assert(HeadlessDiagnostics::encode_cadence_reload(1U) == 0U);
static_assert(HeadlessDiagnostics::encode_cadence_reload(64U) == 63U);
static_assert(HeadlessDiagnostics::encode_cadence_reload(65535U) == 65534U);
static_assert(!HeadlessDiagnostics::valid_cadence_cycles(0U));
static_assert(!HeadlessDiagnostics::valid_cadence_cycles(7U));
static_assert(HeadlessDiagnostics::valid_cadence_cycles(8U));
static_assert(HeadlessDiagnostics::valid_cadence_cycles(65535U));
static_assert(!HeadlessDiagnostics::valid_cadence_cycles(65536U));
static_assert(!HeadlessDiagnostics::valid_cadence_cycles(0x100000008ULL));
static_assert(HeadlessDiagnostics::encode_burst_last(0U) == 0x3FFFFFU);
static_assert(HeadlessDiagnostics::encode_burst_last(1U) == 0U);
static_assert(HeadlessDiagnostics::encode_burst_last(0x3FFFFFU) == 0x3FFFFEU);
static_assert(HeadlessDiagnostics::encode_frame_last(0U) == 0xFFFFU);
static_assert(HeadlessDiagnostics::encode_frame_last(1U) == 0U);
static_assert(HeadlessDiagnostics::encode_frame_last(700U) == 699U);
static_assert(HeadlessDiagnostics::encode_frame_last(65535U) == 65534U);
static_assert(HeadlessDiagnostics::encode_frame_last(65536U) == 65535U);

namespace {

std::array<std::uint8_t, k_transport_chunk_bytes> payload(
    std::uint8_t stream,
    std::uint32_t sequence
) {
    const std::uint16_t seeds[] = {0x1D0FU, 0x2A5BU, 0x5A31U};
    const std::uint16_t pattern = (std::uint16_t) (sequence & 31U);
    std::array<std::uint8_t, k_transport_chunk_bytes> bytes{};
    for (std::size_t word = 0U; word < 700U; ++word) {
        std::uint16_t data;
        if (word == 0U) data = 0xD000U | stream;
        else if (word == 1U) data = 0xC000U | pattern;
        else if (word == 2U) data = 0xA000U | (stream << 5U) | pattern;
        else {
            data = static_cast<std::uint16_t>(
                seeds[stream] ^ (pattern << 8U) ^ static_cast<std::uint16_t>(word)
            );
        }
        bytes[word * 2U] = (std::uint8_t) data;
        bytes[word * 2U + 1U] = (std::uint8_t) (data >> 8U);
    }
    return bytes;
}

ChunkDescriptor descriptor(std::uint8_t stream, std::uint32_t sequence,
                           std::uint16_t epoch) {
    ChunkDescriptor result;
    result.stream_id = stream;
    result.sequence = sequence;
    result.capture_epoch = epoch;
    result.slot = (std::uint8_t) (sequence % 15U);
    result.payload_address = k_camera_sram_base + stream * k_camera_region_bytes +
                             result.slot * k_transport_chunk_bytes;
    result.flags = sequence == 0U ? k_chunk_flag_capture_start : 0U;
    result.frame_id = (std::uint8_t) ((sequence * 700U) / 701U);
    if ((sequence * 700U + 700U) / 701U != (sequence * 700U) / 701U) {
        result.flags |= k_chunk_flag_frame_end;
    }
    return result;
}

void record(BenchObserver& observer, const ChunkDescriptor& item,
            bool corrupt = false) {
    auto bytes = payload(item.stream_id, item.sequence);
    if (corrupt) bytes[42U] ^= 1U;
    TransportHeader fields;
    fields.stream_id = item.stream_id;
    fields.capture_epoch = item.capture_epoch;
    fields.sequence = item.sequence;
    fields.frame_id = item.frame_id;
    fields.frame_flags = item.flags;
    fields.payload_bytes = k_transport_chunk_bytes;
    std::array<std::uint8_t, k_transport_header_bytes> header{};
    protocol::ProtocolCodec::build_header(header, fields, bytes.data());
    observer.on_record_started(item, header.data(), header.size(), bytes.data());
}

}  // namespace

int main() {
    for (const std::uint32_t rate : {500000U, 38000000U, 40000000U, 48000000U, 60000000U}) {
        constexpr std::uint64_t numerator = 160000000ULL * 16ULL;
        const auto fraction = ft::bench::reduce_rate_fraction(
            (std::uint32_t) (numerator % rate), rate
        );
        assert(fraction.fits_registers());
        assert((std::uint64_t) fraction.remainder * rate ==
               (numerator % rate) * fraction.denominator);
    }
    const auto gcd_reduced = ft::bench::reduce_rate_fraction(256U, 512U);
    assert(gcd_reduced.remainder == 1U && gcd_reduced.denominator == 2U);
    assert(gcd_reduced.fits_registers());
    assert((ft::bench::RateFraction{254U, 255U}).fits_registers());
    assert(!(ft::bench::RateFraction{255U, 255U}).fits_registers());
    assert(!(ft::bench::RateFraction{1U, 256U}).fits_registers());
    assert(!ft::bench::reduce_rate_fraction(1U, 1000003U).fits_registers());
    assert(!ft::bench::reduce_rate_fraction(0U, 0U).fits_registers());
    std::array<std::uint32_t, 64U> registers{};
    HeadlessDiagnostics diagnostics{registers.data()};
    registers[HeadlessDiagnostics::SIGNATURE / 4U] = 0x484C0001U;
    assert(!diagnostics.valid());
    registers[HeadlessDiagnostics::SIGNATURE / 4U] = 0x484C0002U;
    assert(!diagnostics.valid());
    registers[HeadlessDiagnostics::SIGNATURE / 4U] = 0x484C0003U;
    assert(diagnostics.valid());
    registers[HeadlessDiagnostics::CYCLE / 4U] = 0x01000005U;
    for (unsigned int stream = 0U; stream < 3U; ++stream) {
        registers[(HeadlessDiagnostics::COMPLETED0 + stream * 4U) / 4U] = 1U;
        registers[(HeadlessDiagnostics::LAST_CYCLE0 + stream * 4U) / 4U] = 0x00FFFFFCU;
    }
    BenchObserver observer{HeadlessDiagnostics{registers.data()}};
    observer.reset();
    observer.set_frame_words({701U, 701U, 701U});
    observer.set_payload_validation(true, true, 1U);
    for (std::uint16_t epoch = 40000U; epoch < 40100U; ++epoch) {
        // Account correctly even when a new epoch stops before its first IRQ.
        observer.synchronize_epoch(epoch);
        for (std::uint8_t stream = 0U; stream < 3U; ++stream) {
            assert(observer.epoch_descriptors_for_stream(stream) == 0U);
            for (std::uint32_t sequence = 0U; sequence < 32U; ++sequence) {
                const auto item = descriptor(stream, sequence, epoch);
                observer.on_descriptor(item);
                record(observer, item);
            }
            assert(observer.epoch_descriptors_for_stream(stream) == 32U);
        }
    }
    assert(observer.passed());
    assert(observer.max_hw_completion_lag_cycles() == 9U);
    assert(observer.descriptors_for_stream(0U) == 3200U);
    observer.on_record_discarded(descriptor(0U, 0U, 40100U));
    assert(observer.passed());
    assert(observer.records_discarded() == 1U);
    assert(observer.records_failed() == 0U);

    observer.reset();
    observer.set_frame_words({701U, 701U, 701U});
    observer.set_payload_validation(true, false, 1U);
    const auto item = descriptor(0U, 0U, 1U);
    observer.on_descriptor(item);
    // Even a self-consistent software CRC of damaged data must fail the
    // independent host fixture used by the sustained-load observer.
    record(observer, item, true);
    assert(!observer.passed());
    std::cout << "BENCH_OBSERVER PASS: 100 epochs, independent payload/CRC, timestamp wrap\n";
}

