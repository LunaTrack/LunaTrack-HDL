#include "camera/camera_timing.hpp"

namespace ft::camera {

namespace {

// Standard readout: the esp32-camera table's 648 x 488 window from row and column
// 0, Sh_delay 42 and St = Et = 2 (P0 0x05..0x0E, 0x12).
constexpr std::uint16_t FULL_WIDTH = 648U;
constexpr std::uint16_t FULL_HEIGHT = 488U;
constexpr std::uint8_t  STANDARD_SH_DELAY = 42U;
constexpr std::uint8_t  STANDARD_ST = 2U;
constexpr std::uint8_t  STANDARD_ET = 2U;

// Turbo readout: Sh_delay at its minimum, St = Et = 0, and windows 8 rows and
// columns larger than the output (the sensor drops 4 on each side), so the output
// is 224 x 224 directly: Zoom 232 x 232, Wide 456 x 456 halved by the ISP, and
// even-skip 456 x 464 whose rows the sensor halves (output h / 2 - 8).
constexpr std::uint8_t  TURBO_SH_DELAY = 32U;
constexpr std::uint16_t ZOOM_WINDOW = 232U;
constexpr std::uint16_t WIDE_WINDOW = 456U;
constexpr std::uint16_t SKIP_WINDOW_HEIGHT = 464U;

// Even-skip reads the window top 4 * floor(min(ROI_Y, 12) / 2): the window has
// 24 rows of room, and the start must stay even.
constexpr std::int32_t SKIP_ROI_Y_MAX = 12;

constexpr std::uint32_t ROW_OVERHEAD = 4U; // datasheet: row = Hb + Sh_delay + width + 4
constexpr std::uint16_t VB_MIN = 4U;       // smallest VB with a working exposure (St = Et = 0)
constexpr std::uint32_t REG12_MAX = 0x0FFFU;

// P0 0x15 output_mode (bits 7:6 = 01 is even skip) and P1 0x54 subsample ratios.
constexpr std::uint8_t OUTPUT_MODE_NORMAL = 0x0AU;
constexpr std::uint8_t OUTPUT_MODE_EVEN_SKIP = 0x4AU;
constexpr std::uint8_t SUBSAMPLE_HALF = 0x22U;
constexpr std::uint8_t SUBSAMPLE_NONE = 0x11U;
constexpr std::uint8_t SUBSAMPLE_COLUMNS = 0x12U; // rows 1:1 (the sensor skips them), columns 1:2

// CFA select (P0 0x14 bits 5:4) for an even start, and the lens-shading centre of
// the table (row 240, column 320 in ~4 px units) with its usable ranges (guide §13).
constexpr std::uint8_t CFA_EVEN = 0x10U;
constexpr std::uint8_t LSC_TABLE_ROW = 0x3CU;
constexpr std::uint8_t LSC_TABLE_COL = 0x50U;
constexpr std::int32_t LSC_CENTRE_ROW = 240;
constexpr std::int32_t LSC_CENTRE_COL = 320;
constexpr std::int32_t LSC_ROW_UNITS_MAX = 0x7F;
constexpr std::int32_t LSC_COL_UNITS_MAX = 0xFF;
constexpr std::int32_t LSC_UNIT = 4;

// One way to read a frame.
struct Shape {
    ReadoutMode   mode = ReadoutMode::WINDOW;
    bool          short_pulses = false;
    std::uint16_t win_height = 0U;
    std::uint16_t win_width = 0U;
    std::uint16_t row_start = 0U;
    std::uint16_t col_start = 0U;
    std::uint8_t  subsample = 0U;
    std::uint8_t  output_mode = 0U;
    std::uint32_t fixed_x2 = 0U; // row length without Hb, in half PCLKs
};

Shape turbo_shape(const CameraConfig& camera, ReadoutMode mode, bool short_pulses) {
    Shape shape;
    shape.mode = mode;
    shape.short_pulses = short_pulses;
    shape.output_mode = OUTPUT_MODE_NORMAL;

    if (camera.roi_scale != 0) {
        // Zoom: the ROI in full-resolution pixels is the window itself.
        shape.win_height = ZOOM_WINDOW;
        shape.win_width = ZOOM_WINDOW;
        shape.row_start = (std::uint16_t) camera.roi_y;
        shape.col_start = (std::uint16_t) camera.roi_x;
        shape.subsample = SUBSAMPLE_NONE;
    } else if (mode == ReadoutMode::WINDOW) {
        // Wide: the ROI is in subsampled pixels, so the window is twice its size.
        shape.win_height = WIDE_WINDOW;
        shape.win_width = WIDE_WINDOW;
        shape.row_start = (std::uint16_t) (2 * camera.roi_y);
        shape.col_start = (std::uint16_t) (2 * camera.roi_x);
        shape.subsample = SUBSAMPLE_HALF;
    } else {
        const std::int32_t roi_y = camera.roi_y < SKIP_ROI_Y_MAX ? camera.roi_y : SKIP_ROI_Y_MAX;
        shape.win_height = SKIP_WINDOW_HEIGHT;
        shape.win_width = WIDE_WINDOW;
        shape.row_start = (std::uint16_t) (4 * (roi_y / 2));
        shape.col_start = (std::uint16_t) (2 * camera.roi_x);
        shape.subsample = SUBSAMPLE_COLUMNS;
        shape.output_mode = OUTPUT_MODE_EVEN_SKIP;
    }

    // Even-skip rows are Hb + Sh_delay + width / 2 + 3.5 (guide §11 Q3).
    shape.fixed_x2 = mode == ReadoutMode::WINDOW_SKIP ? 2U * TURBO_SH_DELAY + shape.win_width + 2U * ROW_OVERHEAD - 1U
                                                      : 2U * (TURBO_SH_DELAY + shape.win_width + ROW_OVERHEAD);
    return shape;
}

std::uint16_t hb_floor(bool short_pulses) {
    return short_pulses ? HB_FLOOR_SHORT : HB_FLOOR_STOCK;
}

std::uint32_t clamp_reg12(std::uint32_t value) {
    return value > REG12_MAX ? REG12_MAX : value;
}

// Frames per second x 100 for a row length in half PCLKs and a frame in rows.
// The three are named at every call site.
// NOLINTNEXTLINE(bugprone-easily-swappable-parameters)
std::uint32_t rate_x100(std::uint32_t pclk_hz, std::uint32_t row_pclks_x2, std::uint32_t frame_rows) {
    const std::uint64_t frame_x2 = (std::uint64_t) row_pclks_x2 * frame_rows;
    if (frame_x2 == 0U) return 0U;
    return (std::uint32_t) ((std::uint64_t) pclk_hz * 200U / frame_x2);
}

// Highest rate of a shape: Hb at its floor plus the margin, VB at its minimum.
// NOLINTNEXTLINE(bugprone-easily-swappable-parameters)
std::uint32_t shape_max_x100(const Shape& shape, std::uint32_t pclk_hz, std::uint16_t hb_margin) {
    const std::uint32_t hb = clamp_reg12((std::uint32_t) hb_floor(shape.short_pulses) + hb_margin);
    return rate_x100(pclk_hz, 2U * hb + shape.fixed_x2, (std::uint32_t) shape.win_height + VB_MIN);
}

// The shapes a camera may use, in order of preference: stock pulses before the
// shortened ones, which only an unlocked camera uses, and in Wide the normal
// readout before even-skip. Returns how many were written.
std::size_t turbo_shapes(const CameraConfig& camera, std::array<Shape, 3>& shapes) {
    const bool  unlocked = camera.fps_unlock != 0;
    std::size_t count = 0U;
    if (camera.roi_scale != 0) {
        shapes[count++] = turbo_shape(camera, ReadoutMode::WINDOW, false);
        if (unlocked) shapes[count++] = turbo_shape(camera, ReadoutMode::WINDOW, true);
    } else {
        shapes[count++] = turbo_shape(camera, ReadoutMode::WINDOW, false);
        shapes[count++] = turbo_shape(camera, ReadoutMode::WINDOW_SKIP, false);
        if (unlocked) shapes[count++] = turbo_shape(camera, ReadoutMode::WINDOW_SKIP, true);
    }
    return count;
}

// CFA phase and lens-shading centre for a window start (guide §11 Q2, §13).
void place_window(TimingPlan& plan) {
    const unsigned row_odd = plan.row_start & 1U;
    const unsigned col_odd = plan.col_start & 1U;
    plan.cfa = (std::uint8_t) ((0x01U ^ (row_odd << 1U) ^ col_odd) << 4U);

    const std::int32_t centre_row = LSC_CENTRE_ROW - (std::int32_t) plan.row_start;
    const std::int32_t centre_col = LSC_CENTRE_COL - (std::int32_t) plan.col_start;
    plan.lsc = centre_row >= 0 && centre_row <= LSC_UNIT * LSC_ROW_UNITS_MAX && centre_col >= 0
               && centre_col <= LSC_UNIT * LSC_COL_UNITS_MAX;
    plan.lsc_row = plan.lsc ? (std::uint8_t) (centre_row / LSC_UNIT) : LSC_TABLE_ROW;
    plan.lsc_col = plan.lsc ? (std::uint8_t) (centre_col / LSC_UNIT) : LSC_TABLE_COL;
}

TimingPlan plan_standard(const CameraConfig& camera, const TimingInputs& inputs) {
    TimingPlan plan;
    plan.mode = ReadoutMode::FULL;
    plan.win_height = FULL_HEIGHT;
    plan.win_width = FULL_WIDTH;
    plan.sh_delay = STANDARD_SH_DELAY;
    plan.st = STANDARD_ST;
    plan.et = STANDARD_ET;
    plan.output_mode = OUTPUT_MODE_NORMAL;
    plan.subsample = camera.roi_scale == 0 ? SUBSAMPLE_HALF : SUBSAMPLE_NONE;
    plan.crop = true;
    plan.crop_x = (std::uint16_t) camera.roi_x;
    plan.crop_y = (std::uint16_t) camera.roi_y;
    plan.cfa = CFA_EVEN;
    plan.lsc = true;
    plan.lsc_row = LSC_TABLE_ROW;
    plan.lsc_col = LSC_TABLE_COL;

    plan.hb = (std::uint16_t) clamp_reg12((std::uint32_t) camera.hblank_pixels + inputs.hb_margin);
    plan.row_pclks_x2 = 2U * ((std::uint32_t) plan.hb + plan.sh_delay + plan.win_width + ROW_OVERHEAD);

    // Under turbo's faster clock, VB grows so that the frame lasts as long as it
    // would at XCLK_KHZ, and the camera keeps its Standard rate.
    std::uint32_t vb = (std::uint32_t) camera.vblank_rows;
    if (inputs.turbo && inputs.pclk_standard_hz != 0U && inputs.pclk_standard_hz != inputs.pclk_hz) {
        const std::uint64_t rows = (std::uint64_t) (vb + FULL_HEIGHT) * inputs.pclk_hz;
        const std::uint64_t scaled = (rows + inputs.pclk_standard_hz / 2U) / inputs.pclk_standard_hz;
        if (scaled > (std::uint64_t) FULL_HEIGHT + vb) vb = (std::uint32_t) (scaled - FULL_HEIGHT);
    }
    plan.vb = (std::uint16_t) clamp_reg12(vb);
    return plan;
}

TimingPlan plan_turbo(const CameraConfig& camera, const TimingInputs& inputs) {
    const std::int32_t limit = camera.fps_unlock != 0 ? FPS_TARGET_MAX : FPS_TARGET_LOCKED_MAX;
    std::int32_t       target = camera.fps_target;
    if (target < FPS_TARGET_MIN) target = FPS_TARGET_MIN;
    if (target > limit) target = limit;

    // The first shape that reaches the target, else the fastest (the last).
    std::array<Shape, 3> shapes {};
    const std::size_t    count = turbo_shapes(camera, shapes);
    Shape                shape = shapes[count - 1U];
    for (std::size_t index = 0U; index < count; ++index) {
        if (shape_max_x100(shapes[index], inputs.pclk_hz, inputs.hb_margin) >= (std::uint32_t) target * 100U) {
            shape = shapes[index];
            break;
        }
    }

    TimingPlan plan;
    plan.mode = shape.mode;
    plan.short_pulses = shape.short_pulses;
    plan.win_height = shape.win_height;
    plan.win_width = shape.win_width;
    plan.row_start = shape.row_start;
    plan.col_start = shape.col_start;
    plan.sh_delay = TURBO_SH_DELAY;
    plan.output_mode = shape.output_mode;
    plan.subsample = shape.subsample;
    place_window(plan);

    // Hb-first padding: the longest row that still reaches the target with VB at
    // its minimum, up to HB_PAD_MAX, then the watchdog's margin on top.
    const std::uint32_t min_rows = (std::uint32_t) shape.win_height + VB_MIN;
    const std::uint64_t pclk_x2 = 2U * (std::uint64_t) inputs.pclk_hz;
    const std::uint64_t row_max_x2 = pclk_x2 / ((std::uint64_t) target * min_rows);
    std::uint32_t       hb = row_max_x2 > shape.fixed_x2 ? (std::uint32_t) ((row_max_x2 - shape.fixed_x2) / 2U) : 0U;
    if (hb > HB_PAD_MAX) hb = HB_PAD_MAX;
    if (hb < hb_floor(shape.short_pulses)) hb = hb_floor(shape.short_pulses);
    plan.hb = (std::uint16_t) clamp_reg12(hb + inputs.hb_margin);
    plan.row_pclks_x2 = 2U * plan.hb + shape.fixed_x2;

    // VB fills the rest: the most rows that still reach the target.
    std::uint64_t rows = pclk_x2 / ((std::uint64_t) target * plan.row_pclks_x2);
    if (rows < min_rows) rows = min_rows;
    plan.vb = (std::uint16_t) clamp_reg12((std::uint32_t) (rows - shape.win_height));
    return plan;
}

} // namespace

bool operator==(const TimingPlan& left, const TimingPlan& right) {
    return left.mode == right.mode && left.short_pulses == right.short_pulses && left.row_start == right.row_start
           && left.col_start == right.col_start && left.win_height == right.win_height && left.win_width == right.win_width
           && left.hb == right.hb && left.vb == right.vb && left.sh_delay == right.sh_delay && left.st == right.st
           && left.et == right.et && left.output_mode == right.output_mode && left.subsample == right.subsample
           && left.crop == right.crop && left.crop_x == right.crop_x && left.crop_y == right.crop_y && left.cfa == right.cfa
           && left.lsc == right.lsc && left.lsc_row == right.lsc_row && left.lsc_col == right.lsc_col
           && left.pclk_hz == right.pclk_hz && left.row_pclks_x2 == right.row_pclks_x2 && left.frame_rows == right.frame_rows
           && left.fps_x100 == right.fps_x100;
}

TimingPlan plan_timing(const CameraConfig& camera, const TimingInputs& inputs) {
    TimingPlan plan = inputs.turbo && camera.fps_target != 0 ? plan_turbo(camera, inputs) : plan_standard(camera, inputs);
    plan.pclk_hz = inputs.pclk_hz;
    plan.frame_rows = (std::uint32_t) plan.vb + plan.win_height;
    plan.fps_x100 = rate_x100(plan.pclk_hz, plan.row_pclks_x2, plan.frame_rows);
    return plan;
}

std::uint32_t fps_max_x100(const CameraConfig& camera, std::uint32_t pclk_turbo_hz, std::uint16_t hb_margin) {
    std::array<Shape, 3> shapes {};
    const std::size_t    count = turbo_shapes(camera, shapes);
    std::uint32_t        best = 0U;
    for (std::size_t index = 0U; index < count; ++index) {
        const std::uint32_t rate = shape_max_x100(shapes[index], pclk_turbo_hz, hb_margin);
        if (rate > best) best = rate;
    }
    return best;
}

void DriftWatchdog::restart(std::uint32_t now_ms) {
    this->phase = Phase::SETTLE;
    this->next_ms = now_ms + SETTLE_MS;
    this->sample_count = 0U;
    this->fallback = false;
    this->hits = 0U;
}

bool DriftWatchdog::due(std::uint32_t now_ms) const {
    // The difference handles the wrap of the millisecond clock.
    return this->phase != Phase::IDLE && (std::int32_t) (now_ms - this->next_ms) >= 0;
}

bool DriftWatchdog::feed(std::uint32_t now_ms, const DriftReading& reading) {
    this->next_ms = now_ms + READ_INTERVAL_MS;

    switch (this->phase) {
    case Phase::IDLE:
        return false;
    case Phase::SETTLE:
    case Phase::BASELINE: {
        this->phase = Phase::BASELINE;
        this->samples[this->sample_count++] = reading.blc;
        if (this->sample_count < BASELINE_READS) return false;

        // The median of each register: one odd reading does not move it.
        bool all_zero = true;
        for (std::size_t reg = 0U; reg < this->baseline.size(); ++reg) {
            std::array<std::uint8_t, BASELINE_READS> values {};
            for (std::size_t index = 0U; index < BASELINE_READS; ++index) values[index] = this->samples[index][reg];
            for (std::size_t pass = 0U; pass < BASELINE_READS; ++pass) {
                for (std::size_t index = 0U; index + 1U < BASELINE_READS; ++index) {
                    if (values[index] > values[index + 1U]) {
                        const std::uint8_t swap = values[index];
                        values[index] = values[index + 1U];
                        values[index + 1U] = swap;
                    }
                }
            }
            this->baseline[reg] = values[BASELINE_READS / 2U];
            all_zero = all_zero && this->baseline[reg] == 0U;
        }
        this->fallback = all_zero;
        this->phase = Phase::WATCH;
        return false;
    }
    case Phase::WATCH:
        break;
    }

    bool hit = false;
    if (this->fallback) {
        hit = reading.aec_on && reading.exposure_rows <= reading.exposure_floor_rows && reading.luma >= LUMA_WHITE;
    } else {
        for (std::size_t reg = 0U; reg < this->baseline.size(); ++reg) {
            hit = hit || (unsigned) reading.blc[reg] >= (unsigned) this->baseline[reg] + RISE;
        }
    }
    this->hits = hit ? this->hits + 1U : 0U;
    if (this->hits < TRIGGER_READS) return false;
    this->hits = 0U;
    return true;
}

} // namespace ft::camera
