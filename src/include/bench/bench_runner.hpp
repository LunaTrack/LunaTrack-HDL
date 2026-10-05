#pragma once

#include <array>
#include <cstddef>
#include <cstdint>

#include "bench/bench_backend.hpp"
#include "bench/bench_mmio.hpp"
#include "bench/bench_observer.hpp"
#include "bench/bench_rate.hpp"
#include "transport/transport_service.hpp"

namespace ft::bench {

class TransportBenchRunner final {
public:
    int run();

private:
    struct RateConfig {
        const char* name = "rate profile";
        std::uint32_t total_payload_bps = 38000000U;
        bool stream_skew = false;
        std::uint32_t seconds = 0U;
        bool optional = false;
        std::uint8_t max_chunks = 0U;
    };

    bool initialize_board();
    bool qualify_crc_paths();
    bool qualify_control_paths();
    bool configure(const RateConfig& config, std::uint32_t frame_halfwords);
    bool run_profile(const RateConfig& config, std::uint32_t frame_halfwords);
    bool run_epoch_lifecycle(std::uint32_t frame_halfwords);
    bool run_ready_windows(std::uint32_t frame_halfwords);
    bool run_fault_recovery(std::uint32_t frame_halfwords);
    bool start_and_wait(std::uint32_t timeout_ms);
    bool stop_and_wait(std::uint32_t timeout_ms);
    void service_for_ms(std::uint32_t milliseconds);
    void sample_metrics();
    bool wait_for_state(
        transport::CaptureState state,
        std::uint32_t timeout_ms,
        bool allow_fault_recovery = false
    );
    bool send_control(
        transport::ControlType type,
        std::uint16_t transaction,
        const std::uint8_t* payload,
        std::size_t payload_bytes,
        bool corrupt_crc = false
    );
    bool reply_type(transport::ControlType expected) const;
    void report(const char* name, bool passed, bool optional = false);
    static std::uint32_t crc_combine_fixed(
        std::uint32_t first,
        std::uint32_t second,
        std::size_t second_bytes
    );

    transport::internal::TransportBackend& sdk_backend_ =
        transport::internal::sdk_transport_backend();
    BenchSdkBackend backend_{sdk_backend_};
    BenchObserver observer_{};
    transport::TransportService service_{backend_, &observer_};
    HeadlessProducerRegisters producer_registers_{};
    bool initialized_ = false;
    bool suite_failed_ = false;
    std::array<std::uint32_t, 3U> pending_highwater_{};
    std::array<std::uint32_t, 3U> last_stop_completed_{};
    std::array<std::uint32_t, 3U> last_stop_running_completed_{};
    std::array<std::uint32_t, 3U> last_stop_enqueued_{};
    bool last_stop_loss_check_passed_ = false;
};

}  // namespace ft::bench
