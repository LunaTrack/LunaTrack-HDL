#include "bench/bench_backend.hpp"

#include <atomic>

namespace ft::bench {

BenchSdkBackend::BenchSdkBackend(
    transport::internal::TransportBackend& delegate
)
    : delegate_(delegate) {}

void BenchSdkBackend::initialize() {
    delegate_.initialize();
}

std::uint8_t BenchSdkBackend::gpio4_levels() const {
    return delegate_.gpio4_levels();
}

std::uint8_t BenchSdkBackend::gpio9_levels() const {
    return delegate_.gpio9_levels();
}

bool BenchSdkBackend::capture_stopped() const {
    return delegate_.capture_stopped();
}

bool BenchSdkBackend::c5_ready() const {
    return ready_override_enabled_ ? ready_override_ : delegate_.c5_ready();
}

void BenchSdkBackend::set_cam_stabilized(bool enabled) {
    if (enabled) producer_registers_.write(
        HeadlessProducerRegisters::CLEAR_COMPLETED,
        0U
    );
    if (enabled) {
#if defined(__riscv)
        asm volatile("fence iorw, iorw" ::: "memory");
#else
        std::atomic_thread_fence(std::memory_order_seq_cst);
#endif
    }
    delegate_.set_cam_stabilized(enabled);
}

void BenchSdkBackend::clear_gpio4_interrupt(std::uint8_t mask) {
    delegate_.clear_gpio4_interrupt(mask);
}

bool BenchSdkBackend::uart_receive(std::uint8_t& value) {
    if (uart_input_read_ != uart_input_write_) {
        value = uart_input_[uart_input_read_ % uart_input_.size()];
        ++uart_input_read_;
        return true;
    }
    return delegate_.uart_receive(value);
}

std::size_t BenchSdkBackend::uart_send(
    const std::uint8_t* data,
    std::size_t bytes
) {
    const std::size_t sent = delegate_.uart_send(data, bytes);
    for (std::size_t index = 0U; index < bytes; ++index) {
        if (index >= sent) break;
        if (uart_capture_bytes_ < uart_capture_.size()) {
            uart_capture_[uart_capture_bytes_++] = data[index];
        }
    }
    return sent;
}

std::uint32_t BenchSdkBackend::now_us() const {
    return delegate_.now_us();
}

std::uint32_t BenchSdkBackend::now_cycles() const {
    return delegate_.now_cycles();
}

void BenchSdkBackend::start_crc(
    const std::uint8_t* metadata,
    std::size_t metadata_bytes,
    const std::uint8_t* payload,
    std::size_t payload_bytes
) {
    crc_started_us_ = now_us();
    delegate_.start_crc(metadata, metadata_bytes, payload, payload_bytes);
}

transport::BackendPoll BenchSdkBackend::poll_crc(std::uint32_t& value) {
    std::uint32_t ignored = 0U;
    const transport::BackendPoll result = delegate_.poll_crc(
        fail_crc_ ? ignored : value
    );
    if (result == transport::BackendPoll::PENDING) return result;
    const std::uint32_t elapsed = now_us() - crc_started_us_;
    if (elapsed > max_crc_us_) max_crc_us_ = elapsed;
    if (fail_crc_) {
        fail_crc_ = false;
        return transport::BackendPoll::ERROR;
    }
    return result;
}

bool BenchSdkBackend::cancel_crc() {
    return delegate_.cancel_crc();
}

bool BenchSdkBackend::crc32_qualification(
    const std::uint8_t* data,
    std::size_t bytes,
    std::uint32_t& value
) {
    return delegate_.crc32_qualification(data, bytes, value);
}

bool BenchSdkBackend::start_wrdma(
    const std::uint8_t* header,
    std::size_t header_bytes,
    const std::uint8_t* payload,
    std::size_t payload_bytes
) {
    if (fail_dma_start_) {
        fail_dma_start_ = false;
        return false;
    }
    spi_started_us_ = now_us();
    return delegate_.start_wrdma(
        header,
        header_bytes,
        payload,
        payload_bytes
    );
}

transport::BackendPoll BenchSdkBackend::poll_wrdma() {
    if (timeout_wrdma_ && timeout_wrdma_drained_) {
        return transport::BackendPoll::PENDING;
    }
    const transport::BackendPoll result = delegate_.poll_wrdma();
    if (timeout_wrdma_) {
        if (!timeout_wrdma_drained_ &&
            result != transport::BackendPoll::PENDING) {
            timeout_wrdma_drained_ = true;
            // The delegated operation reached its terminal state, even
            // though this injection intentionally withholds that result from
            // the service.  Do not leave a one-shot completion fault armed
            // for a later descriptor.
            if (result == transport::BackendPoll::DONE) {
                fail_wrdma_completion_ = false;
            }
        }
        return transport::BackendPoll::PENDING;
    }
    if (
        fail_wrdma_completion_ &&
        result == transport::BackendPoll::DONE
    ) {
        fail_wrdma_completion_ = false;
        return transport::BackendPoll::ERROR;
    }
    return result;
}

bool BenchSdkBackend::cancel_wrdma() {
    const bool cancelled = delegate_.cancel_wrdma();
    if (cancelled) {
        timeout_wrdma_ = false;
        timeout_wrdma_drained_ = false;
    }
    return cancelled;
}

bool BenchSdkBackend::start_wrdone() {
    const std::uint32_t elapsed = now_us() - spi_started_us_;
    if (elapsed > max_spi_us_) max_spi_us_ = elapsed;
    if (fail_wrdone_start_) {
        fail_wrdone_start_ = false;
        return false;
    }
    const bool started = delegate_.start_wrdone();
    if (started) wrdone_started_us_ = now_us();
    return started;
}

transport::BackendPoll BenchSdkBackend::poll_wrdone() {
    if (timeout_wrdone_ && timeout_wrdone_drained_) {
        return transport::BackendPoll::PENDING;
    }
    const transport::BackendPoll result = delegate_.poll_wrdone();
    if (result != transport::BackendPoll::PENDING) {
        const std::uint32_t elapsed = now_us() - wrdone_started_us_;
        if (elapsed > max_wrdone_us_) max_wrdone_us_ = elapsed;
    }
    if (timeout_wrdone_) {
        if (!timeout_wrdone_drained_ &&
            result != transport::BackendPoll::PENDING) {
            timeout_wrdone_drained_ = true;
        }
        return transport::BackendPoll::PENDING;
    }
    return result;
}

bool BenchSdkBackend::cancel_wrdone() {
    const bool cancelled = delegate_.cancel_wrdone();
    if (cancelled) {
        timeout_wrdone_ = false;
        timeout_wrdone_drained_ = false;
    }
    return cancelled;
}

void BenchSdkBackend::enter_critical() {
    delegate_.enter_critical();
}

void BenchSdkBackend::leave_critical() {
    delegate_.leave_critical();
}

void BenchSdkBackend::inject_uart(
    const std::uint8_t* data,
    std::size_t bytes
) {
    for (std::size_t index = 0U; index < bytes; ++index) {
        if (uart_input_write_ - uart_input_read_ >= uart_input_.size()) break;
        uart_input_[uart_input_write_ % uart_input_.size()] = data[index];
        ++uart_input_write_;
    }
}

void BenchSdkBackend::clear_uart_capture() {
    uart_capture_.fill(0U);
    uart_capture_bytes_ = 0U;
}

const std::uint8_t* BenchSdkBackend::uart_capture_data() const {
    return uart_capture_.data();
}

std::size_t BenchSdkBackend::uart_capture_bytes() const {
    return uart_capture_bytes_;
}

void BenchSdkBackend::set_ready_override(bool enabled, bool ready) {
    ready_override_enabled_ = enabled;
    ready_override_ = ready;
}

void BenchSdkBackend::fail_next_crc() {
    fail_crc_ = true;
}

void BenchSdkBackend::fail_next_dma_start() {
    fail_dma_start_ = true;
}

void BenchSdkBackend::fail_next_wrdma_completion() {
    fail_wrdma_completion_ = true;
}

void BenchSdkBackend::fail_next_wrdone_start() {
    fail_wrdone_start_ = true;
}

void BenchSdkBackend::timeout_next_wrdma() {
    timeout_wrdma_ = true;
    timeout_wrdma_drained_ = false;
}

void BenchSdkBackend::timeout_next_wrdone() {
    timeout_wrdone_ = true;
    timeout_wrdone_drained_ = false;
}

void BenchSdkBackend::clear_fault_injections() {
    fail_crc_ = false;
    fail_dma_start_ = false;
    fail_wrdma_completion_ = false;
    fail_wrdone_start_ = false;
    timeout_wrdma_ = false;
    timeout_wrdone_ = false;
    timeout_wrdma_drained_ = false;
    timeout_wrdone_drained_ = false;
}

}  // namespace ft::bench
