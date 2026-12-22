#include "camera/camera_service.hpp"

#include <system.h>
#include <util.h>

#include "camera/camera_timing.hpp"
#include "log/log_ring.hpp"
#include "transport/control_handler.hpp"

namespace ft::camera {

namespace {

// SCCB runs at 100 kHz; the GC0308 allows 400 kHz, which bring-up did not qualify.
constexpr std::uint32_t SCCB_HZ = 100000U;

// TCA9546A with A0..A2 open (100 kOhm pull-downs). Control bit n enables channel
// n, and channel n serves DVPn.
constexpr std::uint8_t MUX_ADDRESS = 0x70U;

// The GC0308 logic runs from XCLK, so give it time after XCLK starts before SCCB.
// The bring-up firmware printed for more than 100 ms before its first SCCB access;
// production starts within about 25 ms of power-on, and the first camera then failed
// mid-table. Give the sensors time to finish their power-on reset.
constexpr std::uint32_t CAMERA_CLOCK_SETTLE_MS = 200U;

// Bring-up attempts per camera, and the pause between them.
constexpr std::uint32_t BRING_UP_ATTEMPTS = 3U;
constexpr std::uint32_t BRING_UP_RETRY_MS = 100U;

CameraFault fault_of(SccbStatus status) {
    return status == SccbStatus::TIMEOUT ? CameraFault::SCCB_TIMEOUT : CameraFault::NOT_FOUND;
}

// Returns true once `now` has reached or passed `due`, also across the wrap of the
// millisecond counter.
bool reached(std::uint32_t now, std::uint32_t due) {
    return (std::int32_t) (now - due) >= 0;
}

} // namespace

void CameraService::initialize(const CaptureConfig& config, std::uint32_t xclk_hz) {
    // DVP0 PCLK is on package pin 77, which is JTDI until released. SWD uses only
    // JTMS and JTCK, so the debugger and the C5 programmer keep working.
    SYS_DisableJTDI();

    UTIL_IdleMs(CAMERA_CLOCK_SETTLE_MS);
    this->bus.init(SCCB_HZ);
    this->current_channel = 0xFFU;

    // The mux must answer before any camera can.
    const SccbStatus mux = this->bus.write_byte(MUX_ADDRESS, 0x00U);
    if (mux != SccbStatus::OK) LOG_ERROR("camera mux 0x%02X: %s", (unsigned) MUX_ADDRESS, to_string(mux));
    // All channels are off now; the first select_channel() writes its channel.

    // A camera that fails is tried again from its soft reset.
    for (std::size_t camera = 0U; camera < CAMERA_COUNT; ++camera) {
        CameraFault fault = CameraFault::MUX_FAILED;
        for (std::uint32_t attempt = 1U; mux == SccbStatus::OK && attempt <= BRING_UP_ATTEMPTS; ++attempt) {
            fault = this->bring_up(camera, config, xclk_hz);
            if (fault == CameraFault::NONE) break;
            if (attempt < BRING_UP_ATTEMPTS) {
                LOG_WARNING("camera %u: attempt %u failed, retrying", (unsigned) camera, (unsigned) attempt);
                UTIL_IdleMs(BRING_UP_RETRY_MS);
            }
        }

        // One that fails every attempt starts out faulted; poll() goes on trying it,
        // first SLOW_RETRY_MS after power-on.
        CameraState& state = this->cameras[camera];
        state.stage = fault == CameraFault::NONE ? Stage::IN_USE : Stage::WAITING;
        if (fault == CameraFault::NONE) continue;
        state.fault = fault;
        state.cause = fault;
        state.failures = RECONNECT_ATTEMPTS;
        state.notice = CameraNotice::FAULTED;
        state.due_ms = SLOW_RETRY_MS;
    }
}

bool CameraService::probe(std::size_t camera, SccbStatus& status) {
    CameraState& state = this->cameras[camera];
    std::uint8_t id = 0U;

    status = this->sensor.read_chip_id(id);
    state.chip_id = status == SccbStatus::OK ? id : 0U;
    state.present = state.chip_id == Gc0308::CHIP_ID;
    return state.present;
}

CameraFault CameraService::bring_up(std::size_t camera, const CaptureConfig& config, std::uint32_t xclk_hz) {
    const SccbStatus channel = this->select_channel(camera);
    if (channel != SccbStatus::OK) {
        LOG_ERROR("camera %u: mux channel %s", (unsigned) camera, to_string(channel));
        return CameraFault::MUX_FAILED;
    }

    SccbStatus answer = SccbStatus::OK;
    if (!this->probe(camera, answer)) {
        LOG_ERROR("camera %u: no GC0308 (%s, ID 0x%02X)",
                  (unsigned) camera,
                  to_string(answer),
                  (unsigned) this->cameras[camera].chip_id);
        return answer == SccbStatus::OK ? CameraFault::NOT_FOUND : fault_of(answer);
    }

    LOG_INFO("camera %u: GC0308, configuring", (unsigned) camera);
    const Gc0308Result result = this->sensor.configure();
    if (result != Gc0308Result::OK)
        return result == Gc0308Result::VERIFY_FAILED ? CameraFault::VERIFY_FAILED : CameraFault::SCCB_TIMEOUT;

    // Apply the timing block and every camera parameter, so the sensor matches the
    // configuration rather than the table defaults.
    TimingInputs inputs;
    inputs.turbo = config.global.turbo_enable != 0;
    inputs.pclk_hz = xclk_hz / 2U;
    inputs.pclk_standard_hz = xclk_hz / 2U;
    const TimingPlan plan = plan_timing(config.cameras[camera], inputs);

    std::array<RegOp, CAMERA_SETUP_OPS> ops {};
    const std::size_t count = plan_camera_setup(config.cameras[camera], (std::uint8_t) camera, plan, ops.data(), ops.size());
    for (std::size_t index = 0U; index < count; ++index) {
        const SccbStatus status = this->execute(ops[index]);
        if (status != SccbStatus::OK) return fault_of(status);
    }

    this->sensor.report(xclk_hz);
    return CameraFault::NONE;
}

std::uint8_t CameraService::status(std::size_t camera) const {
    const CameraState& state = this->cameras[camera];
    const unsigned     present = state.present ? transport::CAMERA_PRESENT : 0U;

    if (state.stage == Stage::IN_USE) return (std::uint8_t) (present | transport::CAMERA_CONFIGURED);
    if (state.fault == CameraFault::NONE) return (std::uint8_t) (present | transport::CAMERA_RECONNECTING);
    return (std::uint8_t) (present | transport::CAMERA_FAULT | ((unsigned) state.fault << transport::CAMERA_FAULT_CODE_SHIFT));
}

bool CameraService::takes_writes(std::size_t camera) const {
    const Stage stage = this->cameras[camera].stage;
    return stage == Stage::IN_USE || stage == Stage::WRITING_PARAMETERS || stage == Stage::TRIAL;
}

bool CameraService::enqueue(const RegOp* ops, std::size_t count) {
    if (count > QUEUE_CAPACITY - this->queue_count) return false;
    for (std::size_t index = 0U; index < count; ++index) {
        this->queue[(this->queue_head + this->queue_count) % QUEUE_CAPACITY] = ops[index];
        ++this->queue_count;
    }
    return true;
}

void CameraService::poll(std::uint32_t now_ms) {
    // A camera that has delivered for a while starts with a clean record again.
    for (CameraState& state : this->cameras) {
        if (!state.proving || !reached(now_ms, state.back_ms + STABLE_MS)) continue;
        state.proving = false;
        state.failures = 0U;
    }

    if (this->queue_count != 0U) this->run_operation(now_ms);
    else this->poll_reconnect(now_ms);
}

void CameraService::run_operation(std::uint32_t now_ms) {
    const RegOp  op = this->queue[this->queue_head];
    CameraState& state = this->cameras[op.camera];

    // The parameters of an attempt keep its pace.
    if (state.stage == Stage::WRITING_PARAMETERS) {
        if (!reached(now_ms, this->next_step_ms)) return;
        this->next_step_ms = now_ms + STEP_MS;
    }

    this->queue_head = (this->queue_head + 1U) % QUEUE_CAPACITY;
    --this->queue_count;

    // The remaining operations of a camera that failed meanwhile are skipped.
    if (!this->takes_writes(op.camera)) return;

    const SccbStatus status = this->execute(op);
    if (status == SccbStatus::OK) return;

    // The camera is set up again from its reset, with the configuration then in
    // effect. Only a camera in use fails the configure request; the others carry on.
    if (state.stage == Stage::IN_USE) {
        LOG_ERROR("camera %u: P%u:0x%02X write %s",
                  (unsigned) op.camera,
                  (unsigned) op.page,
                  (unsigned) op.reg,
                  to_string(status));
        if (!this->batch_failed) {
            this->batch_failed = true;
            this->failed_entry = op.entry;
        }
        this->drop(op.camera, fault_of(status), now_ms);
        return;
    }
    this->attempt_failed_on_bus(op.camera, to_string(status), now_ms);
}

void CameraService::poll_reconnect(std::uint32_t now_ms) {
    if (this->setup_camera == NO_CAMERA) {
        this->start_attempt(now_ms);
        return;
    }

    // The queue is empty here, so the parameters are written.
    CameraState& state = this->cameras[this->setup_camera];
    if (state.stage == Stage::WRITING_PARAMETERS) {
        state.stage = Stage::TRIAL;
        this->setup_camera = NO_CAMERA;
        return;
    }

    if (state.stage == Stage::SETUP && reached(now_ms, this->next_step_ms)) this->run_attempt_step(now_ms);
}

void CameraService::start_attempt(std::uint32_t now_ms) {
    // The camera that has waited longest, so that no camera is starved.
    for (std::size_t camera = 0U; camera < CAMERA_COUNT; ++camera) {
        const CameraState& state = this->cameras[camera];
        if (state.stage != Stage::WAITING || !reached(now_ms, state.due_ms)) continue;
        if (this->setup_camera != NO_CAMERA && reached(state.due_ms, this->cameras[this->setup_camera].due_ms)) continue;
        this->setup_camera = camera;
    }
    if (this->setup_camera == NO_CAMERA) return;

    this->cameras[this->setup_camera].stage = Stage::SETUP;
    this->setup.start();
    this->probed = false;
    this->next_step_ms = now_ms;
}

void CameraService::run_attempt_step(std::uint32_t now_ms) {
    const std::size_t camera = this->setup_camera;
    this->next_step_ms = now_ms + STEP_MS;

    const SccbStatus channel = this->select_channel(camera);
    if (channel != SccbStatus::OK) {
        this->attempt_failed_on_bus(camera, "mux channel failed", now_ms);
        return;
    }

    // An unplugged camera ends the attempt here, after one short transaction.
    if (!this->probed) {
        SccbStatus answer = SccbStatus::OK;
        this->probed = this->probe(camera, answer);
        if (!this->probed) this->attempt_failed_on_bus(camera, "no answer", now_ms);
        return;
    }

    std::uint32_t pause_ms = 0U;
    switch (this->setup.step(pause_ms)) {
    case Gc0308Setup::Progress::WORKING:
        break;
    case Gc0308Setup::Progress::DONE:
        this->cameras[camera].stage = Stage::NEEDS_PARAMETERS;
        break;
    case Gc0308Setup::Progress::SCCB_FAILED:
        this->attempt_failed_on_bus(camera, "setup failed", now_ms);
        break;
    case Gc0308Setup::Progress::VERIFY_FAILED:
        this->attempt_failed_on_bus(camera, "settings did not read back", now_ms);
        break;
    }
    this->next_step_ms += pause_ms;
}

bool CameraService::needs_parameters(std::size_t& camera) const {
    if (this->setup_camera == NO_CAMERA) return false;
    camera = this->setup_camera;
    return this->cameras[camera].stage == Stage::NEEDS_PARAMETERS;
}

void CameraService::supply_parameters(std::size_t camera, const RegOp* ops, std::size_t count) {
    // Without room now, the owner supplies them again on a later pass.
    if (this->enqueue(ops, count)) this->cameras[camera].stage = Stage::WRITING_PARAMETERS;
}

void CameraService::drop(std::size_t camera, CameraFault cause, std::uint32_t now_ms) {
    CameraState& state = this->cameras[camera];
    state.cause = cause;

    // A camera that failed again soon after it came back carries on where it was, so
    // a loose contact ends in the fault.
    if (state.proving) {
        state.notice = CameraNotice::RECONNECTING;
        this->attempt_failed(camera, "it stopped again", now_ms);
        return;
    }

    LOG_WARNING("camera %u: %s, reconnecting",
                (unsigned) camera,
                cause == CameraFault::NO_FRAMES ? "no data" : "register access failed");
    state.stage = Stage::WAITING;
    state.notice = CameraNotice::RECONNECTING;
    state.failures = 0U;
    state.due_ms = now_ms;
}

void CameraService::attempt_failed(std::size_t camera, const char* reason, std::uint32_t now_ms) {
    CameraState& state = this->cameras[camera];

    state.stage = Stage::WAITING;
    state.proving = false;
    if (this->setup_camera == camera) this->setup_camera = NO_CAMERA;

    // The slow attempts of a faulted camera fail quietly.
    if (state.fault != CameraFault::NONE) {
        state.due_ms = now_ms + SLOW_RETRY_MS;
        return;
    }

    ++state.failures;
    if (state.failures < RECONNECT_ATTEMPTS) {
        LOG_WARNING("camera %u: reconnect attempt %u failed: %s", (unsigned) camera, (unsigned) state.failures, reason);
        state.due_ms = now_ms + RETRY_MS;
        return;
    }

    LOG_ERROR("camera %u: could not reconnect (%s), trying again every %u s",
              (unsigned) camera,
              reason,
              (unsigned) (SLOW_RETRY_MS / 1000U));
    state.fault = state.cause;
    state.notice = CameraNotice::FAULTED;
    state.due_ms = now_ms + SLOW_RETRY_MS;
}

void CameraService::attempt_failed_on_bus(std::size_t camera, const char* reason, std::uint32_t now_ms) {
    static_cast<void>(this->bus.write_byte(MUX_ADDRESS, 0x00U));
    this->current_channel = 0xFFU;
    this->attempt_failed(camera, reason, now_ms);
}

void CameraService::report_silent(std::size_t camera, std::uint32_t now_ms) {
    const Stage stage = this->cameras[camera].stage;

    if (stage == Stage::IN_USE) this->drop(camera, CameraFault::NO_FRAMES, now_ms);
    else if (stage == Stage::TRIAL) this->attempt_failed(camera, "no data", now_ms);
}

// A camera index and a time; the caller passes the clock directly.
// NOLINTNEXTLINE(bugprone-easily-swappable-parameters)
void CameraService::report_streaming(std::size_t camera, std::uint32_t now_ms) {
    CameraState& state = this->cameras[camera];
    if (state.stage != Stage::TRIAL) return;

    LOG_INFO("camera %u: delivers data again", (unsigned) camera);
    state.stage = Stage::IN_USE;
    state.fault = CameraFault::NONE;
    state.notice = CameraNotice::BACK;
    state.proving = true;
    state.back_ms = now_ms;
}

std::uint8_t CameraService::cameras_out(bool capture_running) const {
    std::uint8_t mask = 0U;

    for (std::size_t index = 0U; index < CAMERA_COUNT; ++index) {
        const Stage stage = this->cameras[index].stage;
        if (stage == Stage::IN_USE || (stage == Stage::TRIAL && capture_running)) continue;
        mask = (std::uint8_t) (mask | (1U << index));
    }
    return mask;
}

bool CameraService::take_notice(std::uint8_t& camera, CameraNotice& notice) {
    for (std::size_t index = 0U; index < CAMERA_COUNT; ++index) {
        CameraState& state = this->cameras[index];
        if (state.notice == CameraNotice::NONE) continue;
        camera = (std::uint8_t) index;
        notice = state.notice;
        state.notice = CameraNotice::NONE;
        return true;
    }
    return false;
}

// Camera, page and register follow the SCCB addressing order at every call site.
// NOLINTNEXTLINE(bugprone-easily-swappable-parameters)
SccbStatus CameraService::read_register(std::size_t camera, std::uint8_t page, std::uint8_t reg, std::uint8_t& value) {
    if (camera == this->setup_camera) return SccbStatus::NACK;

    SccbStatus status = this->select_channel(camera);
    if (status == SccbStatus::OK) status = this->sensor.select_page(page);
    if (status == SccbStatus::OK) status = this->sensor.read(reg, value);
    return status;
}

SccbStatus CameraService::select_channel(std::size_t camera) {
    if (this->current_channel == camera) return SccbStatus::OK;

    const SccbStatus status = this->bus.write_byte(MUX_ADDRESS, (std::uint8_t) (1U << camera));
    this->current_channel = status == SccbStatus::OK ? (std::uint8_t) camera : 0xFFU;
    return status;
}

SccbStatus CameraService::execute(const RegOp& op) {
    SccbStatus status = this->select_channel(op.camera);
    if (status == SccbStatus::OK) status = this->sensor.select_page(op.page);
    if (status != SccbStatus::OK) return status;

    // A partial write merges the new bits into the register's current value.
    std::uint8_t value = op.value;
    if (op.mask != 0xFFU) {
        std::uint8_t current = 0U;
        status = this->sensor.read(op.reg, current);
        if (status != SccbStatus::OK) return status;
        const unsigned keep = 0xFFU & ~(unsigned) op.mask;
        value = (std::uint8_t) (((unsigned) current & keep) | ((unsigned) op.value & op.mask));
    }
    return this->sensor.write(op.reg, value);
}

} // namespace ft::camera
