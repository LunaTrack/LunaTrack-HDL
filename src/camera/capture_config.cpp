#include "camera/capture_config.hpp"

#include "camera/camera_timing.hpp"

namespace ft::camera {

namespace {

// Output size the FPGA requires, and the image sizes the crop window cuts it from.
constexpr std::int32_t OUTPUT_SIZE = 224;
constexpr std::int32_t SUBSAMPLED_WIDTH = 320;
constexpr std::int32_t SUBSAMPLED_HEIGHT = 240;
constexpr std::int32_t FULL_WIDTH = 640;
constexpr std::int32_t FULL_HEIGHT = 480;

// The exposure register holds 12 bits of rows.
constexpr std::uint32_t EXPOSURE_ROWS_MAX = 0x0FFFU;

// Anti-flicker registers of the esp32-camera table, restored when it is off.
constexpr std::uint32_t TABLE_FLICKER_STEP = 0x078U;
constexpr std::uint32_t TABLE_EXPOSURE_LEVELS[] = { 0x0FEU, 0x1E0U, 0x1E0U, 0x1E0U };

// GC0308 page 0 and page 1 registers (datasheet register list).
constexpr std::uint8_t REG_HBLANK = 0x01U;
constexpr std::uint8_t REG_VBLANK = 0x02U;
constexpr std::uint8_t REG_EXPOSURE_HIGH = 0x03U;
constexpr std::uint8_t REG_EXPOSURE_LOW = 0x04U;
constexpr std::uint8_t REG_ROW_START_HIGH = 0x05U;     // 0x05..0x08: row and column start
constexpr std::uint8_t REG_WINDOW_HEIGHT_HIGH = 0x09U; // 0x09..0x0C: window height and width
constexpr std::uint8_t REG_VS_ST = 0x0DU;
constexpr std::uint8_t REG_VS_ET = 0x0EU;
constexpr std::uint8_t REG_VB_HB = 0x0FU;
constexpr std::uint8_t REG_RSH_WIDTH = 0x10U;
constexpr std::uint8_t REG_TSP_WIDTH = 0x11U;
constexpr std::uint8_t REG_SH_DELAY = 0x12U;
constexpr std::uint8_t REG_CISCTL_MODE1 = 0x14U;
constexpr std::uint8_t REG_CISCTL_MODE3 = 0x15U;
constexpr std::uint8_t REG_BLOCK_ENABLE1 = 0x20U;
constexpr std::uint8_t REG_DEBUG_MODE2 = 0x2EU;
constexpr std::uint8_t REG_CROP_MODE = 0x46U;
constexpr std::uint8_t REG_CROP_Y1 = 0x47U;
constexpr std::uint8_t REG_CROP_X1 = 0x48U;
constexpr std::uint8_t REG_GLOBAL_GAIN = 0x50U;
constexpr std::uint8_t REG_DN_BILAT_B_BASE = 0x62U;
constexpr std::uint8_t REG_EDGE12_EFFECT = 0x77U;
constexpr std::uint8_t REG_LSC_ROW_CENTRE = 0x91U;
constexpr std::uint8_t REG_LSC_COL_CENTRE = 0x92U;
constexpr std::uint8_t REG_LUMA_CONTRAST = 0xB3U;
constexpr std::uint8_t REG_LUMA_OFFSET = 0xB5U;
constexpr std::uint8_t REG_AEC_MODE3 = 0xD2U;
constexpr std::uint8_t REG_AEC_TARGET_Y = 0xD3U;
constexpr std::uint8_t REG_FLICKER_STEP_HIGH = 0xE2U;
constexpr std::uint8_t REG_EXPOSURE_LEVEL_1_HIGH = 0xE4U;
constexpr std::uint8_t REG_SUBSAMPLE = 0x54U; // page 1

// Bits within those registers.
constexpr std::uint8_t MIRROR = 0x01U;
constexpr std::uint8_t UPSIDE_DOWN = 0x02U;
constexpr std::uint8_t CFA_SELECT = 0x30U; // CISCTL_mode1 bits 5:4
constexpr std::uint8_t LSC_ENABLE = 0x01U; // block_enable1 bit 0
constexpr std::uint8_t DN_ENABLE = 0x04U;  // block_enable1 bit 2, noise removal
constexpr std::uint8_t AEC_EN = 0x80U;     // AEC_mode3 bit 7; the AEC also drives the gains
constexpr std::uint8_t TEST_IMAGE = 0x01U;
constexpr std::uint8_t CROP_ENABLE = 0x80U;
constexpr std::uint8_t EDGE1_EFFECT = 0xF0U;

// Analog pulse widths (restg/sh and tx/space): the table's, and the shortened ones
// that allow Hb 54 (guide §5.1).
constexpr std::uint8_t RSH_STOCK = 0x26U;
constexpr std::uint8_t TSP_STOCK = 0x0DU;
constexpr std::uint8_t RSH_SHORT = 0x24U;
constexpr std::uint8_t TSP_SHORT = 0x0CU;

// Contrast is a 2.6 fixed-point gain: 0x40 is 1.0.
constexpr std::int32_t CONTRAST_UNITY = 0x40;

std::uint8_t low_byte(std::uint32_t value) {
    return (std::uint8_t) (value & 0xFFU);
}

std::uint8_t high_nibble(std::uint32_t value) {
    return (std::uint8_t) ((value >> 8U) & 0x0FU);
}

// Appends ops to the output if all fit.
class OpWriter {
public:
    // Camera and entry label every op; the call site names both.
    // NOLINTNEXTLINE(bugprone-easily-swappable-parameters)
    OpWriter(RegOp* ops, std::size_t capacity, std::uint8_t camera, std::uint8_t entry)
        : ops(ops), capacity(capacity), camera(camera), entry(entry) {}

