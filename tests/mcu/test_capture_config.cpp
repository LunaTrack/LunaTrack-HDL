#include <array>
#include <cassert>
#include <cstdint>
#include <cstdio>
#include <cstring>

#include "camera/camera_timing.hpp"
#include "camera/capture_config.hpp"
#include "log/log_ring.hpp"

namespace {

using ft::camera::CameraConfig;
using ft::camera::CaptureConfig;
using ft::camera::Param;
using ft::camera::ReadoutMode;
using ft::camera::RegOp;
using ft::camera::TimingInputs;
using ft::camera::TimingPlan;

constexpr std::uint32_t PCLK_STANDARD_HZ = 24615384U / 2U; // 640 MHz / 26 / 2
constexpr std::uint32_t PCLK_TURBO_HZ = 27826086U / 2U;    // 640 MHz / 23 / 2

TimingInputs standard_inputs() {
    TimingInputs inputs;
    inputs.pclk_hz = PCLK_STANDARD_HZ;
    inputs.pclk_standard_hz = PCLK_STANDARD_HZ;
    return inputs;
}

TimingInputs turbo_inputs(std::uint16_t hb_margin = 0U) {
    TimingInputs inputs;
    inputs.turbo = true;
    inputs.pclk_hz = PCLK_TURBO_HZ;
    inputs.pclk_standard_hz = PCLK_STANDARD_HZ;
    inputs.hb_margin = hb_margin;
    return inputs;
}

// A camera at a scale and frame-rate target, with the default (centred) ROI.
// NOLINTNEXTLINE(bugprone-easily-swappable-parameters)
CameraConfig turbo_camera(std::int32_t roi_scale, std::int32_t fps_target, std::int32_t fps_unlock = 0) {
    CameraConfig camera;
    camera.roi_scale = roi_scale;
    camera.roi_x = ft::camera::roi_x_max(roi_scale) / 2;
    camera.roi_y = ft::camera::roi_y_max(roi_scale) / 2;
    camera.fps_target = fps_target;
    camera.fps_unlock = fps_unlock;
    return camera;
}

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
    assert(ft::camera::find_param((std::uint8_t) Param::TURBO_ENABLE)->global);
    assert(ft::camera::find_param((std::uint8_t) Param::FPS_TARGET)->stopped);
    assert(ft::camera::find_param((std::uint8_t) Param::FRAME_RATE)->read_only);
    assert(ft::camera::find_param((std::uint8_t) Param::VBLANK_ROWS)->minimum == 5);
    assert(ft::camera::find_param((std::uint8_t) Param::HBLANK_PIXELS)->minimum == 84);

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
    assert(ft::camera::set_value(config, Param::TURBO_ENABLE, ft::camera::TARGET_GLOBAL, 1) && config.global.turbo_enable == 1);
    assert(ft::camera::set_value(config, Param::FPS_TARGET, 1U, 45) && config.cameras[1].fps_target == 45);
    assert(ft::camera::set_value(config, Param::FPS_UNLOCK, 1U, 1) && config.cameras[1].fps_unlock == 1);
    assert(!ft::camera::get_value(config, Param::FRAME_RATE, 0U, value));

    // Crop window limits follow the scale.
    assert(ft::camera::roi_x_max(0) == 96 && ft::camera::roi_y_max(0) == 16);
    assert(ft::camera::roi_x_max(1) == 416 && ft::camera::roi_y_max(1) == 256);
    assert(config.cameras[0].roi_x == ft::camera::roi_x_max(0) / 2);

    // A frame-rate target is 0 or 30 to 200.
    assert(ft::camera::valid_value(Param::FPS_TARGET, 0) && ft::camera::valid_value(Param::FPS_TARGET, 30));
    assert(ft::camera::valid_value(Param::FPS_TARGET, 200) && !ft::camera::valid_value(Param::FPS_TARGET, 29));
    assert(!ft::camera::valid_value(Param::FPS_TARGET, 1));
}

