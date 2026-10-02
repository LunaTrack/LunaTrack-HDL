#pragma once

#include <array>
#include <cstddef>
#include <cstdint>

#include "bench/bench_payload_crc.hpp"
#include "bench/bench_mmio.hpp"
#include "transport/internal/transport_backend.hpp"

namespace ft::bench {

class BenchObserver final : public transport::internal::TransportObserver {
public:
    explicit BenchObserver(HeadlessDiagnostics diagnostics = HeadlessDiagnostics{})
        : diagnostics_(diagnostics) {}
    void reset();
    void begin_epoch();
    void synchronize_epoch(std::uint16_t epoch);
    void set_frame_words(const std::array<std::uint32_t, 3U>& values);
    void set_payload_validation(
        bool combine_enabled,
        bool full_bytes_enabled,
        std::uint32_t stride
    );

    void on_descriptor(
        const transport::ChunkDescriptor& descriptor
    ) override;
    void on_isr_timing(std::uint32_t entry_cycles, std::uint32_t exit_cycles) override;
    std::uint32_t max_isr_cycles() const { return max_isr_cycles_; }
    void on_record_started(
        const transport::ChunkDescriptor& descriptor,
        const std::uint8_t* header,
        std::size_t header_bytes,
        const std::uint8_t* payload
    ) override;
    void on_record_complete(
        const transport::ChunkDescriptor& descriptor,
        bool success,
        std::uint32_t completed_at_us
    ) override;
    void on_record_discarded(const transport::ChunkDescriptor& descriptor) override;

    bool passed() const;
    const char* failure() const;
    std::uint32_t descriptors() const;
    std::uint32_t records_started() const;
    std::uint32_t records_completed() const;
    std::uint32_t records_failed() const;
    std::uint32_t records_discarded() const { return records_discarded_; }
    std::uint32_t payload_checks() const;
    std::uint32_t last_descriptor_cycle() const;
    std::uint32_t last_complete_us() const;
    std::uint32_t max_descriptor_gap_cycles() const;
    std::uint32_t max_record_latency_us() const;
    std::uint32_t max_hw_completion_lag_cycles() const;
    std::uint32_t max_hw_descriptor_gap_cycles() const;
    std::uint32_t max_observer_callback_cycles() const;
    std::uint32_t descriptors_for_stream(std::uint8_t stream) const;
    std::uint32_t epoch_descriptors_for_stream(std::uint8_t stream) const;

private:
    void fail(const char* message);
    void finish_descriptor_timing(
        std::uint8_t stream,
        std::uint32_t entry_cycle
    );
    static std::uint32_t cycle_counter();

    std::array<std::uint32_t, 3U> frame_words_{};
    std::array<std::uint32_t, 3U> next_sequence_{};
    std::array<std::uint32_t, 3U> descriptors_by_stream_{};
    std::array<std::uint32_t, 3U> epoch_descriptors_by_stream_{};
    std::array<std::uint32_t, 3U> last_descriptor_cycle_by_stream_{};
    std::array<std::uint32_t, 3U> last_hw_descriptor_cycle_by_stream_{};
    bool combine_validation_ = false;
    bool full_bytes_validation_ = false;
    std::uint32_t payload_stride_ = 1U;
    bool passed_ = true;
    bool have_epoch_ = false;
    std::uint16_t observed_epoch_ = 0U;
    const char* failure_ = nullptr;
    std::uint32_t descriptors_ = 0U;
    std::uint32_t records_started_ = 0U;
    std::uint32_t records_completed_ = 0U;
    std::uint32_t records_failed_ = 0U;
    std::uint32_t records_discarded_ = 0U;
    std::uint32_t payload_checks_ = 0U;
    std::uint32_t last_descriptor_cycle_ = 0U;
    std::uint32_t last_complete_us_ = 0U;
    std::uint32_t max_descriptor_gap_cycles_ = 0U;
    std::uint32_t max_record_latency_us_ = 0U;
    std::uint32_t max_isr_cycles_ = 0U;
    std::uint32_t max_hw_completion_lag_cycles_ = 0U;
    std::uint32_t max_hw_descriptor_gap_cycles_ = 0U;
    std::uint32_t max_observer_callback_cycles_ = 0U;
    HeadlessDiagnostics diagnostics_{};
};

}  // namespace ft::bench
