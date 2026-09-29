#include <cstdint>

#include <board.h>
#include <gpio.h>
#include <peripherals.h>
#include <system.h>
#include <util.h>

#include "assertions/assertion_handler.hpp"
#include "clock/xclk_controller.hpp"
#include "transport/transport_types.hpp"

namespace {

constexpr std::uint32_t k_diagnostic_xclk_period_address = 0x60000000U;
constexpr std::uint8_t k_cam_stabilized_mask = GPIO_BIT3;
constexpr std::uint8_t k_frame_end_mask = GPIO_BIT0 | GPIO_BIT1 | GPIO_BIT2;
constexpr std::uint8_t k_chunk_event_mask = GPIO_BIT1 | GPIO_BIT2 | GPIO_BIT3;
constexpr std::uint32_t k_xclk_mhz = 20U;
constexpr std::uint32_t k_wait_limit = 5000000U;

volatile std::uint32_t* const k_xclk_period_register =
    reinterpret_cast<volatile std::uint32_t*>(
        k_diagnostic_xclk_period_address
    );

volatile std::uint16_t* const k_camera_sram =
    reinterpret_cast<volatile std::uint16_t*>(
        ft::transport::k_camera_sram_base
    );

std::uint16_t read_marker(std::uint8_t stream, std::uint16_t halfword) {
    const std::uint32_t stream_offset =
        static_cast<std::uint32_t>(stream) *
        (ft::transport::k_camera_region_bytes / sizeof(std::uint16_t));
    return k_camera_sram[stream_offset + halfword];
}

bool markers_are_ready() {
    for (std::uint8_t stream = 0U; stream < 3U; ++stream) {
        const std::uint16_t expected_stream =
            static_cast<std::uint16_t>(0xD000U | stream);
        const std::uint16_t expected_chunk = 0xC00FU;
        const std::uint16_t expected_tail = static_cast<std::uint16_t>(
            0xA00FU | (static_cast<std::uint16_t>(stream) << 4U)
        );
        if (read_marker(stream, 0U) != expected_stream) return false;
        if (read_marker(stream, 1U) != expected_chunk) return false;
        if (read_marker(stream, 2U) != expected_tail) return false;
    }
    return true;
}

std::uint32_t expected_xclk_period() {
    const std::uint32_t sysclk_hz = SYS_GetPLLFreq();
    return (sysclk_hz + (k_xclk_mhz * 500000U)) /
           (k_xclk_mhz * 1000000U);
}

void observe_event_edges(
    std::uint8_t& previous_chunks,
    std::uint8_t& previous_frames,
    std::uint32_t* chunk_edges,
    std::uint32_t* frame_edges
) {
    const std::uint8_t chunks = static_cast<std::uint8_t>(
        GPIO_GetValue(GPIO4, k_chunk_event_mask) & k_chunk_event_mask
    );
    const std::uint8_t frames = static_cast<std::uint8_t>(
        GPIO_GetValue(GPIO9, k_frame_end_mask) & k_frame_end_mask
    );
    const std::uint8_t changed_chunks = chunks ^ previous_chunks;
    const std::uint8_t changed_frames = frames ^ previous_frames;
    previous_chunks = chunks;
    previous_frames = frames;
    for (std::uint8_t stream = 0U; stream < 3U; ++stream) {
        if ((changed_chunks & (GPIO_BIT1 << stream)) != 0U) {
            ++chunk_edges[stream];
        }
        if ((changed_frames & (GPIO_BIT0 << stream)) != 0U) {
            ++frame_edges[stream];
        }
    }
}

}  // namespace

int main() {
    board_init();

    ft::clock::XclkController xclk_controller;
    ASSERT_MSG(
        xclk_controller.configure(k_xclk_mhz) == ft::clock::XclkStatus::OK,
        "headless test XCLK configuration failed"
    );

    std::uint32_t xclk_period = 0U;
    for (std::uint32_t wait = 0U; wait < k_wait_limit; ++wait) {
        xclk_period = *k_xclk_period_register;
        if (xclk_period != 0U) break;
    }
    ASSERT_MSG(xclk_period != 0U, "FPGA XCLK period register stayed zero");

    const std::uint32_t expected_period = expected_xclk_period();
    const std::uint32_t period_error =
        xclk_period > expected_period ? xclk_period - expected_period :
                                        expected_period - xclk_period;
    ASSERT_MSG(period_error <= 1U, "FPGA XCLK period is out of tolerance");

    SYS_EnableAPBClock(APB_MASK_GPIO4);
    SYS_EnableAPBClock(APB_MASK_GPIO9);
    GPIO_SetInput(GPIO4, k_chunk_event_mask);
    GPIO_SetInput(GPIO9, k_frame_end_mask);
    const std::uint8_t previous_chunks = static_cast<std::uint8_t>(
        GPIO_GetValue(GPIO4, k_chunk_event_mask) & k_chunk_event_mask
    );
    const std::uint8_t previous_frames = static_cast<std::uint8_t>(
        GPIO_GetValue(GPIO9, k_frame_end_mask) & k_frame_end_mask
    );

    GPIO_SetOutput(GPIO9, k_cam_stabilized_mask);
    GPIO_SetLow(GPIO9, k_cam_stabilized_mask);
    for (volatile std::uint32_t wait = 0U; wait < 128U; ++wait) {
    }
    GPIO_SetHigh(GPIO9, k_cam_stabilized_mask);

    std::uint32_t chunk_edges[3] = {0U, 0U, 0U};
    std::uint32_t frame_edges[3] = {0U, 0U, 0U};
    std::uint8_t observed_chunks = previous_chunks;
    std::uint8_t observed_frames = previous_frames;
    bool data_ready = false;
    for (std::uint32_t wait = 0U; wait < k_wait_limit; ++wait) {
        observe_event_edges(
            observed_chunks,
            observed_frames,
            chunk_edges,
            frame_edges
        );
        if (markers_are_ready()) {
            data_ready = true;
            break;
        }
    }
    ASSERT_MSG(data_ready, "FPGA headless producer did not fill SRAM");

    const std::uint8_t final_frames = static_cast<std::uint8_t>(
        GPIO_GetValue(GPIO9, k_frame_end_mask) & k_frame_end_mask
    );
    ASSERT_MSG(
        (final_frames ^ previous_frames) == k_frame_end_mask,
        "not all stream frame-end events were observed"
    );

    dbg_printf(
        "HEADLESS TEST PASS: XCLK period=%u expected=%u, "
        "chunk edges=%u/%u/%u, frame edges=%u/%u/%u\n",
        (unsigned)xclk_period,
        (unsigned)expected_period,
        (unsigned)chunk_edges[0],
        (unsigned)chunk_edges[1],
        (unsigned)chunk_edges[2],
        (unsigned)frame_edges[0],
        (unsigned)frame_edges[1],
        (unsigned)frame_edges[2]
    );
    return 0;
}