void test_standard_timing() {
    // The default timing reproduces the measured 24.6 fps: a 1000-PCLK row and a
    // 500-row frame at 12.3 MHz.
    const CameraConfig camera;
    const TimingPlan   plan = ft::camera::plan_timing(camera, standard_inputs());
    assert(plan.mode == ReadoutMode::FULL && !plan.short_pulses);
    assert(plan.win_width == 648U && plan.win_height == 488U && plan.row_start == 0U && plan.col_start == 0U);
    assert(plan.hb == 306U && plan.vb == 12U && plan.sh_delay == 42U && plan.st == 2U && plan.et == 2U);
    assert(plan.pclk_hz == PCLK_STANDARD_HZ);
    assert(plan.row_pclks_x2 == 2000U && plan.frame_rows == 500U && plan.fps_x100 == 2461U);
    assert(plan.crop && plan.crop_x == 48U && plan.crop_y == 8U && plan.subsample == 0x22U);
    assert(plan.cfa == 0x10U && plan.lsc && plan.lsc_row == 0x3CU && plan.lsc_col == 0x50U);

    // 8 ms is 98.5 rows: rounded to 98, which reads back as 7,963 us (7,962.5 rounded up).
    const std::uint32_t rows = ft::camera::exposure_rows(8000, plan);
    assert(rows == 98U);
    assert(ft::camera::exposure_time_us(rows, plan) == 7963);

    // Exposure is clamped to one row and to the frame.
    assert(ft::camera::exposure_rows(1, plan) == 1U);
    assert(ft::camera::exposure_rows(1000000, plan) == 500U);

    // A target is ignored without turbo, and a Standard camera under turbo keeps
    // its rate: VB grows from 12 to 77 at the faster clock.
    CameraConfig targeted = camera;
    targeted.fps_target = 60;
    assert(ft::camera::plan_timing(targeted, standard_inputs()) == plan);
    const TimingPlan padded = ft::camera::plan_timing(camera, turbo_inputs());
    assert(padded.mode == ReadoutMode::FULL && padded.hb == 306U && padded.vb == 77U);
    assert(padded.fps_x100 == 2462U);

    // The watchdog's margin goes onto HBLANK.
    assert(ft::camera::plan_timing(camera, turbo_inputs(32U)).hb == 338U);
}

