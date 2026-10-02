#include "bench/bench_observer.hpp"

#include "transport/protocol/protocol_codec.hpp"

#ifdef FT_BENCH_NATIVE_TEST
#include <chrono>
#endif

namespace ft::bench {

void BenchObserver::on_isr_timing(
    std::uint32_t entry_cycles,
    std::uint32_t exit_cycles
) {
    const std::uint32_t elapsed = exit_cycles - entry_cycles;
    if (elapsed > max_isr_cycles_) max_isr_cycles_ = elapsed;
}
namespace {

constexpr std::uint16_t k_lfsr_seed[3U] = {0x1D0FU, 0x2A5BU, 0x5A31U};

std::uint32_t crc_shift_1400(std::uint32_t value) {
    std::uint32_t result = 0U;
    for (unsigned int bit = 0U; bit < 32U; ++bit) {
        if ((value & (1UL << bit)) != 0U) result ^= k_crc_shift1400[bit];
    }
    return result;
}

std::uint32_t combine_fixed_1400(
    std::uint32_t first,
    std::uint32_t second
) {
    return crc_shift_1400(first) ^ second;
}

std::uint16_t next_lfsr(std::uint16_t value) {
    const std::uint16_t feedback = static_cast<std::uint16_t>(
        ((value >> 15U) ^ (value >> 13U) ^
         (value >> 12U) ^ (value >> 10U)) & 1U
    );
    return static_cast<std::uint16_t>((value << 1U) | feedback);
}

std::uint16_t expected_word(
    std::uint8_t stream,
    std::uint8_t pattern,
    std::size_t word,
    std::uint16_t& lfsr
) {
    std::uint16_t value = lfsr;
    if (word == 0U) value = static_cast<std::uint16_t>(0xD000U | stream);
    else if (word == 1U) value = static_cast<std::uint16_t>(0xC000U | pattern);
    else if (word == 2U) {
        value = static_cast<std::uint16_t>(
            0xA000U | (static_cast<std::uint16_t>(stream) << 5U) | pattern
        );
    }
    lfsr = next_lfsr(lfsr);
    return value;
}

}  // namespace

void BenchObserver::reset() {
    max_isr_cycles_ = 0U;
    frame_words_.fill(0U);
    next_sequence_.fill(0U);
    descriptors_by_stream_.fill(0U);
    epoch_descriptors_by_stream_.fill(0U);
    last_descriptor_cycle_by_stream_.fill(0U);
    last_hw_descriptor_cycle_by_stream_.fill(0U);
    combine_validation_ = false;
    full_bytes_validation_ = false;
    payload_stride_ = 1U;
    passed_ = true;
    have_epoch_ = false;
    observed_epoch_ = 0U;
    failure_ = nullptr;
    descriptors_ = 0U;
    records_started_ = 0U;
    records_completed_ = 0U;
    records_failed_ = 0U;
    records_discarded_ = 0U;
    payload_checks_ = 0U;
    last_descriptor_cycle_ = 0U;
    last_complete_us_ = 0U;
    max_descriptor_gap_cycles_ = 0U;
    max_record_latency_us_ = 0U;
    max_hw_completion_lag_cycles_ = 0U;
    max_hw_descriptor_gap_cycles_ = 0U;
    max_observer_callback_cycles_ = 0U;
}

void BenchObserver::begin_epoch() {
    next_sequence_.fill(0U);
    epoch_descriptors_by_stream_.fill(0U);
    have_epoch_ = false;
}

void BenchObserver::synchronize_epoch(std::uint16_t epoch) {
    if (have_epoch_ && observed_epoch_ == epoch) return;
    next_sequence_.fill(0U);
    epoch_descriptors_by_stream_.fill(0U);
    observed_epoch_ = epoch;
    have_epoch_ = true;
}

void BenchObserver::set_frame_words(
    const std::array<std::uint32_t, 3U>& values
) {
    frame_words_ = values;
}

void BenchObserver::set_payload_validation(
    bool combine_enabled,
    bool full_bytes_enabled,
    std::uint32_t stride
) {
    combine_validation_ = combine_enabled;
    full_bytes_validation_ = full_bytes_enabled;
    payload_stride_ = stride == 0U ? 1U : stride;
}

void BenchObserver::on_descriptor(
    const transport::ChunkDescriptor& descriptor
) {
    const std::uint32_t entry_cycle = cycle_counter();
    ++descriptors_;
    last_descriptor_cycle_ = entry_cycle;

    if (descriptor.stream_id >= frame_words_.size()) {
        fail("descriptor stream id out of range");
        finish_descriptor_timing(0xFFU, entry_cycle);
        return;
    }
    synchronize_epoch(descriptor.capture_epoch);
    if (descriptor.slot >= transport::k_camera_chunk_count) {
        fail("descriptor ring slot out of range");
    }
    if (descriptor.sequence != next_sequence_[descriptor.stream_id]) {
        fail("descriptor sequence discontinuity");
    }
    next_sequence_[descriptor.stream_id] = descriptor.sequence + 1U;
    ++descriptors_by_stream_[descriptor.stream_id];
    ++epoch_descriptors_by_stream_[descriptor.stream_id];
    const std::uint32_t hw_entry_cycle = diagnostics_.read(
        HeadlessDiagnostics::CYCLE
    );
    if (epoch_descriptors_by_stream_[descriptor.stream_id] > 1U) {
        const std::uint32_t gap = hw_entry_cycle -
            last_hw_descriptor_cycle_by_stream_[descriptor.stream_id];
        if (gap > max_hw_descriptor_gap_cycles_) {
            max_hw_descriptor_gap_cycles_ = gap;
        }
    }
    last_hw_descriptor_cycle_by_stream_[descriptor.stream_id] = hw_entry_cycle;
    const std::uint32_t previous =
        last_descriptor_cycle_by_stream_[descriptor.stream_id];
    if (epoch_descriptors_by_stream_[descriptor.stream_id] > 1U) {
        const std::uint32_t gap = last_descriptor_cycle_ - previous;
        if (gap > max_descriptor_gap_cycles_) max_descriptor_gap_cycles_ = gap;
    }
    last_descriptor_cycle_by_stream_[descriptor.stream_id] = last_descriptor_cycle_;
    const std::uintptr_t expected_address =
        static_cast<std::uintptr_t>(transport::k_camera_sram_base) +
        static_cast<std::uintptr_t>(descriptor.stream_id) *
            transport::k_camera_region_bytes +
        static_cast<std::uintptr_t>(descriptor.slot) *
            transport::k_transport_chunk_bytes;
    if (descriptor.payload_address != expected_address) {
        fail("descriptor SRAM address mismatch");
    }
    if (descriptor.slot !=
        static_cast<std::uint8_t>(descriptor.sequence % transport::k_camera_chunk_count)) {
        fail("descriptor ring slot/sequence mismatch");
    }
    const bool capture_start =
        (descriptor.flags & transport::k_chunk_flag_capture_start) != 0U;
    if (capture_start != (descriptor.sequence == 0U)) {
        fail("capture-start flag mismatch");
    }
    const std::uint32_t words = frame_words_[descriptor.stream_id];
    if (words == 0U) {
        finish_descriptor_timing(descriptor.stream_id, entry_cycle);
        return;
    }
    const std::uint64_t start_word =
        static_cast<std::uint64_t>(descriptor.sequence) * 700ULL;
    const std::uint64_t end_word = start_word + 700ULL;
    const std::uint8_t expected_frame = (std::uint8_t) (
        (start_word / words) & 0xFFU
    );
    const bool expected_end = (end_word / words) != (start_word / words);
    if (descriptor.frame_id != expected_frame) {
        fail("descriptor frame id mismatch");
    }
    if ((descriptor.flags & transport::k_chunk_flag_frame_end) != 0U &&
        !expected_end) {
        fail("unexpected descriptor frame end");
    }
    if ((descriptor.flags & transport::k_chunk_flag_frame_end) == 0U &&
        expected_end) {
        fail("missing descriptor frame end");
    }
    finish_descriptor_timing(descriptor.stream_id, entry_cycle);
}

void BenchObserver::on_record_started(
    const transport::ChunkDescriptor& descriptor,
    const std::uint8_t* header,
    std::size_t header_bytes,
    const std::uint8_t* payload
) {
    ++records_started_;
    if (header_bytes != transport::k_transport_header_bytes) {
        fail("record header length mismatch");
        return;
    }
    if (
        transport::protocol::ProtocolCodec::read_le16(header + 0U) !=
            transport::k_transport_magic ||
        header[2] != transport::k_transport_version ||
        header[3] != descriptor.stream_id ||
        transport::protocol::ProtocolCodec::read_le16(header + 4U) !=
            descriptor.capture_epoch ||
        transport::protocol::ProtocolCodec::read_le32(header + 8U) !=
            descriptor.sequence ||
        transport::protocol::ProtocolCodec::read_le16(header + 12U) !=
            transport::k_transport_chunk_bytes ||
        header[14] != descriptor.frame_id ||
        header[15] != descriptor.flags
    ) {
        fail("record descriptor/header mismatch");
    }

    if (combine_validation_ &&
        (descriptor.sequence % payload_stride_) == 0U) {
        const std::uint8_t stream = descriptor.stream_id;
        const std::uint8_t pattern = (std::uint8_t) (
            descriptor.sequence % 32U
        );
        const std::uint32_t payload_crc =
            stream < 3U ? k_payload_crc[stream][pattern] : 0U;
        const std::uint32_t metadata_crc =
            transport::protocol::ProtocolCodec::crc32_ieee(
                header,
                transport::k_transport_metadata_bytes
            );
        if (
            stream >= 3U ||
            combine_fixed_1400(metadata_crc, payload_crc) !=
                transport::protocol::ProtocolCodec::read_le32(
                    header + transport::k_transport_crc_offset
                )
        ) {
            fail("fixed payload CRC combine mismatch");
        }
        ++payload_checks_;
    }
    if (
        full_bytes_validation_ &&
        (descriptor.sequence % payload_stride_) == 0U
    ) {
        if (descriptor.stream_id >= 3U) {
            fail("full payload stream out of range");
        } else {
            std::uint16_t lfsr = static_cast<std::uint16_t>(
                k_lfsr_seed[descriptor.stream_id] ^
                (static_cast<std::uint16_t>(descriptor.sequence % 32U) << 8U)
            );
            for (std::size_t word = 0U; word < 700U; ++word) {
                const std::uint16_t expected = expected_word(
                    descriptor.stream_id,
                    static_cast<std::uint8_t>(descriptor.sequence % 32U),
                    word,
                    lfsr
                );
                const std::size_t offset = word * 2U;
                if (payload[offset] != static_cast<std::uint8_t>(expected) ||
                    payload[offset + 1U] !=
                        static_cast<std::uint8_t>(expected >> 8U)) {
                    fail("independent LFSR payload mismatch");
                    break;
                }
            }
            ++payload_checks_;
        }
    }
}

void BenchObserver::on_record_discarded(const transport::ChunkDescriptor& descriptor) {
    (void) descriptor;
    ++records_discarded_;
}

void BenchObserver::on_record_complete(
    const transport::ChunkDescriptor& descriptor,
    bool success,
    std::uint32_t completed_at_us
) {
    (void) descriptor;
    ++records_completed_;
    last_complete_us_ = completed_at_us;
    const std::uint32_t latency = completed_at_us - descriptor.queued_at_us;
    if (latency > max_record_latency_us_) max_record_latency_us_ = latency;
    if (!success) ++records_failed_;
    if (!success) fail("transport record failed");
}

bool BenchObserver::passed() const {
    return passed_;
}

std::uint32_t BenchObserver::epoch_descriptors_for_stream(
    std::uint8_t stream
) const {
    return epoch_descriptors_by_stream_[stream];
}

const char* BenchObserver::failure() const {
    return failure_ == nullptr ? "unknown bench failure" : failure_;
}

std::uint32_t BenchObserver::descriptors() const {
    return descriptors_;
}

std::uint32_t BenchObserver::records_started() const {
    return records_started_;
}

std::uint32_t BenchObserver::records_completed() const {
    return records_completed_;
}

std::uint32_t BenchObserver::records_failed() const {
    return records_failed_;
}

std::uint32_t BenchObserver::payload_checks() const {
    return payload_checks_;
}

std::uint32_t BenchObserver::last_descriptor_cycle() const {
    return last_descriptor_cycle_;
}

std::uint32_t BenchObserver::last_complete_us() const {
    return last_complete_us_;
}

std::uint32_t BenchObserver::max_descriptor_gap_cycles() const {
    return max_descriptor_gap_cycles_;
}

std::uint32_t BenchObserver::max_record_latency_us() const {
    return max_record_latency_us_;
}

std::uint32_t BenchObserver::max_hw_completion_lag_cycles() const {
    return max_hw_completion_lag_cycles_;
}

std::uint32_t BenchObserver::max_hw_descriptor_gap_cycles() const {
    return max_hw_descriptor_gap_cycles_;
}

std::uint32_t BenchObserver::max_observer_callback_cycles() const {
    return max_observer_callback_cycles_;
}

std::uint32_t BenchObserver::descriptors_for_stream(std::uint8_t stream) const {
    return stream < descriptors_by_stream_.size() ?
        descriptors_by_stream_[stream] : 0U;
}

void BenchObserver::fail(const char* message) {
    if (passed_) failure_ = message;
    passed_ = false;
}

void BenchObserver::finish_descriptor_timing(
    std::uint8_t stream,
    std::uint32_t entry_cycle
) {
    const std::uint32_t exit_cycle = cycle_counter();
    const std::uint32_t duration = exit_cycle - entry_cycle;
    if (duration > max_observer_callback_cycles_) {
        max_observer_callback_cycles_ = duration;
    }
    if (stream >= 3U || diagnostics_.completed(stream) == 0U) return;
    const std::uint32_t latest_hw_cycle = diagnostics_.read(
        static_cast<HeadlessDiagnostics::Offset>(
            HeadlessDiagnostics::LAST_CYCLE0 + stream * 4U
        )
    );
    const std::uint32_t now_hw_cycle = diagnostics_.read(
        HeadlessDiagnostics::CYCLE
    );
    const std::uint32_t lag = (now_hw_cycle - latest_hw_cycle) & 0x00FFFFFFU;
    if (lag > max_hw_completion_lag_cycles_) {
        max_hw_completion_lag_cycles_ = lag;
    }
}

std::uint32_t BenchObserver::cycle_counter() {
#ifdef FT_BENCH_NATIVE_TEST
    // Native tests validate accounting/payloads, not AG32 cycle timing.
    return (std::uint32_t) std::chrono::steady_clock::now().time_since_epoch().count();
#else
    std::uint32_t value = 0U;
    asm volatile("csrr %0, mcycle" : "=r" (value));
    return value;
#endif
}

}  // namespace ft::bench
