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

constexpr std::uint8_t CAMERA_STREAMS = 3U;
constexpr std::uint8_t ALL_CAMERAS = 0x07U;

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

bool CaptureTest::select_stream(std::uint8_t stream) {
    if (stream >= CAMERA_STREAMS || (this->camera_mask & (1U << stream)) == 0U) {
        std::printf("capture: no camera on DVP%u (cameras 0x%X)\n", (unsigned) stream, (unsigned) this->camera_mask);
        return false;
    }

    this->stream = stream;
    return true;
}

CaptureResult CaptureTest::run(bool verbose) {
    CaptureResult result;

    if (verbose) std::printf("capture: stream %u, up to %u chunks\n", (unsigned) this->stream, (unsigned) CAPTURE_CHUNKS);

    this->capture(result);

    if (verbose) {
        std::printf("capture: %u chunks%s\n", (unsigned) result.chunks, result.timed_out ? ", stopped by TIMEOUT" : "");

        if (result.chunks > 0U) {
            const std::uint32_t first = chunk_done_us[0] - this->start_us;
            const std::uint32_t last = chunk_done_us[result.chunks - 1U] - this->start_us;

            std::printf("  first chunk after %u us, last after %u us\n", (unsigned) first, (unsigned) last);

            if (result.chunks > 1U && last > first) {
                const std::uint64_t bytes = (std::uint64_t) (result.chunks - 1U) * TRANSPORT_CHUNK_BYTES;

                std::printf("  stream rate %u bytes/s\n", (unsigned) (bytes * MICROSECONDS_PER_SECOND / (last - first)));
            }
        }

        // LIFECYCLE reports capture_status only when all three DVP inputs are active.
        std::printf("  capture_status %s (expect %s: %s three cameras)\n",
                    result.capture_status_seen ? "went HIGH" : "stayed LOW",
                    result.capture_status_expected ? "HIGH" : "LOW",
                    result.capture_status_expected ? "all" : "not all");
        std::printf("  ahb_ovf=%u, toggles of streams without a camera=%u (expect 0), of other cameras=%u\n",
                    result.overflow ? 1U : 0U,
                    (unsigned) result.other_toggles,
                    (unsigned) result.camera_toggles);
    }

    this->decode(result, verbose, nullptr);

    if (verbose) {
        std::printf("capture: %u complete frames, %u differ from frame 0; 'i N' prints frame N\n",
                    (unsigned) result.complete_frames,
                    (unsigned) result.hash_changes);
    }

    return result;
}

void CaptureTest::soak(std::uint32_t count) {
    std::uint32_t reference_hash = 0U;
    std::uint32_t failed = 0U;
    std::uint32_t frames = 0U;
    std::uint32_t changed = 0U;

    std::printf("soak: %u captures\n", (unsigned) count);

    for (std::uint32_t index = 0U; index < count; index++) {
        CaptureResult result;

        this->capture(result);
        this->decode(result, false, index == 0U ? nullptr : &reference_hash);

        if (index == 0U) reference_hash = result.first_hash;

        const bool clean = result.clean();

        if (!clean) failed++;
        frames += result.complete_frames;
        changed += result.hash_changes;

        std::printf("soak %u: %u chunks, %u frames, hash %08X, %u differ%s%s%s%s%s%s%s\n",
                    (unsigned) index,
                    (unsigned) result.chunks,
                    (unsigned) result.complete_frames,
                    (unsigned) result.first_hash,
                    (unsigned) result.hash_changes,
                    result.timed_out ? ", TIMEOUT" : "",
                    result.overflow ? ", AHB_OVF" : "",
                    result.other_toggles != 0U ? ", OTHER STREAMS" : "",
                    result.capture_status_seen != result.capture_status_expected ? ", CAPTURE_STATUS" : "",
                    result.wrong_size_frames != 0U ? ", WRONG SIZE" : "",
                    result.corrupt ? ", CORRUPT" : "",
                    clean ? "" : " -> FAIL");
    }

    std::printf("soak: %u of %u captures clean, %u complete frames, %u differ from the first frame\n",
                (unsigned) (count - failed),
                (unsigned) count,
                (unsigned) frames,
                (unsigned) changed);
}