void test_turbo_timing() {
    // Presets pad Hb first, up to 306, then VB; the rate reaches the target, and one
    // row more would miss it.
    struct Case {
        std::int32_t  scale;
        std::int32_t  target;
        ReadoutMode   mode;
        std::uint16_t hb;
        std::uint16_t vb;
        std::uint32_t fps_x100;
    };
    const Case cases[] = {
        { 1, 30, ReadoutMode::WINDOW, 306U, 575U, 3003U }, { 1, 45, ReadoutMode::WINDOW, 306U, 306U, 4505U },
        { 1, 60, ReadoutMode::WINDOW, 306U, 171U, 6014U }, { 0, 30, ReadoutMode::WINDOW, 306U, 125U, 3000U },
        { 0, 45, ReadoutMode::WINDOW, 180U, 4U, 4500U },   { 0, 60, ReadoutMode::WINDOW_SKIP, 231U, 4U, 6011U },
    };
    for (const Case& item : cases) {
        const TimingPlan plan = ft::camera::plan_timing(turbo_camera(item.scale, item.target), turbo_inputs());
        assert(plan.mode == item.mode && !plan.short_pulses);
        assert(plan.hb == item.hb && plan.vb == item.vb && plan.fps_x100 == item.fps_x100);
        assert(plan.fps_x100 >= (std::uint32_t) item.target * 100U);
        assert((std::uint64_t) PCLK_TURBO_HZ * 200U / ((std::uint64_t) plan.row_pclks_x2 * (plan.frame_rows + 1U))
               < (std::uint64_t) item.target * 100U);
        assert(plan.sh_delay == 32U && plan.st == 0U && plan.et == 0U && !plan.crop);
    }

    // Window shapes: Zoom 232 x 232 at the ROI, Wide 456 x 456 at twice it with the
    // ISP halving, even-skip 456 x 464 with only the columns halved.
    const TimingPlan zoom = ft::camera::plan_timing(turbo_camera(1, 60), turbo_inputs());
    assert(zoom.win_width == 232U && zoom.win_height == 232U && zoom.row_start == 128U && zoom.col_start == 208U);
    assert(zoom.subsample == 0x11U && zoom.output_mode == 0x0AU && zoom.row_pclks_x2 == 2U * (306U + 32U + 232U + 4U));
    const TimingPlan wide = ft::camera::plan_timing(turbo_camera(0, 45), turbo_inputs());
    assert(wide.win_width == 456U && wide.win_height == 456U && wide.row_start == 16U && wide.col_start == 96U);
    assert(wide.subsample == 0x22U);
    const TimingPlan skip = ft::camera::plan_timing(turbo_camera(0, 60), turbo_inputs());
    assert(skip.win_width == 456U && skip.win_height == 464U && skip.row_start == 16U && skip.col_start == 96U);
    assert(skip.subsample == 0x12U && skip.output_mode == 0x4AU && skip.even_exposure());
    assert(skip.row_pclks_x2 == 2U * 231U + 64U + 456U + 7U); // Hb + Sh + w / 2 + 3.5, doubled

    // Even-skip takes the window top from ROI_Y up to 12, rounded to even rows.
    CameraConfig low = turbo_camera(0, 60);
    low.roi_y = 16;
    assert(ft::camera::plan_timing(low, turbo_inputs()).row_start == 24U);
    low.roi_y = 7;
    assert(ft::camera::plan_timing(low, turbo_inputs()).row_start == 12U);

    // Locked targets stop at 60; an unlocked camera uses the shortened pulses only
    // where stock pulses cannot reach, and is clamped at its maximum.
    CameraConfig locked = turbo_camera(0, 100);
    assert(ft::camera::plan_timing(locked, turbo_inputs()).fps_x100 == 6011U);
    const TimingPlan stock = ft::camera::plan_timing(turbo_camera(1, 120, 1), turbo_inputs());
    assert(!stock.short_pulses && stock.fps_x100 >= 12000U);
    const TimingPlan fastest = ft::camera::plan_timing(turbo_camera(1, 200, 1), turbo_inputs());
    assert(fastest.short_pulses && fastest.hb == 54U && fastest.vb == 4U && fastest.fps_x100 == 18308U);
    const TimingPlan wide_fastest = ft::camera::plan_timing(turbo_camera(0, 100, 1), turbo_inputs());
    assert(wide_fastest.short_pulses && wide_fastest.mode == ReadoutMode::WINDOW_SKIP && wide_fastest.fps_x100 == 9363U);

    // FRAME_RATE_MAX per scale and unlock.
    assert(ft::camera::fps_max_x100(turbo_camera(1, 0), PCLK_TURBO_HZ, 0U) == 14414U);
    assert(ft::camera::fps_max_x100(turbo_camera(1, 0, 1), PCLK_TURBO_HZ, 0U) == 18308U);
    assert(ft::camera::fps_max_x100(turbo_camera(0, 0), PCLK_TURBO_HZ, 0U) == 7349U);
    assert(ft::camera::fps_max_x100(turbo_camera(0, 0, 1), PCLK_TURBO_HZ, 0U) == 9363U);

    // The margin lengthens the row; VB shrinks to keep the target where it can,
    // and the rate drops where it cannot.
    const TimingPlan zoom_margin = ft::camera::plan_timing(turbo_camera(1, 60), turbo_inputs(32U));
    assert(zoom_margin.hb == 338U && zoom_margin.vb == 150U && zoom_margin.fps_x100 == 6010U);
    const TimingPlan skip_margin = ft::camera::plan_timing(turbo_camera(0, 60), turbo_inputs(32U));
    assert(skip_margin.hb == 263U && skip_margin.vb == 4U && skip_margin.fps_x100 == 5646U);

    // CFA phase follows odd window starts (Zoom only); lens shading re-centres on
    // the window and turns off where its centre is out of range.
    CameraConfig odd = turbo_camera(1, 60);
    odd.roi_x = 209;
    assert(ft::camera::plan_timing(odd, turbo_inputs()).cfa == 0x00U);
    odd.roi_x = 208;
    odd.roi_y = 129;
    assert(ft::camera::plan_timing(odd, turbo_inputs()).cfa == 0x30U);
    odd.roi_x = 209;
    assert(ft::camera::plan_timing(odd, turbo_inputs()).cfa == 0x20U);
    assert(zoom.cfa == 0x10U && zoom.lsc && zoom.lsc_row == 28U && zoom.lsc_col == 28U);
    assert(wide.lsc && wide.lsc_row == 56U && wide.lsc_col == 56U);
    CameraConfig corner = turbo_camera(1, 60);
    corner.roi_x = 416;
    corner.roi_y = 256;
    const TimingPlan far = ft::camera::plan_timing(corner, turbo_inputs());
    assert(!far.lsc && far.lsc_row == 0x3CU && far.lsc_col == 0x50U);

    // Even-skip exposures are even: manual rows and the anti-flicker step.
    assert(ft::camera::exposure_rows(1000, skip) % 2U == 0U && ft::camera::exposure_rows(1, skip) == 2U);
    assert(ft::camera::flicker_step_rows(50, skip) % 2U == 0U);
}

