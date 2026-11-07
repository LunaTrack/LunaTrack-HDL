#pragma once

#include <array>
#include <cstdint>

#include "camera/capture_config.hpp"

namespace ft::camera {

// Sensor frame timing of one camera: the readout window, blanking and readout
// mode that give its frame rate (docs/CAMERA_TIMING.md). Pure computation, so the
// host tests cover it; capture_config.cpp turns a plan into register writes.

// How the sensor reads a frame (READOUT_MODE).
enum class ReadoutMode : std::uint8_t {
    FULL = 0U,        // the whole 648 x 488 array; the ISP crop picks the ROI (Standard)
    WINDOW = 1U,      // only the ROI as the CISCTL window
    WINDOW_SKIP = 2U, // the Wide window with even-row skipping
};

// XCLK of turbo mode: 640 MHz / 23, PCLK 13.913 MHz.
constexpr std::uint32_t TURBO_XCLK_KHZ = 27826U;

// Highest FPS_TARGET without FPS_UNLOCK, and the highest with it.
constexpr std::int32_t FPS_TARGET_MIN = 30;
constexpr std::int32_t FPS_TARGET_LOCKED_MAX = 60;
constexpr std::int32_t FPS_TARGET_MAX = 200;

// Analog pulse settings (P0 0x10, 0x11) and the smallest Hb each runs without the
// slow white drift (guide §14): stock widths at Hb 141, the shortened ones at 54.
constexpr std::uint16_t HB_FLOOR_STOCK = 141U;
constexpr std::uint16_t HB_FLOOR_SHORT = 54U;

// Hb-first padding stops here; VB takes the rest of the slack.
constexpr std::uint16_t HB_PAD_MAX = 306U;

// What a plan depends on besides the camera's own settings.
struct TimingInputs {
    bool          turbo = false;         // TURBO_ENABLE
    std::uint32_t pclk_hz = 0U;          // the PCLK in effect (XCLK / 2)
    std::uint32_t pclk_standard_hz = 0U; // the PCLK XCLK_KHZ gives; Standard cameras keep their rate at it
    std::uint16_t hb_margin = 0U;        // Hb added by the drift watchdog, kept until reboot
};

struct TimingPlan {
    ReadoutMode   mode = ReadoutMode::FULL;
    bool          short_pulses = false;
    std::uint16_t row_start = 0U;
    std::uint16_t col_start = 0U;
    std::uint16_t win_height = 0U;
    std::uint16_t win_width = 0U;
    std::uint16_t hb = 0U;
    std::uint16_t vb = 0U;
    std::uint8_t  sh_delay = 0U;
    std::uint8_t  st = 0U;
    std::uint8_t  et = 0U;
    std::uint8_t  output_mode = 0U; // P0 0x15
    std::uint8_t  subsample = 0U;   // P1 0x54
    bool          crop = false;     // ISP crop on, at crop_x, crop_y
    std::uint16_t crop_x = 0U;
    std::uint16_t crop_y = 0U;
    std::uint8_t  cfa = 0U;    // P0 0x14 bits 5:4, in place
    bool          lsc = false; // lens shading on, centre lsc_row, lsc_col (~4 px units)
    std::uint8_t  lsc_row = 0U;
    std::uint8_t  lsc_col = 0U;

    std::uint32_t pclk_hz = 0U;
    std::uint32_t row_pclks_x2 = 0U; // row length in half PCLKs (even-skip has a half PCLK)
    std::uint32_t frame_rows = 0U;   // VB + window height
    std::uint32_t fps_x100 = 0U;

    // Even-skip breaks the Bayer phase at odd exposures (guide §13).
    bool even_exposure() const {
        return this->mode == ReadoutMode::WINDOW_SKIP;
    }
};

bool        operator==(const TimingPlan& left, const TimingPlan& right);
inline bool operator!=(const TimingPlan& left, const TimingPlan& right) {
    return !(left == right);
}

// The plan of a camera. Standard (turbo off, or FPS_TARGET 0) reads the full
// array with HBLANK_PIXELS and VBLANK_ROWS; a turbo camera reads only its ROI with
// blanking chosen for FPS_TARGET, clamped to what it can reach.
TimingPlan plan_timing(const CameraConfig& camera, const TimingInputs& inputs);

// FRAME_RATE_MAX: the highest rate the camera's scale reaches in turbo mode with
// its current unlock, at turbo PCLK pclk_turbo_hz.
std::uint32_t fps_max_x100(const CameraConfig& camera, std::uint32_t pclk_turbo_hz, std::uint16_t hb_margin);

// One watchdog reading of a camera.
struct DriftReading {
    std::array<std::uint8_t, 3> blc {}; // P0 0x33..0x35, which creep up before the drift
    bool                        aec_on = false;
    std::uint32_t               exposure_rows = 0U;       // P0 0x03..0x04
    std::uint32_t               exposure_floor_rows = 0U; // lowest exposure the AEC uses
    std::uint8_t                luma = 0U;                // P0 0xD4, the AEC's measured luma
};

// Watches one camera for the slow white drift of a too-short row (guide §14).
// After a timing change it waits SETTLE_MS, takes the median of BASELINE_READS
// readings as the baseline of 0x33..0x35, and then triggers when any of them is
// RISE above its baseline on two readings in a row. A baseline of all zeros gives
// no signal (shortened pulses read 0), so it then watches for a white image
// instead: AEC on, exposure at its floor and the luma at LUMA_WHITE or above.
class DriftWatchdog {
public:
    static constexpr std::uint32_t READ_INTERVAL_MS = 1000U;
    static constexpr std::uint32_t SETTLE_MS = 10000U;
    static constexpr std::size_t   BASELINE_READS = 5U;
    static constexpr std::uint8_t  RISE = 8U;
    static constexpr std::uint8_t  LUMA_WHITE = 0xF0U;
    static constexpr std::uint32_t TRIGGER_READS = 2U;

    // The camera's timing changed (or it booted) at now_ms: start over.
    void restart(std::uint32_t now_ms);

    // True when a reading is due.
    bool due(std::uint32_t now_ms) const;

    // Takes a reading; returns true when the drift is detected. The caller then
    // raises the margin and calls restart().
    bool feed(std::uint32_t now_ms, const DriftReading& reading);

    // True once the baseline is all zeros, so the white-image check is in use.
    bool no_signal() const {
        return this->phase == Phase::WATCH && this->fallback;
    }

private:
    enum class Phase : std::uint8_t { IDLE, SETTLE, BASELINE, WATCH };

    Phase                                                   phase = Phase::IDLE;
    std::uint32_t                                           next_ms = 0U;
    std::array<std::array<std::uint8_t, 3>, BASELINE_READS> samples {};
    std::size_t                                             sample_count = 0U;
    std::array<std::uint8_t, 3>                             baseline {};
    bool                                                    fallback = false;
    std::uint32_t                                           hits = 0U;
};

// Hb the watchdog adds per detection, and the most detections that add it.
constexpr std::uint16_t HB_MARGIN_STEP = 32U;
constexpr std::uint8_t  HB_MARGIN_BUMPS_MAX = 3U;

} // namespace ft::camera