    void add(std::uint8_t page, std::uint8_t reg, std::uint8_t value, std::uint8_t mask = 0xFFU) {
        if (this->count >= this->capacity) {
            this->overflow = true;
            return;
        }
        this->ops[this->count++] = RegOp { this->camera, page, reg, value, mask, this->entry };
    }

    std::size_t result() const {
        return this->overflow ? 0U : this->count;
    }

private:
    RegOp*       ops;
    std::size_t  capacity;
    std::uint8_t camera;
    std::uint8_t entry;
    std::size_t  count = 0U;
    bool         overflow = false;
};

// Even-skip needs even exposures: rounds down, but not below 2.
std::uint32_t even_rows(std::uint32_t rows, const TimingPlan& plan) {
    if (!plan.even_exposure()) return rows;
    rows &= ~1U;
    return rows < 2U ? 2U : rows;
}

// The registers of a timing plan, always in the same order and number, so two
// plans compare index by index.
class TimingRegisters {
public:
    explicit TimingRegisters(const TimingPlan& plan) {
        const std::uint32_t crop_x = plan.crop_x;
        const std::uint32_t crop_y = plan.crop_y;
        const std::uint8_t  crop_mode
            = plan.crop ? (std::uint8_t) (CROP_ENABLE | (((crop_y >> 8U) & 0x03U) << 4U) | ((crop_x >> 8U) & 0x07U)) : 0U;

        // The window start first: a live pan latches at the next frame start, and the
        // CFA phase and lens-shading centre follow it.
        this->add(0U, REG_ROW_START_HIGH, (std::uint8_t) (plan.row_start >> 8U));
        this->add(0U, (std::uint8_t) (REG_ROW_START_HIGH + 1U), low_byte(plan.row_start));
        this->add(0U, (std::uint8_t) (REG_ROW_START_HIGH + 2U), (std::uint8_t) (plan.col_start >> 8U));
        this->add(0U, (std::uint8_t) (REG_ROW_START_HIGH + 3U), low_byte(plan.col_start));
        this->add(0U, REG_CISCTL_MODE1, plan.cfa, CFA_SELECT);
        this->add(0U, REG_LSC_ROW_CENTRE, plan.lsc_row);
        this->add(0U, REG_LSC_COL_CENTRE, plan.lsc_col);
        this->add(0U, REG_BLOCK_ENABLE1, plan.lsc ? LSC_ENABLE : 0U, LSC_ENABLE);
        this->add(0U, REG_WINDOW_HEIGHT_HIGH, (std::uint8_t) (plan.win_height >> 8U));
        this->add(0U, (std::uint8_t) (REG_WINDOW_HEIGHT_HIGH + 1U), low_byte(plan.win_height));
        this->add(0U, (std::uint8_t) (REG_WINDOW_HEIGHT_HIGH + 2U), (std::uint8_t) (plan.win_width >> 8U));
        this->add(0U, (std::uint8_t) (REG_WINDOW_HEIGHT_HIGH + 3U), low_byte(plan.win_width));
        this->add(0U, REG_VS_ST, plan.st);
        this->add(0U, REG_VS_ET, plan.et);
        this->add(0U, REG_HBLANK, low_byte(plan.hb));
        this->add(0U, REG_VBLANK, low_byte(plan.vb));
        this->add(0U, REG_VB_HB, (std::uint8_t) (((unsigned) high_nibble(plan.vb) << 4U) | high_nibble(plan.hb)));
        this->add(0U, REG_SH_DELAY, plan.sh_delay);
        this->add(0U, REG_RSH_WIDTH, plan.short_pulses ? RSH_SHORT : RSH_STOCK);
        this->add(0U, REG_TSP_WIDTH, plan.short_pulses ? TSP_SHORT : TSP_STOCK);
        this->add(0U, REG_CISCTL_MODE3, plan.output_mode);
        this->add(0U, REG_CROP_MODE, crop_mode);
        this->add(0U, REG_CROP_Y1, low_byte(crop_y));
        this->add(0U, REG_CROP_X1, low_byte(crop_x));
        this->add(1U, REG_SUBSAMPLE, plan.subsample);
    }