void test_timing_block() {
    std::array<RegOp, 32U> ops {};

    // The Standard block repeats the table and override values, so writing it at
    // bring-up changes nothing.
    const CameraConfig camera;
    const TimingPlan   standard = ft::camera::plan_timing(camera, standard_inputs());
    std::size_t        count = ft::camera::plan_timing_block(standard, nullptr, 2U, 7U, ops.data(), ops.size());
    assert(count == ft::camera::TIMING_BLOCK_OPS);
    assert(ops[0].camera == 2U && ops[0].entry == 7U);
    const struct {
        std::uint8_t page, reg, value, mask;
    } expected[] = {
        { 0U, 0x05U, 0x00U, 0xFFU }, { 0U, 0x06U, 0x00U, 0xFFU }, { 0U, 0x07U, 0x00U, 0xFFU }, { 0U, 0x08U, 0x00U, 0xFFU },
        { 0U, 0x14U, 0x10U, 0x30U }, { 0U, 0x91U, 0x3CU, 0xFFU }, { 0U, 0x92U, 0x50U, 0xFFU }, { 0U, 0x20U, 0x01U, 0x01U },
        { 0U, 0x09U, 0x01U, 0xFFU }, { 0U, 0x0AU, 0xE8U, 0xFFU }, { 0U, 0x0BU, 0x02U, 0xFFU }, { 0U, 0x0CU, 0x88U, 0xFFU },
        { 0U, 0x0DU, 0x02U, 0xFFU }, { 0U, 0x0EU, 0x02U, 0xFFU }, { 0U, 0x01U, 0x32U, 0xFFU }, { 0U, 0x02U, 0x0CU, 0xFFU },
        { 0U, 0x0FU, 0x01U, 0xFFU }, { 0U, 0x12U, 0x2AU, 0xFFU }, { 0U, 0x10U, 0x26U, 0xFFU }, { 0U, 0x11U, 0x0DU, 0xFFU },
        { 0U, 0x15U, 0x0AU, 0xFFU }, { 0U, 0x46U, 0x80U, 0xFFU }, { 0U, 0x47U, 0x08U, 0xFFU }, { 0U, 0x48U, 0x30U, 0xFFU },
        { 1U, 0x54U, 0x22U, 0xFFU },
    };
    for (std::size_t index = 0U; index < count; ++index) {
        assert(ops[index].page == expected[index].page && ops[index].reg == expected[index].reg);
        assert(ops[index].value == expected[index].value && ops[index].mask == expected[index].mask);
    }

    // A Standard crop move writes only the crop origin that changed.
    CameraConfig moved = camera;
    moved.roi_x = 96;
    count = ft::camera::plan_timing_block(ft::camera::plan_timing(moved, standard_inputs()),
                                          &standard,
                                          0U,
                                          0U,
                                          ops.data(),
                                          ops.size());
    assert(count == 1U && ops[0].reg == 0x48U && ops[0].value == 96U);

    // The full-scale crop origin 416, 256 needs the high bits in 0x46.
    CameraConfig full = camera;
    full.roi_scale = 1;
    full.roi_x = 416;
    full.roi_y = 256;
    count = ft::camera::plan_timing_block(ft::camera::plan_timing(full, standard_inputs()),
                                          nullptr,
                                          0U,
                                          0U,
                                          ops.data(),
                                          ops.size());
    assert(find_op(ops.data(), count, 0U, 0x46U)->value == (0x80U | (1U << 4U) | 1U));
    assert(find_op(ops.data(), count, 0U, 0x47U)->value == 0x00U && find_op(ops.data(), count, 0U, 0x48U)->value == 0xA0U);
    assert(find_op(ops.data(), count, 1U, 0x54U)->value == 0x11U);

    // A live Zoom pan in turbo writes the start, CFA and lens shading, nothing else.
    const TimingPlan zoom = ft::camera::plan_timing(turbo_camera(1, 60), turbo_inputs());
    CameraConfig     panned = turbo_camera(1, 60);
    panned.roi_x = 209;
    panned.roi_y = 140;
    count = ft::camera::plan_timing_block(ft::camera::plan_timing(panned, turbo_inputs()), &zoom, 0U, 0U, ops.data(), ops.size());
    for (std::size_t index = 0U; index < count; ++index) {
        const std::uint8_t reg = ops[index].reg;
        assert(reg == 0x06U || reg == 0x08U || reg == 0x14U || reg == 0x91U || reg == 0x92U);
    }
    assert(find_op(ops.data(), count, 0U, 0x06U)->value == 140U && find_op(ops.data(), count, 0U, 0x08U)->value == 209U);
    assert(find_op(ops.data(), count, 0U, 0x14U)->value == 0x00U);

    // Turbo turns the crop off, and Hb and VB share 0x0F; the shortened pulses
    // change 0x10 and 0x11.
    count = ft::camera::plan_timing_block(zoom, &standard, 0U, 0U, ops.data(), ops.size());
    assert(find_op(ops.data(), count, 0U, 0x46U)->value == 0x00U);
    assert(find_op(ops.data(), count, 0U, 0x02U)->value == 171U && find_op(ops.data(), count, 0U, 0x12U)->value == 32U);
    const TimingPlan fastest = ft::camera::plan_timing(turbo_camera(1, 200, 1), turbo_inputs());
    count = ft::camera::plan_timing_block(fastest, &zoom, 0U, 0U, ops.data(), ops.size());
    assert(find_op(ops.data(), count, 0U, 0x10U)->value == 0x24U && find_op(ops.data(), count, 0U, 0x11U)->value == 0x0CU);
    assert(find_op(ops.data(), count, 0U, 0x01U)->value == 54U && find_op(ops.data(), count, 0U, 0x0FU)->value == 0x00U);

    // Too little room plans nothing; an equal plan writes nothing.
    assert(ft::camera::plan_timing_block(zoom, nullptr, 0U, 0U, ops.data(), 4U) == 0U);
    assert(ft::camera::plan_timing_block(zoom, &zoom, 0U, 0U, ops.data(), ops.size()) == 0U);
}

