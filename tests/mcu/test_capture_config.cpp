#include <array>
#include <cassert>
#include <cstdint>
#include <cstdio>
#include <cstring>

#include "camera/capture_config.hpp"
#include "log/log_ring.hpp"

namespace {

using ft::camera::CameraConfig;
using ft::camera::CaptureConfig;
using ft::camera::Param;
using ft::camera::RegOp;

constexpr std::uint32_t XCLK_HZ = 24615384U; // 320 MHz / 13

// Finds the op writing reg on page; returns nullptr when there is none.
// Page and register follow the GC0308 addressing order.
// NOLINTNEXTLINE(bugprone-easily-swappable-parameters)
const RegOp* find_op(const RegOp* ops, std::size_t count, std::uint8_t page, std::uint8_t reg) {
    for (std::size_t index = 0U; index < count; ++index) {
        if (ops[index].page == page && ops[index].reg == reg) return &ops[index];
    }
    return nullptr;
}

void test_parameter_table() {
    // Every parameter number is unique and findable; unknown numbers are not.
    for (const ft::camera::ParamInfo& info : ft::camera::PARAMS) {
        assert(ft::camera::find_param((std::uint8_t) info.param) == &info);
        assert(info.minimum <= info.maximum);
    }
    assert(ft::camera::find_param(0x00U) == nullptr);
    assert(ft::camera::find_param(0xFFU) == nullptr);
    assert(ft::camera::find_param((std::uint8_t) Param::XCLK_KHZ)->stopped);
    assert(ft::camera::find_param((std::uint8_t) Param::CHIP_ID)->read_only);

    // Values round-trip through the config; global and camera targets do not mix.
    CaptureConfig config;
    std::int32_t  value = 0;
    assert(ft::camera::set_value(config, Param::FLIP_X, 2U, 1));
    assert(ft::camera::get_value(config, Param::FLIP_X, 2U, value) && value == 1);
    assert(config.cameras[1].flip_x == 0);
    assert(!ft::camera::set_value(config, Param::FLIP_X, ft::camera::TARGET_GLOBAL, 1));
    assert(!ft::camera::set_value(config, Param::XCLK_KHZ, 0U, 20000));
    assert(!ft::camera::set_value(config, Param::FLIP_X, 3U, 1));
    assert(!ft::camera::get_value(config, Param::CHIP_ID, 0U, value));

    // Crop window limits follow the scale.
    assert(ft::camera::roi_x_max(0) == 96 && ft::camera::roi_y_max(0) == 16);
    assert(ft::camera::roi_x_max(1) == 416 && ft::camera::roi_y_max(1) == 256);
    assert(config.cameras[0].roi_x == ft::camera::roi_x_max(0) / 2);
}

void test_timing() {
    // The default timing reproduces the measured 24.6 fps: a 1000-PCLK row and a
    // 500-row frame at 12.3 MHz.
    const CameraConfig camera;
    const auto         timing = ft::camera::sensor_timing(XCLK_HZ, camera);
    assert(timing.pclk_hz == XCLK_HZ / 2U);
    assert(timing.row_pclks == 1000U);
    assert(timing.frame_rows == 500U);

    // 8 ms is 98.5 rows: rounded to 98, which reads back as 7,963 us (7,962.5 rounded up).
    const std::uint32_t rows = ft::camera::exposure_rows(8000, timing);
    assert(rows == 98U);
    assert(ft::camera::exposure_time_us(rows, timing) == 7963);

    // Exposure is clamped to one row and to the frame.
    assert(ft::camera::exposure_rows(1, timing) == 1U);
    assert(ft::camera::exposure_rows(1000000, timing) == 500U);
}

void test_register_plans() {
    CameraConfig           camera;
    std::array<RegOp, 16U> ops {};

    // Flip writes only its bit of CISCTL_mode1.
    camera.flip_y = 1;
    std::size_t count = ft::camera::plan_camera_param(camera, 1U, Param::FLIP_Y, XCLK_HZ, 4U, ops.data(), ops.size());
    assert(count == 1U);
    assert(ops[0].camera == 1U && ops[0].page == 0U && ops[0].reg == 0x14U);
    assert(ops[0].value == 0x02U && ops[0].mask == 0x02U && ops[0].entry == 4U);

    // Manual exposure is written only with the AEC off: rows in 0x03 (high nibble) and 0x04.
    camera.exposure_us = 8000;
    count = ft::camera::plan_camera_param(camera, 0U, Param::EXPOSURE_US, XCLK_HZ, 0U, ops.data(), ops.size());
    assert(count == 0U);
    camera.aec_enable = 0;
    count = ft::camera::plan_camera_param(camera, 0U, Param::EXPOSURE_US, XCLK_HZ, 0U, ops.data(), ops.size());
    assert(count == 2U);
    assert(find_op(ops.data(), count, 0U, 0x03U)->value == 0x00U);
    assert(find_op(ops.data(), count, 0U, 0x04U)->value == 98U);

    // The crop window at full scale: origin 416, 256 needs the high bits in 0x46.
    camera.roi_scale = 1;
    camera.roi_x = 416;
    camera.roi_y = 256;
    count = ft::camera::plan_camera_param(camera, 0U, Param::ROI_X, XCLK_HZ, 0U, ops.data(), ops.size());
    assert(count == 3U);
    assert(find_op(ops.data(), count, 0U, 0x46U)->value == (0x80U | (1U << 4U) | 1U));
    assert(find_op(ops.data(), count, 0U, 0x47U)->value == 0x00U);
    assert(find_op(ops.data(), count, 0U, 0x48U)->value == 0xA0U);
    count = ft::camera::plan_camera_param(camera, 0U, Param::ROI_SCALE, XCLK_HZ, 0U, ops.data(), ops.size());
    assert(count == 1U && ops[0].page == 1U && ops[0].reg == 0x54U && ops[0].value == 0x11U);

    // Contrast 150 % is 0x60 in 2.6; brightness -10 is two's complement; sharpness
    // writes the upper nibble of 0x77 only.
    camera.contrast = 150;
    count = ft::camera::plan_camera_param(camera, 0U, Param::CONTRAST, XCLK_HZ, 0U, ops.data(), ops.size());
    assert(count == 1U && ops[0].reg == 0xB3U && ops[0].value == 0x60U);
    camera.brightness = -10;
    count = ft::camera::plan_camera_param(camera, 0U, Param::BRIGHTNESS, XCLK_HZ, 0U, ops.data(), ops.size());
    assert(count == 1U && ops[0].reg == 0xB5U && ops[0].value == 0xF6U);
    camera.sharpness = 5;
    count = ft::camera::plan_camera_param(camera, 0U, Param::SHARPNESS, XCLK_HZ, 0U, ops.data(), ops.size());
    assert(count == 1U && ops[0].value == 0x50U && ops[0].mask == 0xF0U);

    // Blanking shares 0x0F: VBLANK owns the upper nibble, HBLANK the lower one.
    camera.vblank_rows = 0x123;
    count = ft::camera::plan_camera_param(camera, 0U, Param::VBLANK_ROWS, XCLK_HZ, 0U, ops.data(), ops.size());
    assert(count == 2U);
    assert(find_op(ops.data(), count, 0U, 0x02U)->value == 0x23U);
    assert(find_op(ops.data(), count, 0U, 0x0FU)->value == 0x10U && find_op(ops.data(), count, 0U, 0x0FU)->mask == 0xF0U);
    camera.hblank_pixels = 0x2AB;
    count = ft::camera::plan_camera_param(camera, 0U, Param::HBLANK_PIXELS, XCLK_HZ, 0U, ops.data(), ops.size());
    assert(find_op(ops.data(), count, 0U, 0x01U)->value == 0xABU);
    assert(find_op(ops.data(), count, 0U, 0x0FU)->value == 0x02U && find_op(ops.data(), count, 0U, 0x0FU)->mask == 0x0FU);

    // Anti-banding at 50 Hz with the default timing: 12,308 rows/s, a step of 123
    // rows, and levels of 4 steps (492 rows) inside the 500-row frame.
    CameraConfig flicker;
    flicker.anti_banding = 50;
    count = ft::camera::plan_camera_param(flicker, 0U, Param::ANTI_BANDING, XCLK_HZ, 0U, ops.data(), ops.size());
    assert(count == 10U);
    assert(find_op(ops.data(), count, 0U, 0xE2U)->value == 0x00U && find_op(ops.data(), count, 0U, 0xE3U)->value == 123U);
    assert(find_op(ops.data(), count, 0U, 0xE4U)->value == 0x01U && find_op(ops.data(), count, 0U, 0xE5U)->value == 0xECU);
    flicker.anti_banding = 0;
    count = ft::camera::plan_camera_param(flicker, 0U, Param::ANTI_BANDING, XCLK_HZ, 0U, ops.data(), ops.size());
    assert(find_op(ops.data(), count, 0U, 0xE3U)->value == 0x78U); // the table's value

    // Too little room plans nothing; global parameters have no register.
    assert(ft::camera::plan_camera_param(flicker, 0U, Param::ANTI_BANDING, XCLK_HZ, 0U, ops.data(), 4U) == 0U);
    assert(ft::camera::plan_camera_param(camera, 0U, Param::XCLK_KHZ, XCLK_HZ, 0U, ops.data(), ops.size()) == 0U);

    // AEC enable is AEC_mode3 (P0 0xD2) bit 7.
    camera.aec_enable = 1;
    count = ft::camera::plan_camera_param(camera, 0U, Param::AEC_ENABLE, XCLK_HZ, 0U, ops.data(), ops.size());
    assert(count == 1U && ops[0].reg == 0xD2U && ops[0].value == 0x80U && ops[0].mask == 0x80U);

    // Anti-banding takes 0, 50 or 60 only.
    assert(ft::camera::valid_value(Param::ANTI_BANDING, 60) && !ft::camera::valid_value(Param::ANTI_BANDING, 1));
    assert(ft::camera::valid_value(Param::GAIN, 1));

    assert(ft::camera::changes_timing(Param::HBLANK_PIXELS) && !ft::camera::changes_timing(Param::GAIN));
    assert(ft::camera::depends_on_timing(Param::EXPOSURE_US) && !ft::camera::depends_on_timing(Param::FLIP_X));
}

std::uint32_t fake_clock_ms = 0U;

std::uint32_t fake_now_ms() {
    return fake_clock_ms;
}

void test_log_ring() {
    ft::log::LogRing ring;
    ring.set_clock(fake_now_ms);
    ring.set_level(ft::log::Level::INFO);

    // Lines below the level are discarded; a trailing newline is dropped.
    fake_clock_ms = 1234U;
    ring.write(ft::log::Level::DEBUG, "hidden");
    ring.write(ft::log::Level::WARNING, "camera %u: %s\n", 2U, "fault");
    ft::log::LogLine line;
    assert(ring.pop(line));
    assert(line.level == ft::log::Level::WARNING && line.timestamp_ms == 1234U && line.dropped_before == 0U);
    assert(line.text_bytes == 15U && std::memcmp(line.text.data(), "camera 2: fault", 15U) == 0);
    assert(!ring.pop(line));

    // A long line is cut to the frame limit and ends with the mark.
    char long_text[400];
    std::memset(long_text, 'x', sizeof(long_text) - 1U);
    long_text[sizeof(long_text) - 1U] = '\0';
    ring.write(ft::log::Level::ERROR, "%s", long_text);
    assert(ring.pop(line) && line.text_bytes == ft::log::LINE_TEXT_MAX);
    assert(std::memcmp(line.text.data() + ft::log::LINE_TEXT_MAX - 3U, "...", 3U) == 0);

    // A line of exactly the limit plus its newline is whole, not cut.
    long_text[ft::log::LINE_TEXT_MAX] = '\0';
    ring.write(ft::log::Level::ERROR, "%s\n", long_text);
    assert(ring.pop(line) && line.text_bytes == ft::log::LINE_TEXT_MAX && line.text[ft::log::LINE_TEXT_MAX - 1U] == 'x');

    // The cut never splits a UTF-8 character: 2-byte characters after one ASCII byte.
    char wide_text[400];
    wide_text[0] = 'a';
    for (std::size_t index = 1U; index + 2U < sizeof(wide_text); index += 2U) {
        wide_text[index] = (char) 0xC3;
        wide_text[index + 1U] = (char) 0xA9;
    }
    wide_text[sizeof(wide_text) - 1U] = '\0';
    ring.write(ft::log::Level::ERROR, "%s", wide_text);
    assert(ring.pop(line) && line.text_bytes == ft::log::LINE_TEXT_MAX - 1U);
    assert((std::uint8_t) line.text[line.text_bytes - 4U] == 0xA9U);

    // A sink sees each kept line at once; a line it logs itself does not recurse.
    struct SinkProbe {
        ft::log::LogRing* ring;
        unsigned int      calls;
    } probe { &ring, 0U };
    ring.set_sink(
        [](void* context) {
            auto* sink_probe = static_cast<SinkProbe*>(context);
            ++sink_probe->calls;
            sink_probe->ring->write(ft::log::Level::INFO, "from the sink");
        },
        &probe);
    ring.write(ft::log::Level::DEBUG, "below the level");
    ring.write(ft::log::Level::INFO, "kept");
    assert(probe.calls == 1U);
    ring.set_sink(nullptr, nullptr);
    ring.write(ft::log::Level::INFO, "after");
    assert(probe.calls == 1U);
    assert(ring.pop(line) && std::memcmp(line.text.data(), "kept", 4U) == 0);
    assert(ring.pop(line) && std::memcmp(line.text.data(), "from the sink", 13U) == 0);
    assert(ring.pop(line) && std::memcmp(line.text.data(), "after", 5U) == 0);
    assert(!ring.pop(line));

    // Overfilling drops the oldest lines and reports them with the next popped one.
    for (unsigned int index = 0U; index < 100U; ++index)
        ring.write(ft::log::Level::INFO, "line %03u with some padding text", index);
    assert(ring.dropped_total() > 0U);
    assert(ring.pop(line));
    assert(line.dropped_before == ring.dropped_total());
    char expected[16];
    std::snprintf(expected, sizeof(expected), "line %03u", (unsigned) ring.dropped_total());
    assert(std::memcmp(line.text.data(), expected, 8U) == 0);
    assert(ring.pop(line) && line.dropped_before == 0U);
}

} // namespace

int main() {
    test_parameter_table();
    test_timing();
    test_register_plans();
    test_log_ring();
    return 0;
}
