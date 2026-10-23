#include "hw_test/capture_test.hpp"

#include <board.h>
#include <util.h>

#include <cstddef>
#include <cstdio>

#include "hw_test/frame_decoder.hpp"
#include "transport/transport_types.hpp"

namespace ft::hw_test {

namespace {

using transport::CAMERA_CHUNK_COUNT;
using transport::CAMERA_REGION_BYTES;
using transport::CAMERA_SRAM_BASE;
using transport::GPIO4_CAPTURE_STATUS;
using transport::GPIO4_CHUNK_MASK;
using transport::GPIO9_AHB_OVF;
using transport::GPIO9_CAPTURE_CTRL;
using transport::TRANSPORT_CHUNK_BYTES;

constexpr std::uint32_t WORDS_PER_CHUNK = TRANSPORT_CHUNK_BYTES / sizeof(std::uint32_t);

// 28 chunks (39,200 bytes) of the 64 KiB MCU SRAM. A frame of the sensor at 2 to
// 4 bits per pixel is 12.5 to 25 KB, so the copy holds at least one whole frame.
constexpr std::uint32_t CAPTURE_CHUNKS = 28U;
constexpr std::uint32_t CAPTURE_BYTES = CAPTURE_CHUNKS * TRANSPORT_CHUNK_BYTES;

// The first chunk waits for the next VSYNC plus a chunk of pixels. After it, a
// stream that stays quiet this long has stopped.
constexpr std::uint32_t FIRST_CHUNK_TIMEOUT_US = 1000000U;
constexpr std::uint32_t CHUNK_TIMEOUT_US = 500000U;

constexpr std::uint32_t PERCENT = 100U;
constexpr std::uint32_t MICROSECONDS_PER_SECOND = 1000000U;

// Static, not members: HwTest lives on the stack and this is most of the SRAM.
std::uint32_t capture_words[CAPTURE_CHUNKS * WORDS_PER_CHUNK];
std::uint32_t chunk_done_us[CAPTURE_CHUNKS];

std::uint32_t now_us() {
    // Read mcycleh twice so a low-word wrap between the reads cannot corrupt the sample.
    std::uint32_t high_before = 0U;
    std::uint32_t low = 0U;
    std::uint32_t high_after = 0U;

    do {
        high_before = read_csr(mcycleh);
        low = read_csr(mcycle);
        high_after = read_csr(mcycleh);
    } while (high_before != high_after);

    return UTIL_McycleToUs(((std::uint64_t) high_after << 32U) | low);
}

bool deadline_passed(std::uint32_t now, std::uint32_t deadline) {
    return (std::int32_t) (now - deadline) >= 0;
}

const std::uint8_t* capture_bytes() {
    return reinterpret_cast<const std::uint8_t*>(capture_words);
}

} // namespace

void CaptureTest::run() {
    const std::uint8_t chunk_bit = (std::uint8_t) (0x02U << this->stream);
    const std::uint8_t other_chunk_bits = (std::uint8_t) ((unsigned) GPIO4_CHUNK_MASK & ~(unsigned) chunk_bit);

    const std::uintptr_t ring_base = CAMERA_SRAM_BASE + (std::uintptr_t) this->stream * CAMERA_REGION_BYTES;

    std::printf("capture: stream %u, up to %u chunks\n", (unsigned) this->stream, (unsigned) CAPTURE_CHUNKS);

    // The pipeline is in reset while capture_ctrl is LOW, so every toggle starts at 0.
    std::uint8_t  previous = GPIO_GetValue(GPIO4, GPIO4_CHUNK_MASK | GPIO4_CAPTURE_STATUS);
    std::uint32_t other_toggles = 0U;
    bool          capture_status_seen = false;
    bool          timed_out = false;

    this->chunk_count = 0U;

    GPIO_SetHigh(GPIO9, GPIO9_CAPTURE_CTRL);

    this->start_us = now_us();

    std::uint32_t deadline = this->start_us + FIRST_CHUNK_TIMEOUT_US;

    // Busy-poll with no UART output: a chunk takes milliseconds to fill and the
    // copy takes microseconds, so no toggle is missed.
    while (this->chunk_count < CAPTURE_CHUNKS) {
        const std::uint8_t  gpio4 = GPIO_GetValue(GPIO4, GPIO4_CHUNK_MASK | GPIO4_CAPTURE_STATUS);
        const std::uint32_t now = now_us();
        const unsigned      changed = (unsigned) gpio4 ^ (unsigned) previous;

        if ((gpio4 & GPIO4_CAPTURE_STATUS) != 0U) capture_status_seen = true;
        if ((changed & other_chunk_bits) != 0U) other_toggles++;

        if ((changed & chunk_bit) != 0U) {
            // The toggle follows the last AHB write of the chunk, so the slot is complete.
            const std::uint32_t slot = this->chunk_count % CAMERA_CHUNK_COUNT;
            // NOLINTNEXTLINE(performance-no-int-to-ptr): the ring is at a fixed SRAM address.
            const auto*    source = reinterpret_cast<const volatile std::uint32_t*>(ring_base + slot * TRANSPORT_CHUNK_BYTES);
            std::uint32_t* target = capture_words + this->chunk_count * WORDS_PER_CHUNK;

            for (std::uint32_t word = 0U; word < WORDS_PER_CHUNK; word++) target[word] = source[word];

            chunk_done_us[this->chunk_count] = now;
            this->chunk_count++;
            deadline = now + CHUNK_TIMEOUT_US;
        } else if (deadline_passed(now, deadline)) {
            timed_out = true;
            break;
        }

        previous = gpio4;
    }

    // ahb_ovf is sticky until the pipeline reset that capture_ctrl LOW causes, so read it first.
    const bool overflow = (GPIO_GetValue(GPIO9, GPIO9_AHB_OVF) & GPIO9_AHB_OVF) != 0U;

    GPIO_SetLow(GPIO9, GPIO9_CAPTURE_CTRL);

    std::printf("capture: %u chunks%s\n", (unsigned) this->chunk_count, timed_out ? ", stopped by TIMEOUT" : "");

    if (this->chunk_count > 0U) {
        const std::uint32_t first = chunk_done_us[0] - this->start_us;
        const std::uint32_t last = chunk_done_us[this->chunk_count - 1U] - this->start_us;

        std::printf("  first chunk after %u us, last after %u us\n", (unsigned) first, (unsigned) last);

        if (this->chunk_count > 1U && last > first) {
            const std::uint64_t bytes = (std::uint64_t) (this->chunk_count - 1U) * TRANSPORT_CHUNK_BYTES;

            std::printf("  stream rate %u bytes/s\n", (unsigned) (bytes * MICROSECONDS_PER_SECOND / (last - first)));
        }
    }

    // LIFECYCLE reports capture_status only when all three DVP inputs are active.
    std::printf("  capture_status %s (stays 0 unless all three cameras run)\n", capture_status_seen ? "went HIGH" : "stayed LOW");
    std::printf("  ahb_ovf=%u, other stream toggles=%u (no camera there: expect 0)\n",
                overflow ? 1U : 0U,
                (unsigned) other_toggles);

    FrameDecoder  decoder(capture_bytes(), (std::size_t) this->chunk_count * TRANSPORT_CHUNK_BYTES);
    std::uint32_t index = 0U;
    std::uint32_t previous_end_us = 0U;

    while (!decoder.at_end()) {
        const FrameStats    stats = decoder.decode_frame(false);
        const std::uint32_t bits = stats.end_bit - stats.start_bit;
        const std::uint32_t bpp = stats.pixels > 0U ? bits * PERCENT / stats.pixels : 0U;
        const std::uint32_t mean = stats.pixels > 0U ? stats.sum / stats.pixels : 0U;

        std::printf("frame %u: %s, %u pixels = %u rows + %u, %u escapes, %u.%02u bits/pixel\n",
                    (unsigned) index,
                    to_string(stats.end),
                    (unsigned) stats.pixels,
                    (unsigned) (stats.pixels / CODEC_FRAME_SIZE),
                    (unsigned) (stats.pixels % CODEC_FRAME_SIZE),
                    (unsigned) stats.escapes,
                    (unsigned) (bpp / PERCENT),
                    (unsigned) (bpp % PERCENT));

        std::printf("  Y min %u mean %u max %u, max deviation from row 0 %u\n",
                    (unsigned) stats.min,
                    (unsigned) mean,
                    (unsigned) stats.max,
                    (unsigned) stats.max_row0_deviation);

        if (stats.end != FrameEnd::COMPLETE) break;

        const std::uint32_t end_us = this->time_at_byte(stats.end_bit / 8U);

        if (index > 0U && end_us > previous_end_us) {
            const std::uint32_t period = end_us - previous_end_us;

            std::printf("  period %u us (%u.%02u fps, chunk-time estimate)\n",
                        (unsigned) period,
                        (unsigned) (MICROSECONDS_PER_SECOND / period),
                        (unsigned) (MICROSECONDS_PER_SECOND * PERCENT / period % PERCENT));
        }

        if (stats.pixels != CODEC_FRAME_PIXELS) std::printf("  WRONG SIZE: expected %u pixels\n", (unsigned) CODEC_FRAME_PIXELS);

        previous_end_us = end_us;
        index++;
    }

    std::printf("capture: %u complete frames; 'i N' prints frame N\n", (unsigned) index);
}

void CaptureTest::dump_frame(std::uint32_t index) {
    FrameDecoder decoder(capture_bytes(), (std::size_t) this->chunk_count * TRANSPORT_CHUNK_BYTES);

    // Frames are only found by decoding every frame before them.
    for (std::uint32_t skipped = 0U; skipped < index; skipped++) {
        if (decoder.decode_frame(false).end != FrameEnd::COMPLETE) {
            std::printf("frame %u is not in the last capture\n", (unsigned) index);
            return;
        }
    }

    std::printf("IMG BEGIN %u %u\n", (unsigned) index, (unsigned) CODEC_FRAME_SIZE);

    const FrameStats stats = decoder.decode_frame(true);

    std::printf("IMG END %s %u\n", to_string(stats.end), (unsigned) stats.pixels);
}

std::uint32_t CaptureTest::time_at_byte(std::uint32_t byte) const {
    const std::uint32_t chunk = byte / TRANSPORT_CHUNK_BYTES;

    if (chunk >= this->chunk_count) return chunk_done_us[this->chunk_count - 1U];
    if (chunk == 0U) return chunk_done_us[0];

    // Assume the chunk filled at a steady rate since the previous one completed.
    const std::uint32_t begin = chunk_done_us[chunk - 1U];
    const std::uint32_t span = chunk_done_us[chunk] - begin;
    const std::uint32_t offset = byte - chunk * TRANSPORT_CHUNK_BYTES;

    return begin + (std::uint32_t) ((std::uint64_t) span * offset / TRANSPORT_CHUNK_BYTES);
}

} // namespace ft::hw_test