void test_register_plans() {
    CameraConfig           camera;
    std::array<RegOp, 16U> ops {};
    const TimingPlan       plan = ft::camera::plan_timing(camera, standard_inputs());

    // Flip writes only its bit of CISCTL_mode1.
    camera.flip_y = 1;
    std::size_t count = ft::camera::plan_camera_param(camera, 1U, Param::FLIP_Y, plan, 4U, ops.data(), ops.size());
    assert(count == 1U);
    assert(ops[0].camera == 1U && ops[0].page == 0U && ops[0].reg == 0x14U);
    assert(ops[0].value == 0x02U && ops[0].mask == 0x02U && ops[0].entry == 4U);

    // Manual exposure is written only with the AEC off: rows in 0x03 (high nibble) and 0x04.
    camera.exposure_us = 8000;
    count = ft::camera::plan_camera_param(camera, 0U, Param::EXPOSURE_US, plan, 0U, ops.data(), ops.size());
    assert(count == 0U);
    camera.aec_enable = 0;
    count = ft::camera::plan_camera_param(camera, 0U, Param::EXPOSURE_US, plan, 0U, ops.data(), ops.size());
    assert(count == 2U);
    assert(find_op(ops.data(), count, 0U, 0x03U)->value == 0x00U);
    assert(find_op(ops.data(), count, 0U, 0x04U)->value == 98U);

    // The timing parameters have no registers of their own.
    for (const Param param : { Param::ROI_SCALE,
                               Param::ROI_X,
                               Param::ROI_Y,
                               Param::VBLANK_ROWS,
                               Param::HBLANK_PIXELS,
                               Param::FPS_TARGET,
                               Param::FPS_UNLOCK }) {
        assert(ft::camera::is_timing_param(param));
        assert(ft::camera::plan_camera_param(camera, 0U, param, plan, 0U, ops.data(), ops.size()) == 0U);
    }
    assert(!ft::camera::is_timing_param(Param::GAIN));

    // Contrast 150 % is 0x60 in 2.6; brightness -10 is two's complement; sharpness
    // writes the upper nibble of 0x77 only.
    camera.contrast = 150;
    count = ft::camera::plan_camera_param(camera, 0U, Param::CONTRAST, plan, 0U, ops.data(), ops.size());
    assert(count == 1U && ops[0].reg == 0xB3U && ops[0].value == 0x60U);
    camera.brightness = -10;
    count = ft::camera::plan_camera_param(camera, 0U, Param::BRIGHTNESS, plan, 0U, ops.data(), ops.size());
    assert(count == 1U && ops[0].reg == 0xB5U && ops[0].value == 0xF6U);
    camera.sharpness = 5;
    count = ft::camera::plan_camera_param(camera, 0U, Param::SHARPNESS, plan, 0U, ops.data(), ops.size());
    assert(count == 1U && ops[0].value == 0x50U && ops[0].mask == 0xF0U);

    // The noise filter: a level sets the base (0x62) and enables the block (0x20 bit 2);
    // 0 disables the block and never writes a base of 0.
    camera.denoise = 3;
    count = ft::camera::plan_camera_param(camera, 0U, Param::DENOISE, plan, 0U, ops.data(), ops.size());
    assert(count == 2U && ops[0].reg == 0x62U && ops[0].value == 24U);
    assert(ops[1].reg == 0x20U && ops[1].value == 0x04U && ops[1].mask == 0x04U);
    camera.denoise = 0;
    count = ft::camera::plan_camera_param(camera, 0U, Param::DENOISE, plan, 0U, ops.data(), ops.size());
    assert(count == 1U && ops[0].reg == 0x20U && ops[0].value == 0x00U && ops[0].mask == 0x04U);
    camera.denoise = 1;

    // Anti-banding at 50 Hz with the default timing: 12,308 rows/s, a step of 123
    // rows, and levels of 4 steps (492 rows) inside the 500-row frame.
    CameraConfig flicker;
    flicker.anti_banding = 50;
    count = ft::camera::plan_camera_param(flicker, 0U, Param::ANTI_BANDING, plan, 0U, ops.data(), ops.size());
    assert(count == 10U);
    assert(find_op(ops.data(), count, 0U, 0xE2U)->value == 0x00U && find_op(ops.data(), count, 0U, 0xE3U)->value == 123U);
    assert(find_op(ops.data(), count, 0U, 0xE4U)->value == 0x01U && find_op(ops.data(), count, 0U, 0xE5U)->value == 0xECU);
    flicker.anti_banding = 0;
    count = ft::camera::plan_camera_param(flicker, 0U, Param::ANTI_BANDING, plan, 0U, ops.data(), ops.size());
    assert(find_op(ops.data(), count, 0U, 0xE3U)->value == 0x78U); // the table's value
    assert(find_op(ops.data(), count, 0U, 0xE7U)->value == 0xE0U); // 480 fits the 500-row frame

    // Off, the table's levels are clamped into a short turbo frame (Zoom at the
    // fastest: 236 rows), so the frame never stretches.
    const TimingPlan fastest = ft::camera::plan_timing(turbo_camera(1, 200, 1), turbo_inputs());
    count = ft::camera::plan_camera_param(flicker, 0U, Param::ANTI_BANDING, fastest, 0U, ops.data(), ops.size());
    assert(find_op(ops.data(), count, 0U, 0xE6U)->value == 0x00U && find_op(ops.data(), count, 0U, 0xE7U)->value == 236U);

    // A camera set up from its reset gets the timing block and every parameter, which
    // always fit CAMERA_SETUP_OPS (manual exposure adds two registers). The test
    // pattern comes last, so it would be the one missing.
    std::array<RegOp, ft::camera::CAMERA_SETUP_OPS> setup {};
    count = ft::camera::plan_camera_setup(camera, 2U, plan, setup.data(), setup.size());
    assert(count > ft::camera::TIMING_BLOCK_OPS && count <= setup.size());
    assert(find_op(setup.data(), count, 0U, 0x46U) != nullptr && find_op(setup.data(), count, 0U, 0x04U)->value == 98U);
    assert(find_op(setup.data(), count, 0U, 0xEBU) != nullptr && setup[count - 1U].camera == 2U);
    assert(setup[count - 1U].reg == 0x2EU);
    assert(ft::camera::plan_camera_setup(camera, 2U, plan, setup.data(), setup.size() - 1U) == 0U);

    // Too little room plans nothing; global parameters have no register.
    assert(ft::camera::plan_camera_param(flicker, 0U, Param::ANTI_BANDING, plan, 0U, ops.data(), 4U) == 0U);
    assert(ft::camera::plan_camera_param(camera, 0U, Param::XCLK_KHZ, plan, 0U, ops.data(), ops.size()) == 0U);

    // AEC enable is AEC_mode3 (P0 0xD2) bit 7.
    camera.aec_enable = 1;
    count = ft::camera::plan_camera_param(camera, 0U, Param::AEC_ENABLE, plan, 0U, ops.data(), ops.size());
    assert(count == 1U && ops[0].reg == 0xD2U && ops[0].value == 0x80U && ops[0].mask == 0x80U);

    // Anti-banding takes 0, 50 or 60 only.
    assert(ft::camera::valid_value(Param::ANTI_BANDING, 60) && !ft::camera::valid_value(Param::ANTI_BANDING, 1));
    assert(ft::camera::valid_value(Param::GAIN, 1));

    assert(ft::camera::changes_timing(Param::HBLANK_PIXELS) && !ft::camera::changes_timing(Param::GAIN));
    assert(ft::camera::changes_timing(Param::TURBO_ENABLE) && ft::camera::changes_timing(Param::FPS_TARGET));
    assert(ft::camera::depends_on_timing(Param::EXPOSURE_US) && !ft::camera::depends_on_timing(Param::FLIP_X));
}

