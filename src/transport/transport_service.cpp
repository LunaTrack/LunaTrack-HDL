#include "transport/transport_service.hpp"

#include <board.h>
#include <peripherals.h>

#include "transport/protocol/protocol_codec.hpp"

#ifndef TRANSPORT_C5_BOARD_PINMAP_READY
#define TRANSPORT_C5_BOARD_PINMAP_READY 1
#endif

namespace ft::transport {
namespace {

constexpr std::uint8_t k_cambuf_interrupt_mask =
    GPIO_BIT1 | GPIO_BIT2 | GPIO_BIT3;
constexpr std::uint8_t k_frame_end_mask =
    GPIO_BIT0 | GPIO_BIT1 | GPIO_BIT2;
constexpr std::uint8_t k_c5_ready_mask = GPIO_BIT0;

TransportService* g_active_instance = nullptr;

}  // namespace

void TransportService::initialize() {
    state_ = TransportState{};
    control_channel_.reset();
    gpio_event_sampler_.reset();
    g_active_instance = this;

    SYS_EnableAPBClock(APB_MASK_GPIO3);
    SYS_EnableAPBClock(APB_MASK_GPIO4);
    SYS_EnableAPBClock(APB_MASK_GPIO9);
    GPIO_SetInput(GPIO3, k_c5_ready_mask);
    GPIO_IntConfig(GPIO4, k_cambuf_interrupt_mask, GPIO_INTMODE_BOTHEDGE);
    GPIO_ClearInt(GPIO4, k_cambuf_interrupt_mask);
    GPIO_IntConfig(GPIO9, k_frame_end_mask, GPIO_INTMODE_BOTHEDGE);
    GPIO_ClearInt(GPIO9, k_frame_end_mask);
    gpio_event_sampler_.initialize_baseline();
    GPIO_EnableInt(GPIO4, k_cambuf_interrupt_mask);
    GPIO_EnableInt(GPIO9, k_frame_end_mask);
    INT_EnableIRQ(GPIO4_IRQn, 1U);
    INT_EnableIRQ(GPIO9_IRQn, 1U);
    INT_EnableIntGlobal();

    state_.status.pinmap_ready = TRANSPORT_C5_BOARD_PINMAP_READY != 0;
    if (!state_.status.pinmap_ready) return;

    PERIPHERAL_ENABLE_ALL(SPI, 1);
    PERIPHERAL_ENABLE(UART, 1);
    PERIPHERAL_ENABLE(DMAC, 0);
    SPI_Init(SPI1, SPI_CTRL_SCLK_DIV8);
    UART_Init(
        UART1,
        UART_BAUDRATE_921600,
        UART_LCR_DATABITS_8,
        UART_LCR_STOPBITS_1,
        UART_LCR_PARITY_NONE,
        UART_LCR_FIFO_16
    );
}

void TransportService::poll() {
    gpio_event_sampler_.sample(state_);
    if (!state_.status.pinmap_ready) return;

    control_channel_.poll(*this);
    if (!state_.status.capture_active) return;
    if (!ready_is_asserted()) {
        ++state_.status.ready_low_polls;
        return;
    }

    for (
        std::uint8_t attempts = 0U;
        attempts < k_transport_stream_count;
        ++attempts
    ) {
        const std::uint8_t stream = (std::uint8_t) (
            (state_.round_robin_stream + attempts) % k_transport_stream_count
        );
        if (state_.status.pending_chunks[stream] == 0U) continue;

        const std::uint8_t* payload = chunk_address(
            stream,
            state_.next_chunk[stream]
        );
        if (spi_chunk_sender_.send(stream, payload, state_)) {
            --state_.status.pending_chunks[stream];
            state_.next_chunk[stream] = (std::uint8_t) (
                (state_.next_chunk[stream] + 1U) % k_camera_chunk_count
            );
            state_.round_robin_stream = (std::uint8_t) (
                (stream + 1U) % k_transport_stream_count
            );
        }
        return;
    }
}

const TransportStatus& TransportService::status() const {
    return state_.status;
}

void TransportService::on_gpio4_interrupt() {
    const std::uint8_t active = (std::uint8_t) GPIO_GetMaskedIntStatus(GPIO4) &
                                k_cambuf_interrupt_mask;
    GPIO_ClearInt(GPIO4, active);
    gpio_event_sampler_.sample(state_);
}

void TransportService::on_gpio9_interrupt() {
    const std::uint8_t active = (std::uint8_t) GPIO_GetMaskedIntStatus(GPIO9) &
                                k_frame_end_mask;
    GPIO_ClearInt(GPIO9, active);
    gpio_event_sampler_.sample(state_);
}

void TransportService::begin_new_epoch() {
    ++state_.status.capture_epoch;
    if (state_.status.capture_epoch == 0U) ++state_.status.capture_epoch;

    for (
        std::uint8_t stream = 0U;
        stream < k_transport_stream_count;
        ++stream
    ) {
        state_.status.next_sequence[stream] = 0U;
        state_.status.pending_chunks[stream] = 0U;
        state_.next_chunk[stream] = 0U;
        state_.frame_id[stream] = 0U;
        state_.frame_end_pending[stream] = false;
        state_.capture_start_pending[stream] = true;
    }
    gpio_event_sampler_.initialize_baseline();
    state_.round_robin_stream = 0U;
    state_.status.capture_active = true;
}

bool TransportService::ready_is_asserted() const {
    return (GPIO_GetValue(GPIO3, k_c5_ready_mask) & k_c5_ready_mask) != 0U;
}

const std::uint8_t* TransportService::chunk_address(
    std::uint8_t stream,
    std::uint8_t chunk
) const {
    return (const std::uint8_t*) (
        k_camera_sram_base +
        (std::uint32_t) stream * k_camera_region_bytes +
        (std::uint32_t) chunk * k_transport_chunk_bytes
    );
}

}  // namespace ft::transport

extern "C" void GPIO4_isr(void) {
    if (ft::transport::g_active_instance != nullptr) {
        ft::transport::g_active_instance->on_gpio4_interrupt();
    }
}

extern "C" void GPIO9_isr(void) {
    if (ft::transport::g_active_instance != nullptr) {
        ft::transport::g_active_instance->on_gpio9_interrupt();
    }
}
