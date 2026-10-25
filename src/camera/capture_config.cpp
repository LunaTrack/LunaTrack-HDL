#include "camera/capture_config.hpp"

namespace ft::camera {

namespace {

// Sensor window of the esp32-camera table (P0 0x09..0x0C) and its fixed sample and
// hold delay (P0 0x12): 648 x 488 pixels, 42 PCLKs.
constexpr std::uint32_t WINDOW_WIDTH = 648U;
constexpr std::uint32_t WINDOW_HEIGHT = 488U;
constexpr std::uint32_t SAMPLE_HOLD_DELAY = 42U;
constexpr std::uint32_t ROW_OVERHEAD = 4U;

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
constexpr std::uint8_t REG_VB_HB = 0x0FU;
constexpr std::uint8_t REG_CISCTL_MODE1 = 0x14U;
constexpr std::uint8_t REG_DEBUG_MODE2 = 0x2EU;
constexpr std::uint8_t REG_CROP_MODE = 0x46U;
constexpr std::uint8_t REG_CROP_Y1 = 0x47U;
constexpr std::uint8_t REG_CROP_X1 = 0x48U;
constexpr std::uint8_t REG_GLOBAL_GAIN = 0x50U;
constexpr std::uint8_t REG_DN_BILAT_B_BASE = 0x62U;
constexpr std::uint8_t REG_EDGE12_EFFECT = 0x77U;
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
constexpr std::uint8_t AEC_EN = 0x80U; // AEC_mode3 bit 7; the AEC also drives the gains
constexpr std::uint8_t TEST_IMAGE = 0x01U;
constexpr std::uint8_t CROP_ENABLE = 0x80U;
constexpr std::uint8_t EDGE1_EFFECT = 0xF0U;
constexpr std::uint8_t SUBSAMPLE_HALF = 0x22U;
constexpr std::uint8_t SUBSAMPLE_NONE = 0x11U;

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

// Exposure step that avoids flicker: half a mains period in rows.
std::uint32_t flicker_step_rows(std::int32_t mains_hz, const SensorTiming& timing) {
    const std::uint64_t row_rate_x2f = (std::uint64_t) timing.row_pclks * 2U * (std::uint32_t) mains_hz;
    const std::uint64_t step = ((std::uint64_t) timing.pclk_hz + row_rate_x2f / 2U) / row_rate_x2f;
    return step == 0U ? 1U : (std::uint32_t) step;
}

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

SensorTiming sensor_timing(std::uint32_t xclk_hz, const CameraConfig& camera) {
    SensorTiming timing;
    timing.pclk_hz = xclk_hz / 2U;
    timing.row_pclks = (std::uint32_t) camera.hblank_pixels + SAMPLE_HOLD_DELAY + WINDOW_WIDTH + ROW_OVERHEAD;
    timing.frame_rows = (std::uint32_t) camera.vblank_rows + WINDOW_HEIGHT;
    return timing;
}

std::uint32_t exposure_rows(std::int32_t exposure_us, const SensorTiming& timing) {
    if (timing.row_pclks == 0U || timing.pclk_hz == 0U) return 1U;

    // rows = time x PCLK / row length, rounded to the nearest row.
    const std::uint64_t numerator = (std::uint64_t) (std::uint32_t) exposure_us * timing.pclk_hz;
    const std::uint64_t denominator = (std::uint64_t) timing.row_pclks * 1000000U;
    std::uint64_t       rows = (numerator + denominator / 2U) / denominator;

    if (rows < 1U) rows = 1U;
    if (rows > timing.frame_rows) rows = timing.frame_rows;
    if (rows > EXPOSURE_ROWS_MAX) rows = EXPOSURE_ROWS_MAX;
    return (std::uint32_t) rows;
}

std::int32_t exposure_time_us(std::uint32_t rows, const SensorTiming& timing) {
    if (timing.pclk_hz == 0U) return 0;
    const std::uint64_t pclks = (std::uint64_t) rows * timing.row_pclks;
    return (std::int32_t) ((pclks * 1000000U + timing.pclk_hz / 2U) / timing.pclk_hz);
}

// Camera index, parameter and entry are distinct fields; callers pass them by name.
// NOLINTBEGIN(bugprone-easily-swappable-parameters)
std::size_t plan_camera_param(const CameraConfig& camera,
                              std::uint8_t        camera_index,
                              Param               param,
                              std::uint32_t       xclk_hz,
                              std::uint8_t        entry,
                              RegOp*              ops,
                              std::size_t         capacity) {
    // NOLINTEND(bugprone-easily-swappable-parameters)
    OpWriter           out(ops, capacity, camera_index, entry);
    const SensorTiming timing = sensor_timing(xclk_hz, camera);

    switch (param) {
    case Param::FLIP_X:
        out.add(0U, REG_CISCTL_MODE1, camera.flip_x != 0 ? MIRROR : 0U, MIRROR);
        break;
    case Param::FLIP_Y:
        out.add(0U, REG_CISCTL_MODE1, camera.flip_y != 0 ? UPSIDE_DOWN : 0U, UPSIDE_DOWN);
        break;
    case Param::ROI_SCALE:
        out.add(1U, REG_SUBSAMPLE, camera.roi_scale == 0 ? SUBSAMPLE_HALF : SUBSAMPLE_NONE);
        break;
    case Param::ROI_X:
    case Param::ROI_Y: {
        // Crop mode holds the enable bit and the high bits of both origins.
        const std::uint32_t x = (std::uint32_t) camera.roi_x;
        const std::uint32_t y = (std::uint32_t) camera.roi_y;
        out.add(0U, REG_CROP_MODE, (std::uint8_t) (CROP_ENABLE | (((y >> 8U) & 0x03U) << 4U) | ((x >> 8U) & 0x07U)));
        out.add(0U, REG_CROP_Y1, low_byte(y));
        out.add(0U, REG_CROP_X1, low_byte(x));
        break;
    }
    case Param::AEC_ENABLE:
        out.add(0U, REG_AEC_MODE3, camera.aec_enable != 0 ? AEC_EN : 0U, AEC_EN);
        break;
    case Param::AEC_TARGET:
        out.add(0U, REG_AEC_TARGET_Y, (std::uint8_t) camera.aec_target);
        break;
    case Param::EXPOSURE_US: {
        // Only manual exposure is written; the AEC owns the register while it runs.
        if (camera.aec_enable != 0) break;
        const std::uint32_t rows = exposure_rows(camera.exposure_us, timing);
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
        out.add(0U, REG_DN_BILAT_B_BASE, (std::uint8_t) (camera.denoise * 8));
        break;
    case Param::ANTI_BANDING: {
        // A step of half a mains period, and exposure levels at the largest multiple
        // of it that fits the frame, so the frame rate stays fixed.
        std::uint32_t step = TABLE_FLICKER_STEP;
        std::uint32_t levels[4]
            = { TABLE_EXPOSURE_LEVELS[0], TABLE_EXPOSURE_LEVELS[1], TABLE_EXPOSURE_LEVELS[2], TABLE_EXPOSURE_LEVELS[3] };
        if (camera.anti_banding != 0) {
            step = flicker_step_rows(camera.anti_banding, timing);
            if (step > EXPOSURE_ROWS_MAX) step = EXPOSURE_ROWS_MAX;
            std::uint32_t multiple = timing.frame_rows / step == 0U ? 1U : timing.frame_rows / step;
            if (multiple * step > EXPOSURE_ROWS_MAX) multiple = EXPOSURE_ROWS_MAX / step;
            for (std::uint32_t& level : levels) level = multiple * step;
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
    case Param::VBLANK_ROWS:
        out.add(0U, REG_VBLANK, low_byte((std::uint32_t) camera.vblank_rows));
        out.add(0U, REG_VB_HB, (std::uint8_t) (high_nibble((std::uint32_t) camera.vblank_rows) << 4U), 0xF0U);
        break;
    case Param::HBLANK_PIXELS:
        out.add(0U, REG_HBLANK, low_byte((std::uint32_t) camera.hblank_pixels));
        out.add(0U, REG_VB_HB, high_nibble((std::uint32_t) camera.hblank_pixels), 0x0FU);
        break;
    case Param::TEST_PATTERN:
        out.add(0U, REG_DEBUG_MODE2, camera.test_pattern != 0 ? TEST_IMAGE : 0U, TEST_IMAGE);
        break;
    default:
        return 0U;
    }

    return out.result();
}

bool valid_value(Param param, std::int32_t value) {
    // Anti-banding takes only the two mains frequencies or off.
    if (param == Param::ANTI_BANDING) return value == 0 || value == 50 || value == 60;
    return true;
}

bool depends_on_timing(Param param) {
    return param == Param::EXPOSURE_US || param == Param::ANTI_BANDING;
}

bool changes_timing(Param param) {
    return param == Param::XCLK_KHZ || param == Param::VBLANK_ROWS || param == Param::HBLANK_PIXELS;
}

} // namespace ft::camera