void CaptureTest::capture(CaptureResult& result) {
    const std::uint8_t chunk_bit = (std::uint8_t) (0x02U << this->stream);
    const std::uint8_t camera_chunk_bits = (std::uint8_t) (((unsigned) this->camera_mask << 1U) & ~(unsigned) chunk_bit);
    const std::uint8_t other_chunk_bits
        = (std::uint8_t) ((unsigned) GPIO4_CHUNK_MASK & ~(unsigned) chunk_bit & ~(unsigned) camera_chunk_bits);

    result.capture_status_expected = this->camera_mask == ALL_CAMERAS;

    const std::uintptr_t ring_base = CAMERA_SRAM_BASE + (std::uintptr_t) this->stream * CAMERA_REGION_BYTES;

    // The pipeline is in reset while capture_ctrl is LOW, so every toggle starts at 0.
    std::uint8_t previous = GPIO_GetValue(GPIO4, GPIO4_CHUNK_MASK | GPIO4_CAPTURE_STATUS);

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

        if ((gpio4 & GPIO4_CAPTURE_STATUS) != 0U) result.capture_status_seen = true;
        if ((changed & other_chunk_bits) != 0U) result.other_toggles++;
        if ((changed & camera_chunk_bits) != 0U) result.camera_toggles++;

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
            result.timed_out = true;
            break;
        }

        previous = gpio4;
    }

    // ahb_ovf is sticky until the pipeline reset that capture_ctrl LOW causes, so read it first.
    result.overflow = (GPIO_GetValue(GPIO9, GPIO9_AHB_OVF) & GPIO9_AHB_OVF) != 0U;

    GPIO_SetLow(GPIO9, GPIO9_CAPTURE_CTRL);

    result.chunks = this->chunk_count;
}

void CaptureTest::decode(CaptureResult& result, bool verbose, const std::uint32_t* reference_hash) {
    FrameDecoder  decoder(capture_bytes(), (std::size_t) this->chunk_count * TRANSPORT_CHUNK_BYTES);
    std::uint32_t index = 0U;
    std::uint32_t previous_end_us = 0U;

    while (!decoder.at_end()) {
        const FrameStats stats = decoder.decode_frame(false);

        if (stats.end == FrameEnd::CORRUPT) result.corrupt = true;

        if (verbose) {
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

            std::printf("  Y min %u mean %u max %u, max deviation from row 0 %u, hash %08X\n",
                        (unsigned) stats.min,
                        (unsigned) mean,
                        (unsigned) stats.max,
                        (unsigned) stats.max_row0_deviation,
                        (unsigned) stats.hash);
        }

        if (stats.end != FrameEnd::COMPLETE) break;

        if (index == 0U) result.first_hash = stats.hash;

        const std::uint32_t reference = reference_hash != nullptr ? *reference_hash : result.first_hash;

        if (stats.hash != reference) result.hash_changes++;
        if (stats.pixels != CODEC_FRAME_PIXELS) result.wrong_size_frames++;

        const std::uint32_t end_us = this->time_at_byte(stats.end_bit / 8U);

        if (verbose && index > 0U && end_us > previous_end_us) {
            const std::uint32_t period = end_us - previous_end_us;

            std::printf("  period %u us (%u.%02u fps, chunk-time estimate)\n",
                        (unsigned) period,
                        (unsigned) (MICROSECONDS_PER_SECOND / period),
                        (unsigned) (MICROSECONDS_PER_SECOND * PERCENT / period % PERCENT));
        }

        if (verbose && stats.pixels != CODEC_FRAME_PIXELS) {
            std::printf("  WRONG SIZE: expected %u pixels\n", (unsigned) CODEC_FRAME_PIXELS);
        }

        previous_end_us = end_us;
        index++;
    }

    result.complete_frames = index;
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