ft::camera::DriftReading blc_reading(std::uint8_t first, std::uint8_t second, std::uint8_t third) {
    ft::camera::DriftReading reading;
    reading.blc = { first, second, third };
    return reading;
}

void test_drift_watchdog() {
    ft::camera::DriftWatchdog watchdog;
    assert(!watchdog.due(0U));

    // 10 s to settle, then a 5 s median baseline (one odd reading does not move it).
    watchdog.restart(1000U);
    assert(!watchdog.due(10999U) && watchdog.due(11000U));
    std::uint32_t      now = 11000U;
    const std::uint8_t baseline_reads[5][3]
        = { { 0x3E, 0x41, 0x3E }, { 0x3F, 0x41, 0x3F }, { 0x60, 0x41, 0x3E }, { 0x3E, 0x41, 0x3E }, { 0x3F, 0x41, 0x3F } };
    for (const auto& read : baseline_reads) {
        assert(!watchdog.feed(now, blc_reading(read[0], read[1], read[2])));
        assert(!watchdog.due(now + 999U) && watchdog.due(now + 1000U));
        now += 1000U;
    }
    assert(!watchdog.no_signal());

    // One reading per second from here on.
    const auto next_second = [&now] {
        now += 1000U;
        return now;
    };

    // Baseline 0x3F/0x41/0x3E: +7 never triggers; +8 triggers on the second reading in a row.
    assert(!watchdog.feed(now, blc_reading(0x46, 0x48, 0x45)));
    assert(!watchdog.feed(next_second(), blc_reading(0x47, 0x41, 0x3E)));
    assert(!watchdog.feed(next_second(), blc_reading(0x3F, 0x41, 0x3E)));
    assert(!watchdog.feed(next_second(), blc_reading(0x3F, 0x49, 0x3E)));
    assert(watchdog.feed(next_second(), blc_reading(0x3F, 0x4F, 0x3E)));

    // A zero baseline (shortened pulses) watches for a white image at the exposure floor.
    watchdog.restart(now);
    now += ft::camera::DriftWatchdog::SETTLE_MS;
    for (std::size_t index = 0U; index < ft::camera::DriftWatchdog::BASELINE_READS; ++index) {
        assert(!watchdog.feed(now, blc_reading(0U, 0U, 0U)));
        now += 1000U;
    }
    assert(watchdog.no_signal());
    ft::camera::DriftReading white = blc_reading(0x4F, 0x4F, 0x4F);
    white.aec_on = true;
    white.exposure_rows = 120U;
    white.exposure_floor_rows = 120U;
    white.luma = 0xF8U;
    ft::camera::DriftReading normal = white;
    normal.luma = 0x48U;
    ft::camera::DriftReading exposed = white;
    exposed.exposure_rows = 240U;
    ft::camera::DriftReading manual = white;
    manual.aec_on = false;
    assert(!watchdog.feed(next_second(), white));
    assert(!watchdog.feed(next_second(), normal));
    assert(!watchdog.feed(next_second(), exposed));
    assert(!watchdog.feed(next_second(), manual));
    assert(!watchdog.feed(next_second(), white));
    assert(watchdog.feed(next_second(), white));

    // The clock wraps after 49 days without stopping the schedule.
    watchdog.restart(0xFFFFF000U);
    assert(!watchdog.due(0xFFFFFFFFU) && watchdog.due(0x00002000U));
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

// Writes the timing of every turbo preset, scale, unlock and margin, and of
// Standard cameras, for the PC simulator's port of the rate formula.
void write_timing_vectors(const char* path) {
    // Binary, so that Windows writes the LF line endings of the file in testdata.
    std::FILE* file = std::fopen(path, "wb");
    assert(file != nullptr);
    if (file == nullptr) return;
    std::fprintf(file,
                 "{\n  \"description\": \"Camera timing plans (docs/CAMERA_TIMING.md). Generated by "
                 "tests/mcu/test_capture_config.cpp; check with scripts/test/test_mcu_transport.sh.\",\n"
                 "  \"pclk_standard_hz\": %u,\n  \"pclk_turbo_hz\": %u,\n  \"cases\": [",
                 (unsigned) PCLK_STANDARD_HZ,
                 (unsigned) PCLK_TURBO_HZ);
    const char* separator = "\n";
    const auto  emit = [&](const CameraConfig& camera, bool turbo, std::uint16_t margin) {
        const TimingInputs inputs = turbo ? turbo_inputs(margin) : [&] {
            TimingInputs standard = standard_inputs();
            standard.hb_margin = margin;
            return standard;
        }();
        const TimingPlan   plan = ft::camera::plan_timing(camera, inputs);
        std::fprintf(file,
                     "%s    { \"turbo\": %d, \"roi_scale\": %d, \"roi_x\": %d, \"roi_y\": %d, \"fps_target\": %d, "
                     "\"fps_unlock\": %d, \"hblank\": %d, \"vblank\": %d, \"hb_margin\": %u, \"mode\": %u, "
                     "\"short_pulses\": %d, \"hb\": %u, \"vb\": %u, \"row_pclks_x2\": %u, \"frame_rows\": %u, "
                     "\"fps_x100\": %u, \"fps_max_x100\": %u }",
                     separator,
                     turbo ? 1 : 0,
                     (int) camera.roi_scale,
                     (int) camera.roi_x,
                     (int) camera.roi_y,
                     (int) camera.fps_target,
                     (int) camera.fps_unlock,
                     (int) camera.hblank_pixels,
                     (int) camera.vblank_rows,
                     (unsigned) margin,
                     (unsigned) plan.mode,
                     plan.short_pulses ? 1 : 0,
                     (unsigned) plan.hb,
                     (unsigned) plan.vb,
                     (unsigned) plan.row_pclks_x2,
                     (unsigned) plan.frame_rows,
                     (unsigned) plan.fps_x100,
                     (unsigned) ft::camera::fps_max_x100(camera, PCLK_TURBO_HZ, margin));
        separator = ",\n";
    };
    for (const std::int32_t scale : { 0, 1 }) {
        for (const std::int32_t unlock : { 0, 1 }) {
            for (const std::int32_t target : { 30, 45, 50, 60, 75, 90, 120, 150, 200 }) {
                if (unlock == 0 && target > 60) continue;
                for (const std::uint16_t margin : { 0U, 32U, 96U }) emit(turbo_camera(scale, target, unlock), true, margin);
            }
        }
        CameraConfig standard;
        standard.roi_scale = scale;
        emit(standard, false, 0U);
        emit(standard, true, 0U);
        standard.hblank_pixels = 141;
        standard.vblank_rows = 5;
        emit(standard, false, 0U);
        emit(standard, true, 32U);
    }
    CameraConfig corner = turbo_camera(1, 60);
    corner.roi_x = 416;
    corner.roi_y = 256;
    emit(corner, true, 0U);
    std::fprintf(file, "\n  ]\n}\n");
    std::fclose(file);
}

} // namespace

int main(int argc, char** argv) {
    if (argc > 1) write_timing_vectors(argv[1]);
    test_parameter_table();
    test_standard_timing();
    test_turbo_timing();
    test_timing_block();
    test_register_plans();
    test_drift_watchdog();
    test_log_ring();
    return 0;
}