    std::array<RegOp, TIMING_BLOCK_OPS> list {};

private:
    void add(std::uint8_t page, std::uint8_t reg, std::uint8_t value, std::uint8_t mask = 0xFFU) {
        this->list[this->count++] = RegOp { 0U, page, reg, value, mask, 0xFFU };
    }

    std::size_t count = 0U;
};

} // namespace

const ParamInfo* find_param(std::uint8_t param) {
    for (const ParamInfo& info : PARAMS) {
        if ((std::uint8_t) info.param == param) return &info;
    }
    return nullptr;
}

std::int32_t roi_x_max(std::int32_t roi_scale) {
    return (roi_scale == 0 ? SUBSAMPLED_WIDTH : FULL_WIDTH) - OUTPUT_SIZE;
}

std::int32_t roi_y_max(std::int32_t roi_scale) {
    return (roi_scale == 0 ? SUBSAMPLED_HEIGHT : FULL_HEIGHT) - OUTPUT_SIZE;
}

// Maps a parameter to its field. Global fields need target 0xFF, camera fields a
// camera index; anything else has no field.
static std::int32_t* field(CaptureConfig& config, Param param, std::uint8_t target) {
    if (target == TARGET_GLOBAL) {
        switch (param) {
        case Param::XCLK_KHZ:
            return &config.global.xclk_khz;
        case Param::LED_PWM_HZ:
            return &config.global.led_pwm_hz;
        case Param::LED_POLICY:
            return &config.global.led_policy;
        case Param::TURBO_ENABLE:
            return &config.global.turbo_enable;
        default:
            return nullptr;
        }
    }
    if (target >= CAMERA_COUNT) return nullptr;

    CameraConfig& camera = config.cameras[target];
    switch (param) {
    case Param::LED_DUTY:
        return &camera.led_duty;
    case Param::FLIP_X:
        return &camera.flip_x;
    case Param::FLIP_Y:
        return &camera.flip_y;
    case Param::ROI_SCALE:
        return &camera.roi_scale;
    case Param::ROI_X:
        return &camera.roi_x;
    case Param::ROI_Y:
        return &camera.roi_y;
    case Param::AEC_ENABLE:
        return &camera.aec_enable;
    case Param::AEC_TARGET:
        return &camera.aec_target;
    case Param::EXPOSURE_US:
        return &camera.exposure_us;
    case Param::GAIN:
        return &camera.gain;
    case Param::BRIGHTNESS:
        return &camera.brightness;
    case Param::CONTRAST:
        return &camera.contrast;
    case Param::SHARPNESS:
        return &camera.sharpness;
    case Param::DENOISE:
        return &camera.denoise;
    case Param::ANTI_BANDING:
        return &camera.anti_banding;
    case Param::VBLANK_ROWS:
        return &camera.vblank_rows;
    case Param::HBLANK_PIXELS:
        return &camera.hblank_pixels;
    case Param::TEST_PATTERN:
        return &camera.test_pattern;
    case Param::FPS_TARGET:
        return &camera.fps_target;
    case Param::FPS_UNLOCK:
        return &camera.fps_unlock;
    default:
        return nullptr;
    }
}

bool get_value(const CaptureConfig& config, Param param, std::uint8_t target, std::int32_t& value) {
    const std::int32_t* source = field(const_cast<CaptureConfig&>(config), param, target);
    if (source == nullptr) return false;
    value = *source;
    return true;
}

// The target selects the field; the value is what goes into it.
// NOLINTNEXTLINE(bugprone-easily-swappable-parameters)
bool set_value(CaptureConfig& config, Param param, std::uint8_t target, std::int32_t value) {
    std::int32_t* destination = field(config, param, target);
    if (destination == nullptr) return false;
    *destination = value;
    return true;
}

std::uint32_t exposure_rows(std::int32_t exposure_us, const TimingPlan& plan) {
    if (plan.row_pclks_x2 == 0U || plan.pclk_hz == 0U) return 1U;

    // rows = time x PCLK / row length, rounded to the nearest row.
    const std::uint64_t numerator = (std::uint64_t) (std::uint32_t) exposure_us * plan.pclk_hz * 2U;
    const std::uint64_t denominator = (std::uint64_t) plan.row_pclks_x2 * 1000000U;
    std::uint64_t       rows = (numerator + denominator / 2U) / denominator;

    if (rows < 1U) rows = 1U;
    if (rows > plan.frame_rows) rows = plan.frame_rows;
    if (rows > EXPOSURE_ROWS_MAX) rows = EXPOSURE_ROWS_MAX;
    return even_rows((std::uint32_t) rows, plan);
}

std::int32_t exposure_time_us(std::uint32_t rows, const TimingPlan& plan) {
    if (plan.pclk_hz == 0U) return 0;
    const std::uint64_t half_pclks = (std::uint64_t) rows * plan.row_pclks_x2;
    const std::uint64_t divisor = 2U * (std::uint64_t) plan.pclk_hz;
    return (std::int32_t) ((half_pclks * 1000000U + divisor / 2U) / divisor);
}

std::uint32_t flicker_step_rows(std::int32_t anti_banding, const TimingPlan& plan) {
    std::uint32_t step = TABLE_FLICKER_STEP;
    if (anti_banding != 0 && plan.row_pclks_x2 != 0U) {
        // Half a mains period: 2 x PCLK / (row length x2 x 2 x mains frequency), rounded.
        const std::uint64_t divisor = 2U * (std::uint64_t) plan.row_pclks_x2 * (std::uint32_t) anti_banding;
        step = (std::uint32_t) ((2U * (std::uint64_t) plan.pclk_hz + divisor / 2U) / divisor);
        if (step == 0U) step = 1U;
        if (step > EXPOSURE_ROWS_MAX) step = EXPOSURE_ROWS_MAX;
    }
    return even_rows(step, plan);
}

// Camera index, parameter and entry are distinct fields; callers pass them by name.
// NOLINTBEGIN(bugprone-easily-swappable-parameters)
std::size_t plan_camera_param(const CameraConfig& camera,
                              std::uint8_t        camera_index,
                              Param               param,
                              const TimingPlan&   plan,
                              std::uint8_t        entry,
                              RegOp*              ops,
                              std::size_t         capacity) {
    // NOLINTEND(bugprone-easily-swappable-parameters)
    OpWriter out(ops, capacity, camera_index, entry);

    switch (param) {
    case Param::FLIP_X:
        out.add(0U, REG_CISCTL_MODE1, camera.flip_x != 0 ? MIRROR : 0U, MIRROR);
        break;
    case Param::FLIP_Y:
        out.add(0U, REG_CISCTL_MODE1, camera.flip_y != 0 ? UPSIDE_DOWN : 0U, UPSIDE_DOWN);
        break;
    case Param::AEC_ENABLE:
        out.add(0U, REG_AEC_MODE3, camera.aec_enable != 0 ? AEC_EN : 0U, AEC_EN);
        break;
    case Param::AEC_TARGET:
        out.add(0U, REG_AEC_TARGET_Y, (std::uint8_t) camera.aec_target);
        break;
    case Param::EXPOSURE_US: {
        // Only manual exposure is written; the AEC owns the register while it runs.
        if (camera.aec_enable != 0) break;
        const std::uint32_t rows = exposure_rows(camera.exposure_us, plan);
        out.add(0U, REG_EXPOSURE_HIGH, high_nibble(rows));
        out.add(0U, REG_EXPOSURE_LOW, low_byte(rows));
        break;
    }
    case Param::GAIN:
        out.add(0U, REG_GLOBAL_GAIN, (std::uint8_t) camera.gain);
        break;
    case Param::BRIGHTNESS:
        out.add(0U, REG_LUMA_OFFSET, (std::uint8_t) (std::int8_t) camera.brightness);
        break;
    case Param::CONTRAST:
        out.add(0U, REG_LUMA_CONTRAST, (std::uint8_t) ((camera.contrast * CONTRAST_UNITY + 50) / 100));
        break;
    case Param::SHARPNESS:
        out.add(0U, REG_EDGE12_EFFECT, (std::uint8_t) ((std::uint32_t) camera.sharpness << 4U), EDGE1_EFFECT);
        break;
    case Param::DENOISE:
        // Off is the block's enable bit. A base of 0 with the block running does not
        // switch the filter off but fills the picture with noise, so it is never written.
        if (camera.denoise != 0) out.add(0U, REG_DN_BILAT_B_BASE, (std::uint8_t) (camera.denoise * 8));
        out.add(0U, REG_BLOCK_ENABLE1, camera.denoise != 0 ? DN_ENABLE : 0U, DN_ENABLE);
        break;
    case Param::ANTI_BANDING: {
        // A step of half a mains period, and exposure levels at the largest multiple
        // of it that fits the frame, so the frame rate stays fixed. Off, the table's
        // levels, but none longer than the frame (a short turbo frame would stretch).
        const std::uint32_t step = flicker_step_rows(camera.anti_banding, plan);
        std::uint32_t       levels[4]
            = { TABLE_EXPOSURE_LEVELS[0], TABLE_EXPOSURE_LEVELS[1], TABLE_EXPOSURE_LEVELS[2], TABLE_EXPOSURE_LEVELS[3] };
        if (camera.anti_banding != 0) {
            std::uint32_t multiple = plan.frame_rows / step == 0U ? 1U : plan.frame_rows / step;
            if (multiple * step > EXPOSURE_ROWS_MAX) multiple = EXPOSURE_ROWS_MAX / step;
            for (std::uint32_t& level : levels) level = multiple * step;
        } else {
            for (std::uint32_t& level : levels) {
                if (level > plan.frame_rows) level = plan.frame_rows;
                level = even_rows(level, plan);
            }
        }
        out.add(0U, REG_FLICKER_STEP_HIGH, high_nibble(step));
        out.add(0U, (std::uint8_t) (REG_FLICKER_STEP_HIGH + 1U), low_byte(step));
        for (std::uint8_t index = 0U; index < 4U; ++index) {
            const std::uint8_t reg = (std::uint8_t) (REG_EXPOSURE_LEVEL_1_HIGH + 2U * index);
            out.add(0U, reg, high_nibble(levels[index]));
            out.add(0U, (std::uint8_t) (reg + 1U), low_byte(levels[index]));
        }
        break;
    }
    case Param::TEST_PATTERN:
        out.add(0U, REG_DEBUG_MODE2, camera.test_pattern != 0 ? TEST_IMAGE : 0U, TEST_IMAGE);
        break;
    default:
        return 0U;
    }

    return out.result();
}

// Camera index and entry are distinct fields; callers pass them by name.
// NOLINTBEGIN(bugprone-easily-swappable-parameters)
std::size_t plan_timing_block(const TimingPlan& plan,
                              const TimingPlan* previous,
                              std::uint8_t      camera_index,
                              std::uint8_t      entry,
                              RegOp*            ops,
                              std::size_t       capacity) {
    // NOLINTEND(bugprone-easily-swappable-parameters)
    const TimingRegisters next(plan);
    OpWriter              out(ops, capacity, camera_index, entry);

    if (previous == nullptr) {
        for (const RegOp& op : next.list) out.add(op.page, op.reg, op.value, op.mask);
        return out.result();
    }

    const TimingRegisters before(*previous);
    for (std::size_t index = 0U; index < TIMING_BLOCK_OPS; ++index) {
        const RegOp& op = next.list[index];
        if ((before.list[index].value & op.mask) == (op.value & op.mask)) continue;
        out.add(op.page, op.reg, op.value, op.mask);
    }
    return out.result();
}

std::size_t plan_camera_setup(const CameraConfig& camera,
                              std::uint8_t        camera_index,
                              const TimingPlan&   plan,
                              RegOp*              ops,
                              std::size_t         capacity) {
    if (capacity < CAMERA_SETUP_OPS) return 0U;

    std::size_t count = plan_timing_block(plan, nullptr, camera_index, 0xFFU, ops, capacity);
    for (const ParamInfo& info : PARAMS) {
        if (info.global || info.read_only || info.param == Param::RAW_REG) continue;
        count += plan_camera_param(camera, camera_index, info.param, plan, 0xFFU, ops + count, capacity - count);
    }
    return count;
}

bool is_timing_param(Param param) {
    switch (param) {
    case Param::ROI_SCALE:
    case Param::ROI_X:
    case Param::ROI_Y:
    case Param::VBLANK_ROWS:
    case Param::HBLANK_PIXELS:
    case Param::FPS_TARGET:
    case Param::FPS_UNLOCK:
        return true;
    default:
        return false;
    }
}

bool valid_value(Param param, std::int32_t value) {
    // Anti-banding takes only the two mains frequencies or off.
    if (param == Param::ANTI_BANDING) return value == 0 || value == 50 || value == 60;
    // A frame-rate target is off (Standard) or a turbo rate; the unlock is checked
    // against the whole request.
    if (param == Param::FPS_TARGET) return value == 0 || (value >= FPS_TARGET_MIN && value <= FPS_TARGET_MAX);
    return true;
}

bool depends_on_timing(Param param) {
    return param == Param::EXPOSURE_US || param == Param::ANTI_BANDING;
}

bool changes_timing(Param param) {
    return param == Param::XCLK_KHZ || param == Param::TURBO_ENABLE || is_timing_param(param);
}

} // namespace ft::camera
