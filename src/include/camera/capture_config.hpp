#pragma once

#include <array>
#include <cstddef>
#include <cstdint>

namespace ft::camera {

// Capture parameters of protocol/v2/CONFIG_PARAMS.md and their mapping onto the
// GC0308 registers. Everything here is pure computation so the host tests cover
// it; CameraService performs the register writes.

constexpr std::size_t  CAMERA_COUNT = 3U;
constexpr std::uint8_t TARGET_GLOBAL = 0xFFU;
constexpr std::uint8_t PARAM_ALL = 0xFFU;

// Parameter numbers. Global parameters use target 0xFF, camera parameters 0 to 2.
enum class Param : std::uint8_t {
    XCLK_KHZ = 0x01U,
    LED_PWM_HZ = 0x02U,
    LED_POLICY = 0x03U,
    TURBO_ENABLE = 0x04U,
    LED_DUTY = 0x10U,
    FLIP_X = 0x11U,
    FLIP_Y = 0x12U,
    ROI_SCALE = 0x13U,
    ROI_X = 0x14U,
    ROI_Y = 0x15U,
    AEC_ENABLE = 0x16U,
    AEC_TARGET = 0x17U,
    EXPOSURE_US = 0x18U,
    GAIN = 0x19U,
    BRIGHTNESS = 0x1AU,
    CONTRAST = 0x1BU,
    SHARPNESS = 0x1CU,
    DENOISE = 0x1DU,
    ANTI_BANDING = 0x1EU,
    VBLANK_ROWS = 0x1FU,
    HBLANK_PIXELS = 0x20U,
    TEST_PATTERN = 0x21U,
    FPS_TARGET = 0x22U,
    FPS_UNLOCK = 0x23U,
    RAW_REG = 0x30U,
    ACTUAL_EXPOSURE_US = 0x40U,
    ACTUAL_GAIN = 0x41U,
    CHIP_ID = 0x42U,
    FRAME_RATE = 0x43U,
    FRAME_RATE_MAX = 0x44U,
    READOUT_MODE = 0x45U
};

// How a parameter may be used.
struct ParamInfo {
    Param        param;
    bool         global;    // target 0xFF instead of a camera index
    bool         stopped;   // a change needs capture STOPPED
    bool         read_only; // GET only
    std::int32_t minimum;
    std::int32_t maximum;
};

// The settable and readable parameters with their ranges, in wildcard GET order.
// RAW_REG is listed last and skipped by wildcards. The crop origin ranges are those
// of the full-resolution scale; the request is checked against its scale later.
// clang-format off
inline constexpr std::array<ParamInfo, 31U> PARAMS = { {
    { Param::XCLK_KHZ,           true,  true,  false, 10000, 28000 },
    { Param::LED_PWM_HZ,         true,  false, false, 20000, 100000 },
    { Param::LED_POLICY,         true,  false, false, 0,     2 },
    { Param::TURBO_ENABLE,       true,  true,  false, 0,     1 },
    { Param::LED_DUTY,           false, false, false, 0,     1000 },
    { Param::FLIP_X,             false, false, false, 0,     1 },
    { Param::FLIP_Y,             false, false, false, 0,     1 },
    { Param::ROI_SCALE,          false, true,  false, 0,     1 },
    { Param::ROI_X,              false, false, false, 0,     640 - 224 },
    { Param::ROI_Y,              false, false, false, 0,     480 - 224 },
    { Param::AEC_ENABLE,         false, false, false, 0,     1 },
    { Param::AEC_TARGET,         false, false, false, 0,     255 },
    { Param::EXPOSURE_US,        false, false, false, 1,     1000000 },
    { Param::GAIN,               false, false, false, 16,    63 },
    { Param::BRIGHTNESS,         false, false, false, -64,   64 },
    { Param::CONTRAST,           false, false, false, 0,     200 },
    { Param::SHARPNESS,          false, false, false, 0,     15 },
    { Param::DENOISE,            false, false, false, 0,     7 },
    { Param::ANTI_BANDING,       false, false, false, 0,     60 },
    { Param::VBLANK_ROWS,        false, true,  false, 5,     4095 },
    { Param::HBLANK_PIXELS,      false, true,  false, 84,    4095 },
    { Param::TEST_PATTERN,       false, false, false, 0,     1 },
    { Param::FPS_TARGET,         false, true,  false, 0,     200 },
    { Param::FPS_UNLOCK,         false, true,  false, 0,     1 },
    { Param::ACTUAL_EXPOSURE_US, false, false, true,  0,     0 },
    { Param::ACTUAL_GAIN,        false, false, true,  0,     0 },
    { Param::CHIP_ID,            false, false, true,  0,     0 },
    { Param::FRAME_RATE,         false, false, true,  0,     0 },
    { Param::FRAME_RATE_MAX,     false, false, true,  0,     0 },
    { Param::READOUT_MODE,       false, false, true,  0,     0 },
    { Param::RAW_REG,            false, false, false, 0,     0x1FFFF },
} };
// clang-format on

// Looks up a parameter; returns nullptr for an unknown number.
const ParamInfo* find_param(std::uint8_t param);

// Values in effect for the global parameters.
struct GlobalConfig {
    std::int32_t xclk_khz = 24615;   // 640 MHz / 26, the 24.6 fps of the 320 MHz PLL era
    std::int32_t led_pwm_hz = 20000; // the MT9284 takes 20 kHz to 1 MHz on EN
    std::int32_t led_policy = 1;
    std::int32_t turbo_enable = 0; // XCLK 27.826 MHz; cameras with an FPS_TARGET read only their ROI
};

// Values in effect for one camera. Defaults reproduce the bring-up configuration:
// the esp32-camera table, a centred 224 x 224 crop of the subsampled image.
struct CameraConfig {
    std::int32_t led_duty = 0;
    std::int32_t flip_x = 0;
    std::int32_t flip_y = 0;
    std::int32_t roi_scale = 0;
    std::int32_t roi_x = 48;
    std::int32_t roi_y = 8;
    std::int32_t aec_enable = 1;
    std::int32_t aec_target = 0x48;
    std::int32_t exposure_us = 10000;
    std::int32_t gain = 0x14;
    std::int32_t brightness = 0;
    std::int32_t contrast = 100;
    std::int32_t sharpness = 3;
    std::int32_t denoise = 1;
    std::int32_t anti_banding = 0;
    std::int32_t vblank_rows = 12;
    std::int32_t hblank_pixels = 306;
    std::int32_t test_pattern = 0;
    std::int32_t fps_target = 0; // 0 Standard, else the turbo frame rate (> 60 needs fps_unlock)
    std::int32_t fps_unlock = 0;
};

struct CaptureConfig {
    GlobalConfig                           global {};
    std::array<CameraConfig, CAMERA_COUNT> cameras {};
};

// Highest IR LED duty the firmware applies, in per mille. Eye safety is not yet
// qualified (hardware/MAIN_PCB_DESIGN_BRIEF.md), so requests are clamped to it.
constexpr std::int32_t LED_DUTY_LIMIT_PERMILLE = 500;

// Crop window range of a scale: the subsampled 320 x 240 or the full 640 x 480
// image, minus the 224 x 224 output.
std::int32_t roi_x_max(std::int32_t roi_scale);
std::int32_t roi_y_max(std::int32_t roi_scale);

// Reads or writes the value of a settable parameter in a config. Returns false for
// a read-only or unknown parameter.
bool get_value(const CaptureConfig& config, Param param, std::uint8_t target, std::int32_t& value);
bool set_value(CaptureConfig& config, Param param, std::uint8_t target, std::int32_t value);

// Sensor frame timing of a camera (camera/camera_timing.hpp).
struct TimingPlan;

// Manual exposure in rows for a time, clamped to the 12-bit register and the frame
// and even in even-skip; and the time a row count gives.
std::uint32_t exposure_rows(std::int32_t exposure_us, const TimingPlan& plan);
std::int32_t  exposure_time_us(std::uint32_t rows, const TimingPlan& plan);

// Anti-flicker step the AEC uses with a plan: half a mains period in rows, or the
// table's step with anti-banding off.
std::uint32_t flicker_step_rows(std::int32_t anti_banding, const TimingPlan& plan);

// One register operation on one camera: write value under mask (0xFF writes the
// whole register; anything else reads, merges and writes).
struct RegOp {
    std::uint8_t camera = 0U;
    std::uint8_t page = 0U;
    std::uint8_t reg = 0U;
    std::uint8_t value = 0U;
    std::uint8_t mask = 0xFFU;
    std::uint8_t entry = 0xFFU; // configure entry that caused it, for FAILED reports
};

// Appends the register operations that put a camera parameter into effect. Returns
// how many were appended, or 0 when they do not fit or the parameter has no
// register of its own (the timing parameters, see plan_timing_block). plan is the
// camera's timing with the new settings.
std::size_t plan_camera_param(const CameraConfig& camera,
                              std::uint8_t        camera_index,
                              Param               param,
                              const TimingPlan&   plan,
                              std::uint8_t        entry,
                              RegOp*              ops,
                              std::size_t         capacity);

// Register operations of a timing plan: window, blanking, readout mode, pulses,
// crop, CFA phase, lens shading and subsampling. With previous, only registers
// whose value differs are written (a live ROI pan writes the window start, CFA and
// LSC); without it, all TIMING_BLOCK_OPS. Returns how many were appended, or 0
// when they do not fit.
constexpr std::size_t TIMING_BLOCK_OPS = 25U;
std::size_t           plan_timing_block(const TimingPlan& plan,
                                        const TimingPlan* previous,
                                        std::uint8_t      camera_index,
                                        std::uint8_t      entry,
                                        RegOp*            ops,
                                        std::size_t       capacity);

// Register operations that put a whole camera configuration into effect after the
// sensor's own setup: the full timing block, then every other parameter. Returns how
// many were planned, at most CAMERA_SETUP_OPS, or 0 when they do not fit.
constexpr std::size_t CAMERA_SETUP_OPS = 48U;
std::size_t           plan_camera_setup(const CameraConfig& camera,
                                        std::uint8_t        camera_index,
                                        const TimingPlan&   plan,
                                        RegOp*              ops,
                                        std::size_t         capacity);

// Parameters that only the timing block puts into effect.
bool is_timing_param(Param param);

// Value checks beyond the parameter's range, such as anti-banding's 0, 50 or 60
// and FPS_TARGET's 0 or 30 to 200.
bool valid_value(Param param, std::int32_t value);

// Parameters that must be written again when a timing parameter changes: manual
// exposure and the anti-flicker step depend on the row time and frame length.
bool depends_on_timing(Param param);
bool changes_timing(Param param);

} // namespace ft::camera
