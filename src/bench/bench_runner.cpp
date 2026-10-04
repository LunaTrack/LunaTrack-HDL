#include "bench/bench_runner.hpp"
#include "bench/bench_rate_fraction.hpp"

#include <board.h>
#include <system.h>
#include <util.h>

#include "clock/xclk_controller.hpp"
#include "transport/protocol/cobs_codec.hpp"
#include "transport/protocol/protocol_codec.hpp"

#ifndef BENCH_LOAD_SECONDS
#define BENCH_LOAD_SECONDS 300U
#endif
#ifndef BENCH_EXPLORE_SECONDS
#define BENCH_EXPLORE_SECONDS 60U
#endif
#ifndef BENCH_EPOCH_REPEATS
#define BENCH_EPOCH_REPEATS 100U
#endif

namespace ft::bench {
namespace {

constexpr std::uint32_t k_default_frame_words = 15833U;
constexpr std::uint32_t k_start_timeout_ms = 5000U;
constexpr std::uint32_t k_stop_timeout_ms = 12000U;

std::uint32_t matrix_times(
    const std::array<std::uint32_t, 32U>& matrix,
    std::uint32_t value
) {
    std::uint32_t result = 0U;
    for (unsigned int bit = 0U; bit < 32U; ++bit) {
        if ((value & (1UL << bit)) != 0U) result ^= matrix[bit];
    }
    return result;
}

void matrix_square(
    std::array<std::uint32_t, 32U>& square,
    const std::array<std::uint32_t, 32U>& matrix
) {
    for (unsigned int bit = 0U; bit < 32U; ++bit) {
        square[bit] = matrix_times(matrix, matrix[bit]);
    }
}

}  // namespace

int TransportBenchRunner::run() {
    if (!initialize_board()) return 1;
    if (!qualify_crc_paths()) {
        report("CRC hardware qualification", false);
        return 1;
    }
    if (!qualify_control_paths()) {
        report("UART control framing", false);
        return 1;
    }

    const RateConfig sustained[] = {
        {"38Mbps balanced", 38000000U, false, BENCH_LOAD_SECONDS, false, false},
        {"38Mbps 2:1:1", 38000000U, true, BENCH_LOAD_SECONDS, false, false},
        {"40Mbps balanced", 40000000U, false, BENCH_LOAD_SECONDS, false, false},
        {"40Mbps 2:1:1", 40000000U, true, BENCH_LOAD_SECONDS, false, false},
        {"48Mbps exploratory", 48000000U, false, BENCH_EXPLORE_SECONDS, true, false},
        {"60Mbps exploratory", 60000000U, true, BENCH_EXPLORE_SECONDS, true, false},
        {"500kbps full-byte", 500000U, false, BENCH_EXPLORE_SECONDS, false, false},
        {"38Mbps average burst", 60000000U, false, BENCH_LOAD_SECONDS, false, true},
    };
    for (const RateConfig& profile : sustained) {
        if (!run_profile(profile, k_default_frame_words) &&
            !profile.exploratory) {
            suite_failed_ = true;
        }
    }
    const RateConfig frame_boundary_profiles[] = {
        {"500kbps frame701", 500000U, false, BENCH_EXPLORE_SECONDS, false, false},
        {"500kbps frame1400", 500000U, false, BENCH_EXPLORE_SECONDS, false, false},
        {"500kbps frame1399", 500000U, false, BENCH_EXPLORE_SECONDS, false, false},
    };
    const std::uint32_t boundary_words[] = {701U, 1400U, 1399U};
    for (std::size_t index = 0U; index < 3U; ++index) {
        if (!run_profile(frame_boundary_profiles[index], boundary_words[index])) {
            suite_failed_ = true;
        }
    }

    if (!run_epoch_lifecycle(k_default_frame_words)) suite_failed_ = true;
    if (!run_ready_windows(k_default_frame_words)) suite_failed_ = true;
    if (!run_fault_recovery(k_default_frame_words)) suite_failed_ = true;

    if (suite_failed_) {
        dbg_printf("TRANSPORT BENCH FAIL: mandatory AG32_LOCAL checks\n");
        while (true) {}
    }
    dbg_printf("TRANSPORT BENCH PASS: AG32_LOCAL transport lifecycle\n");
    return 0;
}

bool TransportBenchRunner::initialize_board() {
    if (initialized_) return true;
    board_init();
    const clock::XclkStatus xclk = clock::XclkController{}.configure(20U);
    if (xclk != clock::XclkStatus::OK) {
        report("XCLK 20MHz", false);
        return false;
    }

    service_.initialize();
    backend_.set_ready_override(true, true);
    initialized_ = true;
    std::uint8_t byte = 0U;
    while (sdk_backend_.uart_receive(byte)) {}
    if (!diagnostics_.valid()) {
        report("headless diagnostic signature", false);
        return false;
    }
    report("headless diagnostic signature", true);
    return true;
}

bool TransportBenchRunner::qualify_crc_paths() {
    std::array<std::uint8_t, 1401U> payload{};
    for (std::size_t index = 0U; index < payload.size(); ++index) {
        payload[index] = static_cast<std::uint8_t>(index * 37U + 11U);
    }

    const std::uint8_t empty = 0U;
    std::uint32_t actual = 0U;
    if (!service_.crc32_hardware_qualification(
            &empty, 0U, 0x00000000U, actual)) return false;

    const std::uint8_t text[] = "123456789";
    if (!service_.crc32_hardware_qualification(
            text, sizeof(text) - 1U, 0xCBF43926U, actual)) return false;

    std::array<std::uint8_t, 257U> all_zero{};
    const std::uint32_t zero_crc = transport::protocol::ProtocolCodec::crc32_ieee(
        all_zero.data(), all_zero.size()
    );
    if (!service_.crc32_hardware_qualification(
            all_zero.data(), all_zero.size(), zero_crc, actual)) return false;

    std::array<std::uint8_t, 257U> all_ff{};
    all_ff.fill(0xFFU);
    const std::uint32_t ff_crc = transport::protocol::ProtocolCodec::crc32_ieee(
        all_ff.data(), all_ff.size()
    );
    if (!service_.crc32_hardware_qualification(
            all_ff.data(), all_ff.size(), ff_crc, actual)) return false;

    std::array<std::uint8_t, 64U> walking{};
    for (std::size_t index = 0U; index < walking.size(); ++index) {
        walking[index] = static_cast<std::uint8_t>(1U << (index & 7U));
    }
    const std::size_t walking_lengths[] = {1U, 2U, 3U, 7U, 15U, 31U, 63U};
    for (const std::size_t length : walking_lengths) {
        const std::uint32_t expected_walking =
            transport::protocol::ProtocolCodec::crc32_ieee(walking.data(), length);
        if (!service_.crc32_hardware_qualification(
                walking.data(), length, expected_walking, actual)) return false;
    }

    const std::uint32_t arbitrary = transport::protocol::ProtocolCodec::crc32_ieee(
        payload.data(), 37U
    );
    if (!service_.crc32_hardware_qualification(
            payload.data(), 37U, arbitrary, actual)) return false;

    const std::uint32_t aligned = transport::protocol::ProtocolCodec::crc32_ieee(
        payload.data(), 1400U
    );
    if (!service_.crc32_hardware_qualification(
            payload.data(), 1400U, aligned, actual)) return false;

    const std::uint32_t misaligned = transport::protocol::ProtocolCodec::crc32_ieee(
        payload.data() + 1U, 1400U
    );
    if (!service_.crc32_hardware_qualification(
            payload.data() + 1U, 1400U, misaligned, actual)) return false;
    for (const std::size_t length : {1399U, 1400U, 1401U}) {
        const std::uint32_t tail_crc = transport::protocol::ProtocolCodec::crc32_ieee(
            payload.data(), length
        );
        if (!service_.crc32_hardware_qualification(
                payload.data(), length, tail_crc, actual)) return false;
    }

    std::array<std::uint8_t, 16U> metadata{};
    for (std::size_t index = 0U; index < metadata.size(); ++index) {
        metadata[index] = static_cast<std::uint8_t>(0xA0U + index);
    }
    std::array<std::uint8_t, 1416U> complete{};
    for (std::size_t index = 0U; index < metadata.size(); ++index) {
        complete[index] = metadata[index];
    }
    for (std::size_t index = 0U; index < 1400U; ++index) {
        complete[16U + index] = payload[index];
    }
    const std::uint32_t expected = crc_combine_fixed(
        transport::protocol::ProtocolCodec::crc32_ieee(metadata.data(), metadata.size()),
        transport::protocol::ProtocolCodec::crc32_ieee(payload.data(), 1400U),
        1400U
    );
    if (expected != transport::protocol::ProtocolCodec::crc32_ieee(
            complete.data(), complete.size())) return false;
    if (!service_.crc32_hardware_qualification(
            complete.data(), complete.size(), expected, actual)) return false;
    backend_.start_crc(
        metadata.data(), metadata.size(), payload.data(), 1400U
    );
    transport::BackendPoll crc_poll = transport::BackendPoll::PENDING;
    for (unsigned int attempt = 0U; attempt < 1000U; ++attempt) {
        crc_poll = backend_.poll_crc(actual);
        if (crc_poll != transport::BackendPoll::PENDING) break;
    }
    if (crc_poll != transport::BackendPoll::DONE || actual != expected) {
        return false;
    }

    transport::TransportHeader fields;
    fields.stream_id = 0U;
    fields.capture_epoch = 1U;
    fields.sequence = 0U;
    fields.payload_bytes = transport::k_transport_chunk_bytes;
    fields.frame_id = 0U;
    fields.frame_flags = transport::k_chunk_flag_capture_start;
    std::array<std::uint8_t, transport::k_transport_record_bytes> record{};
    if (!transport::protocol::ProtocolCodec::build_record(
            record, fields, payload.data()) ||
        !transport::protocol::ProtocolCodec::validate_record(
            record.data(), record.size())) return false;

    report("CRC hardware qualification", true);
    return true;
}

bool TransportBenchRunner::qualify_control_paths() {
    backend_.clear_uart_capture();
    if (!send_control(transport::ControlType::HELLO, 0x1001U, nullptr, 0U)) {
        return false;
    }
    if (!reply_type(transport::ControlType::ACK)) return false;

    backend_.clear_uart_capture();
    if (!send_control(
            transport::ControlType::HELLO, 0x1001U, nullptr, 0U)) return false;
    if (!reply_type(transport::ControlType::ACK)) return false;

    std::array<std::uint8_t, 1U> configure_payload{{1U}};
    backend_.clear_uart_capture();
    if (!send_control(
            transport::ControlType::CONFIGURE_CAPTURE,
            0x1002U,
            configure_payload.data(),
            configure_payload.size())) return false;
    if (!reply_type(transport::ControlType::NACK)) return false;

    const std::uint32_t crc_errors = service_.status().control_crc_errors;
    backend_.clear_uart_capture();
    if (!send_control(
            transport::ControlType::STATUS,
            0x1003U,
            nullptr,
            0U,
            true)) return false;
    if (service_.status().control_crc_errors <= crc_errors) return false;

    const std::uint32_t format_errors = service_.status().control_format_errors;
    const std::uint8_t malformed[] = {0x02U, 0x00U};
    backend_.inject_uart(malformed, sizeof(malformed));
    const std::uint8_t delimiter = 0U;
    backend_.inject_uart(&delimiter, 1U);
    service_.poll();
    if (service_.status().control_format_errors <= format_errors) return false;
    report("UART control framing", true);
    return true;
}

bool TransportBenchRunner::configure(
    const RateConfig& config,
    std::uint32_t frame_words
) {
    if (!diagnostics_.stopped() || !backend_.capture_stopped()) return false;
    const std::uint32_t rate = config.bits_per_second;
    if (rate == 0U || rate > 60000000U) return false;
    if (frame_words < 700U || frame_words > 65535U) return false;
    const std::uint64_t numerator =
        static_cast<std::uint64_t>(SYS_GetPLLFreq()) * 16ULL;
    const std::uint64_t period = numerator / rate;
    if (!HeadlessDiagnostics::valid_cadence_cycles(period)) return false;
    const RateFraction fraction = reduce_rate_fraction(
        (std::uint32_t) (numerator % rate), rate
    );
    if (!fraction.fits_registers()) return false;

    const std::uint32_t cadence_reload = HeadlessDiagnostics::encode_cadence_reload(
        static_cast<std::uint32_t>(period)
    );
    diagnostics_.write(HeadlessDiagnostics::CADENCE_RELOAD, cadence_reload);
    diagnostics_.write(
        HeadlessDiagnostics::RATE_REMAINDER,
        fraction.remainder
    );
    diagnostics_.write(HeadlessDiagnostics::RATE_DENOMINATOR, fraction.denominator);
    diagnostics_.write(
        HeadlessDiagnostics::STREAM_SKEW,
        config.stream_skew ? 1U : 0U
    );
    const std::uint32_t frame_last = HeadlessDiagnostics::encode_frame_last(frame_words);
    diagnostics_.write(HeadlessDiagnostics::FRAME_LAST0, frame_last);
    diagnostics_.write(HeadlessDiagnostics::FRAME_LAST1, frame_last);
    diagnostics_.write(HeadlessDiagnostics::FRAME_LAST2, frame_last);
    const std::uint32_t burst_window = config.burst ?
        SYS_GetPLLFreq() / 50U : 0U;
    if (burst_window > 0x3FFFFFU) return false;
    const std::uint32_t burst_active = config.burst ?
        static_cast<std::uint32_t>(
            static_cast<std::uint64_t>(burst_window) * 38000000ULL / rate
        ) : 0U;
    diagnostics_.write(
        HeadlessDiagnostics::BURST_WINDOW_LAST,
        HeadlessDiagnostics::encode_burst_last(burst_window)
    );
    diagnostics_.write(
        HeadlessDiagnostics::BURST_ACTIVE_LAST,
        HeadlessDiagnostics::encode_burst_last(burst_active)
    );
    diagnostics_.write(HeadlessDiagnostics::MAX_CHUNKS, 0U);

    observer_.reset();
    backend_.reset_timing();
    observer_.set_frame_words({frame_words, frame_words, frame_words});
    observer_.set_payload_validation(
        true,
        rate <= 1000000U,
        1U
    );
    pending_highwater_.fill(0U);
    last_stop_completed_.fill(0U);
    last_stop_enqueued_.fill(0U);
    last_stop_cycle_ = 0U;
    return diagnostics_.read(HeadlessDiagnostics::CADENCE_RELOAD) == cadence_reload &&
           diagnostics_.read(HeadlessDiagnostics::RATE_REMAINDER) == fraction.remainder &&
           diagnostics_.read(HeadlessDiagnostics::RATE_DENOMINATOR) == fraction.denominator;
}

bool TransportBenchRunner::run_profile(
    const RateConfig& config,
    std::uint32_t frame_words
) {
    if (!configure(config, frame_words)) {
        report("profile configuration", false, config.exploratory);
        return config.exploratory;
    }
    const std::array<std::uint32_t, 3U> before = {
        diagnostics_.completed(0U),
        diagnostics_.completed(1U),
        diagnostics_.completed(2U),
    };
    const transport::TransportStatus status_before = service_.status();
    if (!start_and_wait(k_start_timeout_ms)) {
        report("profile start", false, config.exploratory);
        return config.exploratory;
    }
    const std::uint32_t capture_started_ms = UTIL_GetTick();
    service_for_ms(config.seconds * 1000U);
    const std::uint32_t capture_elapsed_ms = UTIL_GetTick() - capture_started_ms;
    const bool stopped = stop_and_wait(k_stop_timeout_ms);
    bool per_stream_complete = true;
    for (std::uint8_t stream = 0U; stream < 3U; ++stream) {
        if (last_stop_completed_[stream] < before[stream] ||
            last_stop_completed_[stream] - before[stream] >
                last_stop_enqueued_[stream]) {
            per_stream_complete = false;
        }
    }
    const bool progress = last_stop_completed_[0] > before[0] ||
                          last_stop_completed_[1] > before[1] ||
                          last_stop_completed_[2] > before[2];
    const std::uint64_t next_same_chunk_interval =
        (static_cast<std::uint64_t>(diagnostics_.read(
            HeadlessDiagnostics::CADENCE_RELOAD
        )) + 1ULL) * 700ULL * (config.stream_skew ? 2ULL : 3ULL);
    const bool timing_bound =
        (std::uint64_t) observer_.max_hw_completion_lag_cycles() +
            observer_.max_isr_cycles() < next_same_chunk_interval;
    const transport::TransportStatus status_after = service_.status();
    const bool zero_errors =
        status_after.crc_errors == status_before.crc_errors &&
        status_after.dma_errors == status_before.dma_errors &&
        status_after.spi_errors == status_before.spi_errors &&
        status_after.queue_overruns == status_before.queue_overruns &&
        status_after.source_overruns == status_before.source_overruns &&
        status_after.lifecycle_timeouts == status_before.lifecycle_timeouts;
    const bool pass = stopped && progress && observer_.passed() &&
                      per_stream_complete && timing_bound && zero_errors &&
                      service_.status().capture_state == transport::CaptureState::STOPPED;
    std::array<std::uint32_t, 3U> discarded_tail{};
    for (std::uint8_t stream = 0U; stream < 3U; ++stream) {
        const std::uint32_t completed_delta =
            last_stop_completed_[stream] >= before[stream] ?
                last_stop_completed_[stream] - before[stream] : 0U;
        discarded_tail[stream] = last_stop_enqueued_[stream] > completed_delta ?
            last_stop_enqueued_[stream] - completed_delta : 0U;
    }
    report(config.name, pass, config.exploratory);
    const std::uint64_t produced_chunks =
        (std::uint64_t) last_stop_completed_[0] +
        last_stop_completed_[1] + last_stop_completed_[2];
    const std::uint64_t payload_bits_per_chunk =
        transport::k_transport_chunk_bytes * 8ULL;
    const std::uint32_t measured_rate = capture_elapsed_ms != 0U ?
        (std::uint32_t) (produced_chunks * payload_bits_per_chunk * 1000ULL /
                        capture_elapsed_ms) : 0U;
    dbg_printf("AG32_LOCAL measured complete-chunk payload rate=%u bps elapsed=%u ms\n",
               measured_rate, capture_elapsed_ms);
    dbg_printf("AG32_LOCAL errors: CRC=%u DMA=%u SPI=%u queue=%u source=%u timeout=%u\n",
               status_after.crc_errors - status_before.crc_errors,
               status_after.dma_errors - status_before.dma_errors,
               status_after.spi_errors - status_before.spi_errors,
               status_after.queue_overruns - status_before.queue_overruns,
               status_after.source_overruns - status_before.source_overruns,
               status_after.lifecycle_timeouts - status_before.lifecycle_timeouts);
    dbg_printf("AG32_LOCAL peripheral timing: CRC=%u us WRDMA=%u us WR_DONE=%u us\n",
               backend_.max_crc_us(), backend_.max_spi_us(), backend_.max_wrdone_us());
    dbg_printf(
        "AG32_LOCAL %s metrics: enq=%u/%u/%u complete=%u/%u/%u "
        "highwater=%u/%u/%u max_gap=%u max_hw_gap=%u "
        "max_latency_us=%u stop_cycle=%u\n",
        config.name,
        last_stop_enqueued_[0],
        last_stop_enqueued_[1],
        last_stop_enqueued_[2],
        last_stop_completed_[0], last_stop_completed_[1], last_stop_completed_[2],
        pending_highwater_[0], pending_highwater_[1], pending_highwater_[2],
        observer_.max_descriptor_gap_cycles(),
        observer_.max_hw_descriptor_gap_cycles(),
        observer_.max_record_latency_us(),
        last_stop_cycle_
    );
    dbg_printf(
        "AG32_LOCAL %s timing: mmio_completion_lag=%u "
        "observer_callback=%u full_isr=%u\n",
        config.name,
        observer_.max_hw_completion_lag_cycles(),
        observer_.max_observer_callback_cycles(),
        observer_.max_isr_cycles()
    );
    dbg_printf(
        "AG32_LOCAL %s stop-tail: discarded=%u/%u/%u\n",
        config.name,
        discarded_tail[0], discarded_tail[1], discarded_tail[2]
    );
    if (!pass && !config.exploratory) suite_failed_ = true;
    if (config.exploratory &&
        service_.status().capture_state != transport::CaptureState::STOPPED) {
        backend_.clear_fault_injections();
        const bool recovered = service_.request_restart() && wait_for_state(
            transport::CaptureState::RUNNING, k_start_timeout_ms, true
        ) && stop_and_wait(k_stop_timeout_ms);
        report("exploratory recovery", recovered);
        if (!recovered) {
            suite_failed_ = true;
            return false;
        }
    }
    return pass || config.exploratory;
}

bool TransportBenchRunner::run_epoch_lifecycle(std::uint32_t frame_words) {
    const RateConfig config{"38Mbps lifecycle", 38000000U, false, 0U, false, false};
    if (!configure(config, frame_words)) return false;
    for (std::uint32_t epoch = 0U; epoch < BENCH_EPOCH_REPEATS; ++epoch) {
        observer_.begin_epoch();
        if (!start_and_wait(k_start_timeout_ms)) {
            report("100 epoch start-stop lifecycle", false);
            return false;
        }
        service_for_ms(20U);
        const bool first_epoch_has_data =
            observer_.epoch_descriptors_for_stream(0U) != 0U &&
            observer_.epoch_descriptors_for_stream(1U) != 0U &&
            observer_.epoch_descriptors_for_stream(2U) != 0U;
        const std::array<std::uint32_t, 3U> before_restart = {
            observer_.descriptors_for_stream(0U),
            observer_.descriptors_for_stream(1U),
            observer_.descriptors_for_stream(2U),
        };
        if (!service_.request_restart() ||
            !wait_for_state(transport::CaptureState::RUNNING, k_start_timeout_ms)) {
            report("100 epoch restart lifecycle", false);
            return false;
        }
        service_for_ms(20U);
        const bool second_epoch_has_data =
            observer_.descriptors_for_stream(0U) > before_restart[0] &&
            observer_.descriptors_for_stream(1U) > before_restart[1] &&
            observer_.descriptors_for_stream(2U) > before_restart[2];
        if (!first_epoch_has_data || !second_epoch_has_data ||
            !stop_and_wait(k_stop_timeout_ms)) {
            report("100 epoch start-stop lifecycle", false);
            return false;
        }
    }
    report("100 epoch start-stop lifecycle", true);
    return true;
}

bool TransportBenchRunner::run_ready_windows(std::uint32_t frame_words) {
    const RateConfig config{"38Mbps READY window", 38000000U, false, 0U, false, false};
    if (!configure(config, frame_words) || !start_and_wait(k_start_timeout_ms)) {
        report("READY-low window setup", false);
        return false;
    }
    backend_.set_ready_override(true, false);
    service_for_ms(1U);
    const bool safe = service_.status().capture_state !=
                          transport::CaptureState::FAULT &&
                      service_.status().ready_low_polls != 0U;
    service_for_ms(20U);
    const bool overrun = service_.status().capture_state ==
                             transport::CaptureState::FAULT ||
                         service_.status().source_overruns != 0U;
    backend_.set_ready_override(true, true);
    bool recovered = true;
    if (service_.status().capture_state == transport::CaptureState::FAULT) {
        backend_.clear_fault_injections();
        recovered = service_.request_restart() && wait_for_state(
            transport::CaptureState::RUNNING,
            k_start_timeout_ms,
            true
        );
    }
    recovered = recovered && stop_and_wait(k_stop_timeout_ms);
    backend_.clear_fault_injections();
    report("READY-low 1ms safe window", safe);
    report("READY-low 20ms overrun window", overrun);
    return safe && overrun && recovered;
}

bool TransportBenchRunner::run_fault_recovery(std::uint32_t frame_words) {
    const RateConfig config{"38Mbps fault recovery", 38000000U, false, 0U, false, false};
    const auto exercise = [&](const char* name, void (BenchSdkBackend::*inject)()) {
        if (!configure(config, frame_words)) {
            report(name, false);
            return false;
        }
        observer_.begin_epoch();
        if (!start_and_wait(k_start_timeout_ms)) {
            report(name, false);
            return false;
        }
        (backend_.*inject)();
        service_for_ms(20U);
        const bool faulted = service_.status().capture_state == transport::CaptureState::FAULT;
        backend_.clear_fault_injections();
        const bool recovered = service_.request_restart() &&
            wait_for_state(
                transport::CaptureState::RUNNING,
                k_start_timeout_ms,
                true
            );
        const bool stopped = recovered && stop_and_wait(k_stop_timeout_ms);
        return faulted && stopped;
    };
    const bool crc = exercise("CRC error recovery", &BenchSdkBackend::fail_next_crc);
    const bool dma = exercise("SPI DMA start error recovery", &BenchSdkBackend::fail_next_dma_start);
    const bool completion = exercise("SPI logical completion error recovery",
                                     &BenchSdkBackend::fail_next_wrdma_completion);
    const bool timeout = exercise("WRDMA timeout recovery", &BenchSdkBackend::timeout_next_wrdma);
    const bool wrdone = exercise("WR_DONE timeout recovery", &BenchSdkBackend::timeout_next_wrdone);
    const bool pass = crc && dma && completion && timeout && wrdone;
    report("fault injection and recovery", pass);
    return pass;
}

bool TransportBenchRunner::start_and_wait(std::uint32_t timeout_ms) {
    return service_.request_start() &&
           wait_for_state(transport::CaptureState::RUNNING, timeout_ms);
}

bool TransportBenchRunner::stop_and_wait(std::uint32_t timeout_ms) {
    sample_metrics();
    backend_.enter_critical();
    observer_.synchronize_epoch(service_.status().capture_epoch);
    bool coherent = false;
    for (unsigned int attempt = 0U; attempt < 8U && !coherent; ++attempt) {
        service_.on_gpio4_interrupt();
        coherent = diagnostics_.read_completed_coherent(
            last_stop_completed_, last_stop_cycle_);
        for (std::uint8_t stream = 0U; stream < 3U; ++stream) {
            last_stop_enqueued_[stream] = observer_.epoch_descriptors_for_stream(stream);
            coherent = coherent &&
                last_stop_completed_[stream] == last_stop_enqueued_[stream];
        }
    }
    const bool requested = service_.request_stop();
    backend_.leave_critical();
    if (!requested || !coherent) return false;
    const std::uint32_t start = UTIL_GetTick();
    while (static_cast<std::uint32_t>(UTIL_GetTick() - start) < timeout_ms) {
        service_.poll();
        if (service_.status().capture_state == transport::CaptureState::STOPPED) {
            return true;
        }
    }
    return false;
}

void TransportBenchRunner::service_for_ms(std::uint32_t milliseconds) {
    const std::uint32_t start = UTIL_GetTick();
    while (static_cast<std::uint32_t>(UTIL_GetTick() - start) < milliseconds) {
        service_.poll();
        sample_metrics();
    }
}

void TransportBenchRunner::sample_metrics() {
    const transport::TransportStatus& status = service_.status();
    for (std::uint8_t stream = 0U; stream < 3U; ++stream) {
        if (status.pending_chunks[stream] > pending_highwater_[stream]) {
            pending_highwater_[stream] = status.pending_chunks[stream];
        }
    }
}

bool TransportBenchRunner::wait_for_state(
    transport::CaptureState state,
    std::uint32_t timeout_ms,
    bool allow_fault_recovery
) {
    const std::uint32_t start = UTIL_GetTick();
    while (static_cast<std::uint32_t>(UTIL_GetTick() - start) < timeout_ms) {
        service_.poll();
        sample_metrics();
        if (service_.status().capture_state == state) return true;
        if (!allow_fault_recovery &&
            service_.status().capture_state == transport::CaptureState::FAULT) {
            return false;
        }
    }
    return false;
}

bool TransportBenchRunner::send_control(
    transport::ControlType type,
    std::uint16_t transaction,
    const std::uint8_t* payload,
    std::size_t payload_bytes,
    bool corrupt_crc
) {
    std::array<std::uint8_t, transport::k_control_decoded_max> decoded{};
    std::array<std::uint8_t, transport::k_control_encoded_max> encoded{};
    decoded[0] = transport::k_control_version;
    decoded[1] = static_cast<std::uint8_t>(type);
    transport::protocol::ProtocolCodec::write_le16(decoded.data() + 2U, transaction);
    transport::protocol::ProtocolCodec::write_le16(
        decoded.data() + 4U, static_cast<std::uint16_t>(payload_bytes)
    );
    for (std::size_t index = 0U; index < payload_bytes; ++index) {
        decoded[6U + index] = payload[index];
    }
    std::uint16_t crc = transport::protocol::ProtocolCodec::crc16_ccitt(
        decoded.data(), 6U + payload_bytes
    );
    if (corrupt_crc) crc ^= 1U;
    transport::protocol::ProtocolCodec::write_le16(
        decoded.data() + 6U + payload_bytes, crc
    );
    std::size_t encoded_bytes = 0U;
    if (!transport::protocol::CobsCodec::encode(
            decoded.data(), 8U + payload_bytes,
            encoded.data(), encoded.size(), encoded_bytes)) return false;
    backend_.inject_uart(encoded.data(), encoded_bytes);
    const std::uint8_t delimiter = 0U;
    backend_.inject_uart(&delimiter, 1U);
    service_.poll();
    return true;
}

bool TransportBenchRunner::reply_type(transport::ControlType expected) const {
    const std::uint8_t* data = backend_.uart_capture_data();
    const std::size_t bytes = backend_.uart_capture_bytes();
    std::array<std::uint8_t, transport::k_control_decoded_max> decoded{};
    std::size_t begin = 0U;
    while (begin < bytes) {
        std::size_t end = begin;
        while (end < bytes && data[end] != 0U) ++end;
        if (end != begin) {
            std::size_t decoded_bytes = 0U;
            if (transport::protocol::CobsCodec::decode(
                    data + begin, end - begin,
                    decoded.data(), decoded.size(), decoded_bytes) &&
                decoded_bytes >= transport::k_control_min_decoded_bytes &&
                decoded[1] == static_cast<std::uint8_t>(expected)) return true;
        }
        begin = end + 1U;
    }
    return false;
}

void TransportBenchRunner::report(
    const char* name,
    bool passed,
    bool exploratory
) {
    dbg_printf(
        "AG32_LOCAL %s: %s%s\n",
        name,
        passed ? "PASS" : "FAIL",
        exploratory ? " (exploratory)" : ""
    );
}

std::uint32_t TransportBenchRunner::crc_combine_fixed(
    std::uint32_t first,
    std::uint32_t second,
    std::size_t second_bytes
) {
    if (second_bytes == 0U) return first;
    std::array<std::uint32_t, 32U> odd{};
    std::array<std::uint32_t, 32U> even{};
    odd[0] = 0xEDB88320U;
    std::uint32_t row = 1U;
    for (unsigned int bit = 1U; bit < 32U; ++bit) {
        odd[bit] = row;
        row <<= 1U;
    }
    matrix_square(even, odd);
    matrix_square(odd, even);
    std::size_t length = second_bytes;
    do {
        matrix_square(even, odd);
        if ((length & 1U) != 0U) first = matrix_times(even, first);
        length >>= 1U;
        if (length == 0U) break;
        matrix_square(odd, even);
        if ((length & 1U) != 0U) first = matrix_times(odd, first);
        length >>= 1U;
    } while (length != 0U);
    return first ^ second;
}

}  // namespace ft::bench
