#pragma once

#include <array>
#include <cstddef>
#include <cstdint>

#include "bench/bench_mmio.hpp"
#include "transport/internal/transport_backend.hpp"

namespace ft::bench {

class BenchSdkBackend final : public transport::internal::TransportBackend {
public:
    explicit BenchSdkBackend(transport::internal::TransportBackend& delegate);

    void initialize() override;
    std::uint8_t gpio4_levels() const override;
    std::uint8_t gpio9_levels() const override;
    bool capture_stopped() const override;
    bool c5_ready() const override;
    void set_cam_stabilized(bool enabled) override;
    void clear_gpio4_interrupt(std::uint8_t mask) override;

    bool uart_receive(std::uint8_t& value) override;
    std::size_t uart_send(
        const std::uint8_t* data,
        std::size_t bytes
    ) override;
    std::uint32_t now_us() const override;
    std::uint32_t now_cycles() const override;

    void start_crc(
        const std::uint8_t* metadata,
        std::size_t metadata_bytes,
        const std::uint8_t* payload,
        std::size_t payload_bytes
    ) override;
    transport::BackendPoll poll_crc(std::uint32_t& value) override;
    bool cancel_crc() override;
    bool crc32_qualification(
        const std::uint8_t* data,
        std::size_t bytes,
        std::uint32_t& value
    ) override;

    bool start_wrdma(
        const std::uint8_t* header,
        std::size_t header_bytes,
        const std::uint8_t* payload,
        std::size_t payload_bytes
    ) override;
    transport::BackendPoll poll_wrdma() override;
    bool cancel_wrdma() override;
    bool start_wrdone() override;
    transport::BackendPoll poll_wrdone() override;
    bool cancel_wrdone() override;

    void enter_critical() override;
    void leave_critical() override;

    void inject_uart(const std::uint8_t* data, std::size_t bytes);
    void clear_uart_capture();
    const std::uint8_t* uart_capture_data() const;
    std::size_t uart_capture_bytes() const;

    void set_ready_override(bool enabled, bool ready);
    void fail_next_crc();
    void fail_next_dma_start();
    // Inject a logical completion error after the delegated WRDMA has
    // actually reached DONE.  This keeps the descriptor owned by the
    // service until its terminal error handling runs.
    void fail_next_wrdma_completion();
    void fail_next_wrdone_start();
    void timeout_next_wrdma();
    void timeout_next_wrdone();
    void clear_fault_injections();
    void reset_timing() {
        max_crc_us_ = max_spi_us_ = max_wrdone_us_ = 0U;
    }
    std::uint32_t max_crc_us() const { return max_crc_us_; }
    std::uint32_t max_spi_us() const { return max_spi_us_; }
    std::uint32_t max_wrdone_us() const { return max_wrdone_us_; }

private:
    transport::internal::TransportBackend& delegate_;
    HeadlessProducerRegisters producer_registers_{};
    std::uint32_t crc_started_us_ = 0U;
    std::uint32_t spi_started_us_ = 0U;
    std::uint32_t wrdone_started_us_ = 0U;
    std::uint32_t max_crc_us_ = 0U;
    std::uint32_t max_spi_us_ = 0U;
    std::uint32_t max_wrdone_us_ = 0U;
    std::array<std::uint8_t, 256U> uart_input_{};
    std::size_t uart_input_read_ = 0U;
    std::size_t uart_input_write_ = 0U;
    std::array<std::uint8_t, 512U> uart_capture_{};
    std::size_t uart_capture_bytes_ = 0U;
    bool ready_override_enabled_ = false;
    bool ready_override_ = false;
    bool fail_crc_ = false;
    bool fail_dma_start_ = false;
    bool fail_wrdma_completion_ = false;
    bool fail_wrdone_start_ = false;
    bool timeout_wrdma_ = false;
    bool timeout_wrdone_ = false;
    bool timeout_wrdma_drained_ = false;
    bool timeout_wrdone_drained_ = false;
};

}  // namespace ft::bench
