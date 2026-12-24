#include "app/capture_control.hpp"

#include "app/build_identity.hpp"
#include "app/version.hpp"
#include "log/log_ring.hpp"
#include "transport/protocol/protocol_codec.hpp"

namespace ft::app {

namespace {

using camera::Param;
using camera::ParamInfo;
using transport::ConfigureProgress;
using transport::ControlReason;
using transport::ControlReply;

constexpr std::uint8_t CONFIGURE = (std::uint8_t) transport::ControlType::CONFIGURE_CAPTURE;
constexpr std::uint8_t OP_GET = 0U;
constexpr std::uint8_t OP_SET = 1U;
constexpr std::uint8_t OP_SAVE = 2U;
constexpr std::uint8_t OP_RESET = 3U;
constexpr std::uint8_t STRING_TARGET = 0xFEU;
constexpr std::size_t  ENTRY_BYTES = 6U;
constexpr std::size_t  RESULT_HEADER_BYTES = 3U; // request type, op, count

// GC0308 page 0 registers the read-only parameters read.
constexpr std::uint8_t REG_EXPOSURE_HIGH = 0x03U;
constexpr std::uint8_t REG_EXPOSURE_LOW = 0x04U;
constexpr std::uint8_t REG_GLOBAL_GAIN = 0x50U;
constexpr std::uint8_t REG_AUTO_PREGAIN = 0x51U;
constexpr std::uint8_t REG_AUTO_POSTGAIN = 0x52U;

// Margin on the two frame times of silence_limit_us().
constexpr std::uint32_t SILENCE_MARGIN_US = 200000U;

// The drift watchdog's reading: BLC 0x33..0x35, exposure 0x03..0x04, AEC luma 0xD4.
constexpr std::array<std::uint8_t, 6U> WATCH_REG_LIST = { 0x33U, 0x34U, 0x35U, 0x03U, 0x04U, 0xD4U };

// The XCLK in effect: turbo's, or the requested one.
std::uint32_t effective_xclk_khz(const camera::CaptureConfig& config) {
    return config.global.turbo_enable != 0 ? camera::TURBO_XCLK_KHZ : (std::uint32_t) config.global.xclk_khz;
}

const char* mode_name(camera::ReadoutMode mode) {
    switch (mode) {
    case camera::ReadoutMode::FULL:
        return "full";
    case camera::ReadoutMode::WINDOW:
        return "window";
    case camera::ReadoutMode::WINDOW_SKIP:
        return "window even-skip";
    }
    return "?";
}

// The parameters whose entry a timing block names, in the order searched.
constexpr std::array<Param, 7U> TIMING_PARAMS = { Param::FPS_TARGET, Param::FPS_UNLOCK,    Param::ROI_SCALE,  Param::ROI_X,
                                                  Param::ROI_Y,      Param::HBLANK_PIXELS, Param::VBLANK_ROWS };

std::int32_t read_le32_signed(const std::uint8_t* bytes) {
    return (std::int32_t) transport::protocol::ProtocolCodec::read_le32(bytes);
}

bool target_matches(const ParamInfo& info, std::uint8_t target) {
    return info.global ? target == camera::TARGET_GLOBAL : target < camera::CAMERA_COUNT;
}

std::uint8_t hex_digit(char digit) {
    if (digit >= '0' && digit <= '9') return (std::uint8_t) (digit - '0');
    if (digit >= 'a' && digit <= 'f') return (std::uint8_t) (digit - 'a' + 10);
    if (digit >= 'A' && digit <= 'F') return (std::uint8_t) (digit - 'A' + 10);
    return 0U;
}

} // namespace

// The boot identifier and the reset cause are distinct HELLO fields from the caller.
// NOLINTNEXTLINE(bugprone-easily-swappable-parameters)
void CaptureControl::initialize(std::uint32_t boot_id, std::uint8_t reset_cause, const camera::CaptureConfig& config) {
    this->boot_id = boot_id;
    this->reset_cause = reset_cause;
    this->config = config;
    this->config.global.xclk_khz = (std::int32_t) ((this->xclk.xclk_hz() + 500U) / 1000U);
    this->booted_reported = false;
    this->leds_on = false;
    this->apply_leds();
    this->watchdog_restart.fill(true);
    this->timing_changed = true;
}

camera::TimingInputs CaptureControl::timing_inputs(const camera::CaptureConfig& config, std::size_t camera_index) const {
    camera::TimingInputs inputs;
    inputs.turbo = config.global.turbo_enable != 0;
    inputs.pclk_hz = this->xclk.predict_hz(effective_xclk_khz(config)) / 2U;
    inputs.pclk_standard_hz = this->xclk.predict_hz((std::uint32_t) config.global.xclk_khz) / 2U;
    inputs.hb_margin = this->hb_margin[camera_index];
    return inputs;
}

camera::TimingPlan CaptureControl::plan_of(const camera::CaptureConfig& config, std::size_t camera_index) const {
    return camera::plan_timing(config.cameras[camera_index], this->timing_inputs(config, camera_index));
}

std::uint32_t CaptureControl::silence_limit_us(std::size_t camera_index) const {
    const std::uint32_t fps_x100 = this->plan_of(this->config, camera_index).fps_x100;
    return fps_x100 == 0U ? 0U : 2U * (100000000U / fps_x100) + SILENCE_MARGIN_US;
}

void CaptureControl::supply_camera_parameters() {
    std::size_t camera_index = 0U;
    if (!this->cameras.needs_parameters(camera_index)) return;

    const std::size_t count = camera::plan_camera_setup(this->config.cameras[camera_index],
                                                        (std::uint8_t) camera_index,
                                                        this->plan_of(this->config, camera_index),
                                                        this->ops.data(),
                                                        this->ops.size());
    this->cameras.supply_parameters(camera_index, this->ops.data(), count);
    this->watchdog_restart[camera_index] = true;
}

void CaptureControl::poll_watchdog(std::uint32_t now_ms) {
    // SCCB belongs to the register batch while one runs.
    if (!this->cameras.idle()) return;

    for (std::size_t camera_index = 0U; camera_index < camera::CAMERA_COUNT; ++camera_index) {
        if (!this->watchdog_restart[camera_index]) continue;
        this->watchdog_restart[camera_index] = false;
        this->watchdogs[camera_index].restart(now_ms);
    }

    // Start the reading of the next camera that is due.
    if (this->watch_camera == NO_CAMERA) {
        for (std::size_t camera_index = 0U; camera_index < camera::CAMERA_COUNT; ++camera_index) {
            if (!this->cameras.usable(camera_index) || !this->watchdogs[camera_index].due(now_ms)) continue;
            this->watch_camera = camera_index;
            this->watch_step = 0U;
            break;
        }
        if (this->watch_camera == NO_CAMERA) return;
    }

    // One register per call. A failed read gives up this reading and waits for the
    // settle time again; a camera that keeps failing is caught by its silence or by
    // the next write.
    const std::size_t camera_index = this->watch_camera;
    if (this->cameras.read_register(camera_index, 0U, WATCH_REG_LIST[this->watch_step], this->watch_bytes[this->watch_step])
        != camera::SccbStatus::OK) {
        this->watch_camera = NO_CAMERA;
        this->watchdogs[camera_index].restart(now_ms);
        return;
    }
    if (++this->watch_step < WATCH_REGS) return;
    this->watch_camera = NO_CAMERA;

    const camera::CameraConfig& camera = this->config.cameras[camera_index];
    camera::DriftReading        reading;
    reading.blc = { this->watch_bytes[0], this->watch_bytes[1], this->watch_bytes[2] };
    reading.aec_on = camera.aec_enable != 0;
    reading.exposure_rows = ((std::uint32_t) (this->watch_bytes[3] & 0x0FU) << 8U) | this->watch_bytes[4];
    reading.exposure_floor_rows = camera::flicker_step_rows(camera.anti_banding, this->plan_of(this->config, camera_index));
    reading.luma = this->watch_bytes[5];
    if (!this->watchdogs[camera_index].feed(now_ms, reading)) return;

    this->on_drift(camera_index);
    this->watchdogs[camera_index].restart(now_ms);
}

void CaptureControl::on_drift(std::size_t camera_index) {
    // A longer row ends the drift; the plan takes the margin and shortens VB to
    // keep the frame rate where it can. After the last bump only the event remains.
    const camera::TimingPlan before = this->plan_of(this->config, camera_index);
    if (this->margin_bumps[camera_index] < camera::HB_MARGIN_BUMPS_MAX) {
        this->hb_margin[camera_index] = (std::uint16_t) (this->hb_margin[camera_index] + camera::HB_MARGIN_STEP);
        ++this->margin_bumps[camera_index];
    }
    const camera::TimingPlan after = this->plan_of(this->config, camera_index);
    this->margin_event[camera_index] = true;
    this->timing_changed = true;

    LOG_WARNING("camera %u: sensor drift, Hb %u -> %u (margin %u), %u.%02u fps",
                (unsigned) camera_index,
                (unsigned) before.hb,
                (unsigned) after.hb,
                (unsigned) this->hb_margin[camera_index],
                (unsigned) (after.fps_x100 / 100U),
                (unsigned) (after.fps_x100 % 100U));
    if (after == before) return;

    const camera::CameraConfig& camera = this->config.cameras[camera_index];
    const std::uint8_t          index = (std::uint8_t) camera_index;
    std::size_t count = camera::plan_timing_block(after, &before, index, 0xFFU, this->ops.data(), this->ops.size());
    for (const Param param : { Param::EXPOSURE_US, Param::ANTI_BANDING }) {
        count
            += camera::plan_camera_param(camera, index, param, after, 0xFFU, this->ops.data() + count, this->ops.size() - count);
    }
    this->cameras.clear_result();
    if (!this->cameras.enqueue(this->ops.data(), count))
        LOG_ERROR("camera %u: margin writes did not fit", (unsigned) camera_index);
}

void CaptureControl::update_leds(transport::CaptureState state) {
    const bool capturing = state == transport::CaptureState::STARTING || state == transport::CaptureState::RUNNING;
    const bool on = this->config.global.led_policy == 2 || (this->config.global.led_policy == 1 && capturing);
    if (on == this->leds_on) return;
    this->leds_on = on;
    this->apply_leds();
}

void CaptureControl::apply_leds() {
    for (std::size_t camera = 0U; camera < camera::CAMERA_COUNT; ++camera) {
        const std::int32_t duty = this->leds_on ? this->config.cameras[camera].led_duty : 0;
        this->leds.set_duty(camera, (std::uint32_t) duty);
    }
}

void CaptureControl::identity(transport::ControlIdentity& identity) {
    identity.boot_id = this->boot_id;
    identity.reset_cause = this->reset_cause;
    identity.xclk_hz = this->xclk.xclk_hz();
    for (std::size_t camera = 0U; camera < camera::CAMERA_COUNT; ++camera) {
        identity.camera_status[camera] = this->cameras.status(camera);
        identity.chip_id[camera] = this->cameras.chip_id(camera);
    }

    // The bitstream hash is a hexadecimal string fixed at build time.
    const char* hash = FT_BITSTREAM_SHA256;
    for (std::size_t index = 0U; index < identity.bitstream_sha256_prefix.size(); ++index) {
        if (hash[2U * index] == '\0' || hash[2U * index + 1U] == '\0') break;
        identity.bitstream_sha256_prefix[index]
            = (std::uint8_t) (((unsigned) hex_digit(hash[2U * index]) << 4U) | hex_digit(hash[2U * index + 1U]));
    }
    identity.firmware_version = firmware_identity();
}

std::array<std::uint8_t, transport::TRANSPORT_STREAM_COUNT> CaptureControl::camera_status() {
    std::array<std::uint8_t, transport::TRANSPORT_STREAM_COUNT> status {};
    for (std::size_t camera = 0U; camera < camera::CAMERA_COUNT; ++camera) status[camera] = this->cameras.status(camera);
    return status;
}

std::uint32_t CaptureControl::log_lines_dropped() {
    return log::ring().dropped_total();
}

bool CaptureControl::parse(const std::uint8_t* payload, std::size_t payload_bytes, ControlReply& reply) {
    // op, count, then exactly count numeric entries.
    if (payload_bytes < 2U || payload[0] > OP_RESET) {
        reply.nack(CONFIGURE, ControlReason::INVALID_PARAM);
        return false;
    }
    const std::size_t count = payload[1];
    if (count > ENTRY_MAX || payload_bytes != 2U + count * ENTRY_BYTES) {
        reply.nack(CONFIGURE, ControlReason::INVALID_PARAM);
        return false;
    }

    this->request_op = payload[0];
    this->entry_count = count;
    for (std::size_t index = 0U; index < count; ++index) {
        const std::uint8_t* bytes = payload + 2U + index * ENTRY_BYTES;
        if (bytes[1] == STRING_TARGET) {
            reply.nack(CONFIGURE, ControlReason::INVALID_PARAM, (std::uint8_t) index);
            return false;
        }
        this->entries[index] = Entry { bytes[0], bytes[1], read_le32_signed(bytes + 2U) };
    }
    return true;
}

ConfigureProgress CaptureControl::configure(const std::uint8_t*     payload,
                                            std::size_t             payload_bytes,
                                            transport::CaptureState state,
                                            ControlReply&           reply) {
    if (!this->parse(payload, payload_bytes, reply)) return ConfigureProgress::DONE;

    switch (this->request_op) {
    case OP_GET:
        this->answer_get(reply);
        return ConfigureProgress::DONE;
    case OP_SET:
        return this->apply_set(state, false, reply);
    case OP_RESET:
        return this->apply_set(state, true, reply);
    case OP_SAVE:
    default:
        // The AG32 keeps no settings; the C5 saves them.
        reply.nack(CONFIGURE, ControlReason::UNSUPPORTED);
        return ConfigureProgress::DONE;
    }
}

ConfigureProgress CaptureControl::poll_configure(ControlReply& reply) {
    if (!this->cameras.idle()) return ConfigureProgress::PENDING;
    this->finish_reply(reply);
    return ConfigureProgress::DONE;
}

bool CaptureControl::read_value(const Entry& entry, std::int32_t& value) {
    const std::size_t camera_index = entry.target;

    // Sensor readings of a missing or faulted camera are -1 rather than a failure,
    // so a wildcard GET still reports the rest.
    const bool sensor_reading
        = entry.param == (std::uint8_t) Param::ACTUAL_EXPOSURE_US || entry.param == (std::uint8_t) Param::ACTUAL_GAIN;
    if (sensor_reading && !this->cameras.usable(camera_index)) {
        value = -1;
        return true;
    }

    switch ((Param) entry.param) {
    case Param::RAW_REG: {
        const std::uint8_t page = (std::uint8_t) (((std::uint32_t) entry.value >> 16U) & 0x01U);
        const std::uint8_t reg = (std::uint8_t) (((std::uint32_t) entry.value >> 8U) & 0xFFU);
        std::uint8_t       byte = 0U;
        if (this->cameras.read_register(camera_index, page, reg, byte) != camera::SccbStatus::OK) return false;
        value = (std::int32_t) (((std::uint32_t) entry.value & 0x1FF00U) | byte);
        return true;
    }
    case Param::ACTUAL_EXPOSURE_US: {
        std::uint8_t high = 0U;
        std::uint8_t low = 0U;
        if (this->cameras.read_register(camera_index, 0U, REG_EXPOSURE_HIGH, high) != camera::SccbStatus::OK
            || this->cameras.read_register(camera_index, 0U, REG_EXPOSURE_LOW, low) != camera::SccbStatus::OK)
            return false;
        const std::uint32_t rows = ((std::uint32_t) (high & 0x0FU) << 8U) | low;
        value = camera::exposure_time_us(rows, this->plan_of(this->config, camera_index));
        return true;
    }
    case Param::ACTUAL_GAIN: {
        // Global gain (2.4, 0x10 = 1.0) times the AEC pre and post gains (2.6, 0x40 = 1.0),
        // in 1/16 steps.
        std::uint8_t global = 0U;
        std::uint8_t pre = 0U;
        std::uint8_t post = 0U;
        if (this->cameras.read_register(camera_index, 0U, REG_GLOBAL_GAIN, global) != camera::SccbStatus::OK
            || this->cameras.read_register(camera_index, 0U, REG_AUTO_PREGAIN, pre) != camera::SccbStatus::OK
            || this->cameras.read_register(camera_index, 0U, REG_AUTO_POSTGAIN, post) != camera::SccbStatus::OK)
            return false;
        value = (std::int32_t) (((std::uint32_t) (global & 0x3FU) * pre * post) / (64U * 64U));
        return true;
    }
    case Param::CHIP_ID:
        value = (this->cameras.status(camera_index) & transport::CAMERA_PRESENT) != 0U ? this->cameras.chip_id(camera_index) : -1;
        return true;
    case Param::FRAME_RATE:
        value = (std::int32_t) this->plan_of(this->config, camera_index).fps_x100;
        return true;
    case Param::FRAME_RATE_MAX:
        value = (std::int32_t) camera::fps_max_x100(this->config.cameras[camera_index],
                                                    this->xclk.predict_hz(camera::TURBO_XCLK_KHZ) / 2U,
                                                    this->hb_margin[camera_index]);
        return true;
    case Param::READOUT_MODE:
        value = (std::int32_t) this->plan_of(this->config, camera_index).mode;
        return true;
    default:
        return camera::get_value(this->config, (Param) entry.param, entry.target, value);
    }
}

void CaptureControl::answer_get(ControlReply& reply) {
    reply.ack(CONFIGURE);
    reply.append_u8(OP_GET);
    reply.append_u8(0U); // count, filled in below

    std::uint8_t count = 0U;
    for (std::size_t index = 0U; index < this->entry_count; ++index) {
        const Entry& request = this->entries[index];

        // Collect the entries this request entry names: one, or every parameter of
        // the target for the wildcard.
        std::array<Entry, camera::PARAMS.size()> named {};
        std::size_t                              named_count = 0U;
        if (request.param == camera::PARAM_ALL) {
            const bool global = request.target == camera::TARGET_GLOBAL;
            if (!global && request.target >= camera::CAMERA_COUNT) {
                reply.nack(CONFIGURE, ControlReason::INVALID_PARAM, (std::uint8_t) index);
                return;
            }
            for (const ParamInfo& info : camera::PARAMS) {
                if (info.global != global || info.param == Param::RAW_REG) continue;
                named[named_count++] = Entry { (std::uint8_t) info.param, request.target, 0 };
            }
        } else {
            const ParamInfo* info = camera::find_param(request.param);
            if (info == nullptr || !target_matches(*info, request.target)) {
                reply.nack(CONFIGURE, ControlReason::INVALID_PARAM, (std::uint8_t) index);
                return;
            }
            named[named_count++] = request;
        }

        for (std::size_t item = 0U; item < named_count; ++item) {
            std::int32_t value = 0;
            if (!this->read_value(named[item], value)) {
                reply.nack(CONFIGURE, ControlReason::FAILED, (std::uint8_t) index);
                return;
            }
            if (reply.payload_bytes + ENTRY_BYTES > reply.payload.size()) {
                reply.nack(CONFIGURE, ControlReason::INVALID_PARAM, (std::uint8_t) index);
                return;
            }
            reply.append_u8(named[item].param);
            reply.append_u8(named[item].target);
            reply.append_le32((std::uint32_t) value);
            ++count;
        }
    }
    reply.payload[2] = count;
}

ConfigureProgress CaptureControl::apply_set(transport::CaptureState state, bool reset, ControlReply& reply) {
    camera::CaptureConfig next = this->config;

    // Which entry touched each parameter, so derived writes and failures can name it.
    // 0xFF: not named by the request.
    std::array<std::array<std::uint8_t, 0x40U>, camera::CAMERA_COUNT + 1U> source {};
    for (auto& row : source) row.fill(0xFFU);
    const auto source_of = [&source](Param param, std::uint8_t target) -> std::uint8_t& {
        const std::size_t row = target == camera::TARGET_GLOBAL ? camera::CAMERA_COUNT : target;
        return source[row][(std::uint8_t) param & 0x3FU];
    };

    if (reset) {
        // RESET without entries restores everything; 0xFF entries name targets.
        const camera::CaptureConfig defaults {};
        if (this->entry_count == 0U) next = defaults;
        for (std::size_t index = 0U; index < this->entry_count; ++index) {
            const Entry& entry = this->entries[index];
            if (entry.param != camera::PARAM_ALL) {
                reply.nack(CONFIGURE, ControlReason::INVALID_PARAM, (std::uint8_t) index);
                return ConfigureProgress::DONE;
            }
            if (entry.target == camera::TARGET_GLOBAL) next.global = defaults.global;
            else if (entry.target < camera::CAMERA_COUNT) next.cameras[entry.target] = defaults.cameras[entry.target];
            else {
                reply.nack(CONFIGURE, ControlReason::INVALID_PARAM, (std::uint8_t) index);
                return ConfigureProgress::DONE;
            }
        }
    } else {
        for (std::size_t index = 0U; index < this->entry_count; ++index) {
            const Entry&     entry = this->entries[index];
            const ParamInfo* info = camera::find_param(entry.param);
            if (info == nullptr || info->read_only || !target_matches(*info, entry.target) || entry.value < info->minimum
                || entry.value > info->maximum || !camera::valid_value(info->param, entry.value)) {
                reply.nack(CONFIGURE, ControlReason::INVALID_PARAM, (std::uint8_t) index);
                return ConfigureProgress::DONE;
            }
            if (info->param == Param::RAW_REG) {
                // A raw access needs a working camera.
                if (!this->cameras.usable(entry.target)) {
                    reply.nack(CONFIGURE, ControlReason::FAILED, (std::uint8_t) index);
                    return ConfigureProgress::DONE;
                }
                continue;
            }

            std::int32_t value = entry.value;
            if (info->param == Param::LED_DUTY && value > camera::LED_DUTY_LIMIT_PERMILLE)
                value = camera::LED_DUTY_LIMIT_PERMILLE;
            camera::set_value(next, info->param, entry.target, value);
            source_of(info->param, entry.target) = (std::uint8_t) index;
        }

        // A new scale re-centres the crop window unless the request also places it.
        for (std::uint8_t camera_index = 0U; camera_index < camera::CAMERA_COUNT; ++camera_index) {
            camera::CameraConfig& camera = next.cameras[camera_index];
            if (camera.roi_scale == this->config.cameras[camera_index].roi_scale) continue;
            if (source_of(Param::ROI_X, camera_index) == 0xFFU) camera.roi_x = camera::roi_x_max(camera.roi_scale) / 2;
            if (source_of(Param::ROI_Y, camera_index) == 0xFFU) camera.roi_y = camera::roi_y_max(camera.roi_scale) / 2;
        }
        for (std::uint8_t camera_index = 0U; camera_index < camera::CAMERA_COUNT; ++camera_index) {
            const camera::CameraConfig& camera = next.cameras[camera_index];
            // Above 60 fps needs the camera's unlock, set before or in this request.
            if (camera.fps_target > camera::FPS_TARGET_LOCKED_MAX && camera.fps_unlock == 0) {
                const std::uint8_t target_entry = source_of(Param::FPS_TARGET, camera_index);
                reply.nack(CONFIGURE,
                           ControlReason::INVALID_PARAM,
                           target_entry != 0xFFU ? target_entry : source_of(Param::FPS_UNLOCK, camera_index));
                return ConfigureProgress::DONE;
            }
            if (camera.roi_x > camera::roi_x_max(camera.roi_scale)) {
                reply.nack(CONFIGURE, ControlReason::INVALID_PARAM, source_of(Param::ROI_X, camera_index));
                return ConfigureProgress::DONE;
            }
            if (camera.roi_y > camera::roi_y_max(camera.roi_scale)) {
                reply.nack(CONFIGURE, ControlReason::INVALID_PARAM, source_of(Param::ROI_Y, camera_index));
                return ConfigureProgress::DONE;
            }
        }
    }

    // The clock is kept as the one the PLL divider gives, so re-sending a request
    // (the saved profile, for example) is a no-op.
    const std::uint32_t predicted_khz = this->xclk.predict_khz((std::uint32_t) next.global.xclk_khz);
    if (predicted_khz != 0U) next.global.xclk_khz = (std::int32_t) predicted_khz;

    // A requested exposure is kept as the time the sensor can actually give: whole
    // rows of the new timing.
    if (!reset) {
        for (std::uint8_t camera_index = 0U; camera_index < camera::CAMERA_COUNT; ++camera_index) {
            if (source_of(Param::EXPOSURE_US, camera_index) == 0xFFU) continue;
            camera::CameraConfig&    camera = next.cameras[camera_index];
            const camera::TimingPlan plan = this->plan_of(next, camera_index);
            camera.exposure_us = camera::exposure_time_us(camera::exposure_rows(camera.exposure_us, plan), plan);
        }
    }

    // Parameters marked stopped may change only while capture is stopped.
    if (state != transport::CaptureState::STOPPED) {
        for (const ParamInfo& info : camera::PARAMS) {
            if (!info.stopped) continue;
            for (std::uint8_t target = 0U; target <= camera::CAMERA_COUNT; ++target) {
                const std::uint8_t wire_target = target == camera::CAMERA_COUNT ? camera::TARGET_GLOBAL : target;
                std::int32_t       before = 0;
                std::int32_t       after = 0;
                if (!camera::get_value(this->config, info.param, wire_target, before)) continue;
                camera::get_value(next, info.param, wire_target, after);
                if (before != after) {
                    reply.nack(CONFIGURE, ControlReason::INVALID_STATE, source_of(info.param, wire_target));
                    return ConfigureProgress::DONE;
                }
            }
        }
    }

    // The camera clock first: the register plans below depend on it. Turbo mode
    // runs its own clock; XCLK_KHZ stays stored for when it is off.
    const std::uint32_t xclk_khz = effective_xclk_khz(next);
    const bool          clock_changed = this->xclk.predict_hz(xclk_khz) != this->xclk.xclk_hz();
    if (clock_changed) {
        const std::uint8_t clock_entry = next.global.turbo_enable != this->config.global.turbo_enable
                                             ? source_of(Param::TURBO_ENABLE, camera::TARGET_GLOBAL)
                                             : source_of(Param::XCLK_KHZ, camera::TARGET_GLOBAL);
        if (this->xclk.configure_khz(xclk_khz) != clock::XclkStatus::OK) {
            reply.nack(CONFIGURE, ControlReason::FAILED, clock_entry);
            return ConfigureProgress::DONE;
        }
        if (next.global.turbo_enable == 0) next.global.xclk_khz = (std::int32_t) ((this->xclk.xclk_hz() + 500U) / 1000U);
        LOG_INFO("XCLK set to %u Hz%s", (unsigned) this->xclk.xclk_hz(), next.global.turbo_enable != 0 ? " (turbo)" : "");
    }
    if (next.global.led_pwm_hz != this->config.global.led_pwm_hz)
        this->leds.set_frequency((std::uint32_t) next.global.led_pwm_hz);

    // Plan the sensor writes: the registers of the timing block that change, the
    // changed parameters, and those that depend on a changed timing or AEC mode.
    std::array<camera::RegOp, OPS_MAX>& ops = this->ops;
    std::size_t                         op_count = 0U;
    for (std::uint8_t camera_index = 0U; camera_index < camera::CAMERA_COUNT; ++camera_index) {
        // A camera out of capture gets the whole configuration when it is set up again.
        if (!this->cameras.takes_writes(camera_index)) continue;

        const camera::CameraConfig& before = this->config.cameras[camera_index];
        const camera::CameraConfig& after = next.cameras[camera_index];
        const camera::TimingPlan    plan_before = this->plan_of(this->config, camera_index);
        const camera::TimingPlan    plan_after = this->plan_of(next, camera_index);
        const bool                  timing_changed
            = plan_before.pclk_hz != plan_after.pclk_hz || plan_before.row_pclks_x2 != plan_after.row_pclks_x2
              || plan_before.frame_rows != plan_after.frame_rows || plan_before.even_exposure() != plan_after.even_exposure();
        const bool aec_now_off = before.aec_enable != after.aec_enable && after.aec_enable == 0;

        if (plan_after != plan_before) {
            // The entry that caused it: a camera timing parameter, else the clock.
            std::uint8_t block_entry = 0xFFU;
            for (const Param param : TIMING_PARAMS) {
                if (block_entry == 0xFFU) block_entry = source_of(param, camera_index);
            }
            if (block_entry == 0xFFU) block_entry = source_of(Param::TURBO_ENABLE, camera::TARGET_GLOBAL);
            if (block_entry == 0xFFU) block_entry = source_of(Param::XCLK_KHZ, camera::TARGET_GLOBAL);

            op_count += camera::plan_timing_block(plan_after,
                                                  &plan_before,
                                                  camera_index,
                                                  block_entry,
                                                  ops.data() + op_count,
                                                  ops.size() - op_count);
            this->watchdog_restart[camera_index] = true;
            LOG_INFO("camera %u: %s readout, Hb %u, VB %u, %u.%02u fps",
                     (unsigned) camera_index,
                     mode_name(plan_after.mode),
                     (unsigned) plan_after.hb,
                     (unsigned) plan_after.vb,
                     (unsigned) (plan_after.fps_x100 / 100U),
                     (unsigned) (plan_after.fps_x100 % 100U));
        }

        for (const ParamInfo& info : camera::PARAMS) {
            if (info.global || info.read_only || info.param == Param::RAW_REG || camera::is_timing_param(info.param)) continue;

            std::int32_t old_value = 0;
            std::int32_t new_value = 0;
            camera::get_value(this->config, info.param, camera_index, old_value);
            camera::get_value(next, info.param, camera_index, new_value);

            bool write = old_value != new_value;
            write = write || (timing_changed && camera::depends_on_timing(info.param));
            write = write || (aec_now_off && (info.param == Param::EXPOSURE_US || info.param == Param::GAIN));
            if (!write) continue;

            op_count += camera::plan_camera_param(after,
                                                  camera_index,
                                                  info.param,
                                                  plan_after,
                                                  source_of(info.param, camera_index),
                                                  ops.data() + op_count,
                                                  ops.size() - op_count);
        }
    }

    // Raw register writes go last, in request order.
    if (!reset) {
        for (std::size_t index = 0U; index < this->entry_count; ++index) {
            const Entry& entry = this->entries[index];
            if (entry.param != (std::uint8_t) Param::RAW_REG) continue;
            if (op_count == ops.size()) {
                reply.nack(CONFIGURE, ControlReason::FAILED, (std::uint8_t) index);
                return ConfigureProgress::DONE;
            }
            const std::uint32_t raw = (std::uint32_t) entry.value;
            ops[op_count++] = camera::RegOp { entry.target,
                                              (std::uint8_t) ((raw >> 16U) & 0x01U),
                                              (std::uint8_t) ((raw >> 8U) & 0xFFU),
                                              (std::uint8_t) (raw & 0xFFU),
                                              0xFFU,
                                              (std::uint8_t) index };
        }
    }

    // All cameras plan at most 3 x CAMERA_SETUP_OPS operations, plus 39 raw writes.
    // The queue also has room for the parameters of a camera being set up again.
    this->cameras.clear_result();
    if (!this->cameras.enqueue(ops.data(), op_count)) {
        reply.nack(CONFIGURE, ControlReason::FAILED);
        return ConfigureProgress::DONE;
    }

    this->config = next;
    this->timing_changed = true;
    this->apply_leds();
    if (!this->cameras.idle()) return ConfigureProgress::PENDING;

    this->finish_reply(reply);
    return ConfigureProgress::DONE;
}

void CaptureControl::finish_reply(ControlReply& reply) {
    std::uint8_t failed_entry = 0xFFU;
    if (this->cameras.failed(failed_entry)) {
        reply.nack(CONFIGURE, ControlReason::FAILED, failed_entry);
        return;
    }

    // Echo the entries with the values now in effect.
    reply.ack(CONFIGURE);
    reply.append_u8(this->request_op);
    reply.append_u8((std::uint8_t) this->entry_count);
    for (std::size_t index = 0U; index < this->entry_count; ++index) {
        const Entry& entry = this->entries[index];
        std::int32_t value = entry.value;
        if (entry.param != camera::PARAM_ALL && entry.param != (std::uint8_t) Param::RAW_REG) {
            camera::get_value(this->config, (Param) entry.param, entry.target, value);
        }
        reply.append_u8(entry.param);
        reply.append_u8(entry.target);
        reply.append_le32((std::uint32_t) value);
    }
}

bool CaptureControl::set_log_level(std::uint8_t level, bool uart0_mirror) {
    if (level > (std::uint8_t) log::Level::DEBUG) return false;
    log::ring().set_level((log::Level) level);
    log::ring().set_uart0_mirror(uart0_mirror);
    return true;
}

bool CaptureControl::next_unsolicited(transport::ControlType& type, std::uint8_t* payload, std::uint16_t& payload_bytes) {
    // EVENTs first: the boot announcement, then camera news and timing margins.
    if (!this->booted_reported) {
        this->booted_reported = true;
        type = transport::ControlType::EVENT;
        payload[0] = (std::uint8_t) transport::ControlEvent::BOOTED;
        transport::protocol::ProtocolCodec::write_le32(payload + 1U, this->boot_id);
        payload[5] = this->reset_cause;
        payload_bytes = 6U;
        return true;
    }

    std::uint8_t         camera_index = 0U;
    camera::CameraNotice notice = camera::CameraNotice::NONE;
    if (this->cameras.take_notice(camera_index, notice)) {
        const bool faulted = notice == camera::CameraNotice::FAULTED;
        const bool reconnecting = notice == camera::CameraNotice::RECONNECTING;
        type = transport::ControlType::EVENT;
        payload[0] = (std::uint8_t) (faulted ? transport::ControlEvent::CAMERA_FAULT : transport::ControlEvent::CAMERA_RECONNECT);
        payload[1] = camera_index;
        payload[2] = faulted ? (std::uint8_t) this->cameras.fault(camera_index) : (std::uint8_t) (reconnecting ? 1U : 0U);
        payload_bytes = 3U;
        return true;
    }

    // The watchdog's margin: camera, the Hb now in effect, and how many bumps.
    for (std::size_t index = 0U; index < camera::CAMERA_COUNT; ++index) {
        if (!this->margin_event[index]) continue;
        this->margin_event[index] = false;
        type = transport::ControlType::EVENT;
        payload[0] = (std::uint8_t) transport::ControlEvent::CAMERA_TIMING_MARGIN;
        payload[1] = (std::uint8_t) index;
        transport::protocol::ProtocolCodec::write_le16(payload + 2U, this->plan_of(this->config, index).hb);
        payload[4] = this->margin_bumps[index];
        payload_bytes = 5U;
        return true;
    }

    // Then one log line.
    log::LogLine line;
    if (!log::ring().pop(line)) return false;
    type = transport::ControlType::LOG;
    payload_bytes = encode_log(line, payload);
    return true;
}

std::uint16_t CaptureControl::encode_log(const log::LogLine& line, std::uint8_t* payload) {
    payload[0] = (std::uint8_t) line.level;
    transport::protocol::ProtocolCodec::write_le16(payload + 1U, line.dropped_before);
    transport::protocol::ProtocolCodec::write_le32(payload + 3U, line.timestamp_ms);
    for (std::size_t index = 0U; index < line.text_bytes; ++index) payload[7U + index] = (std::uint8_t) line.text[index];
    return (std::uint16_t) (7U + line.text_bytes);
}

} // namespace ft::app
