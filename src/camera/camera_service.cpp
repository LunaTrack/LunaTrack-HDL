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
    if (mux != SccbStatus::OK) {
        LOG_ERROR("camera mux 0x%02X: %s", (unsigned) MUX_ADDRESS, to_string(mux));
        for (std::size_t camera = 0U; camera < CAMERA_COUNT; ++camera) this->set_fault(camera, CameraFault::MUX_FAILED);
        return;
    }
    // All channels are off now; the first select_channel() writes its channel.

    // A camera that fails is tried again from its soft reset; only a camera that
    // fails every attempt stays faulted.
    for (std::size_t camera = 0U; camera < CAMERA_COUNT; ++camera) {
        for (std::uint32_t attempt = 1U; attempt <= BRING_UP_ATTEMPTS; ++attempt) {
            this->bring_up(camera, config, xclk_hz);
            if ((this->cameras[camera].status & transport::CAMERA_CONFIGURED) != 0U) break;
            if (attempt < BRING_UP_ATTEMPTS) {
                LOG_WARNING("camera %u: attempt %u failed, retrying", (unsigned) camera, (unsigned) attempt);
                UTIL_IdleMs(BRING_UP_RETRY_MS);
            }
        }
    }
}

void CameraService::bring_up(std::size_t camera, const CaptureConfig& config, std::uint32_t xclk_hz) {
    CameraState& state = this->cameras[camera];
    state = CameraState {};

    const SccbStatus channel = this->select_channel(camera);
    if (channel != SccbStatus::OK) {
        LOG_ERROR("camera %u: mux channel %s", (unsigned) camera, to_string(channel));
        this->set_fault(camera, CameraFault::MUX_FAILED);
        return;
    }

    std::uint8_t     id = 0U;
    const SccbStatus probe = this->sensor.read_chip_id(id);
    if (probe != SccbStatus::OK || id != Gc0308::CHIP_ID) {
        LOG_ERROR("camera %u: no GC0308 (%s, ID 0x%02X)", (unsigned) camera, to_string(probe), (unsigned) id);
        state.chip_id = probe == SccbStatus::OK ? id : 0U;
        this->set_fault(camera, probe == SccbStatus::OK ? CameraFault::NOT_FOUND : fault_of(probe));
        return;
    }
    state.chip_id = id;
    state.status = transport::CAMERA_PRESENT;

    LOG_INFO("camera %u: GC0308, configuring", (unsigned) camera);
    const Gc0308Result result = this->sensor.configure();
    if (result != Gc0308Result::OK) {
        this->set_fault(camera, result == Gc0308Result::VERIFY_FAILED ? CameraFault::VERIFY_FAILED : CameraFault::SCCB_TIMEOUT);
        return;
    }

    // Apply the timing block and every camera parameter, so the sensor matches the
    // configuration rather than the table defaults.
    TimingInputs inputs;
    inputs.turbo = config.global.turbo_enable != 0;
    inputs.pclk_hz = xclk_hz / 2U;
    inputs.pclk_standard_hz = xclk_hz / 2U;
    const TimingPlan plan = plan_timing(config.cameras[camera], inputs);

    // The timing block first (step 0), then each parameter; the timing
    // parameters plan nothing of their own.
    std::array<RegOp, TIMING_BLOCK_OPS> ops {};
    for (std::size_t step = 0U; step <= PARAMS.size(); ++step) {
        std::size_t count = 0U;
        if (step == 0U) {
            count = plan_timing_block(plan, nullptr, (std::uint8_t) camera, 0xFFU, ops.data(), ops.size());
        } else {
            const ParamInfo& info = PARAMS[step - 1U];
            if (info.global || info.read_only || info.param == Param::RAW_REG) continue;
            count = plan_camera_param(config.cameras[camera],
                                      (std::uint8_t) camera,
                                      info.param,
                                      plan,
                                      0xFFU,
                                      ops.data(),
                                      ops.size());
        }
        for (std::size_t index = 0U; index < count; ++index) {
            const SccbStatus status = this->execute(ops[index]);
            if (status != SccbStatus::OK) {
                this->set_fault(camera, fault_of(status));
                return;
            }
        }
    }

    this->sensor.report(xclk_hz);
    state.status = (std::uint8_t) (state.status | transport::CAMERA_CONFIGURED);
}

bool CameraService::enqueue(const RegOp* ops, std::size_t count) {
    if (count > QUEUE_CAPACITY - this->queue_count) return false;
    for (std::size_t index = 0U; index < count; ++index) {
        this->queue[(this->queue_head + this->queue_count) % QUEUE_CAPACITY] = ops[index];
        ++this->queue_count;
    }
    return true;
}

void CameraService::poll() {
    if (this->queue_count == 0U) return;

    const RegOp op = this->queue[this->queue_head];
    this->queue_head = (this->queue_head + 1U) % QUEUE_CAPACITY;
    --this->queue_count;

    // Operations of a camera that failed in this batch are skipped.
    if ((this->failed_cameras & (1U << op.camera)) != 0U) return;

    const SccbStatus status = this->execute(op);
    if (status == SccbStatus::OK) return;

    // A failed access drops the camera's remaining operations of the batch, and
    // the camera is marked faulted until the next AG32 restart. The other cameras
    // carry on.
    LOG_ERROR("camera %u: P%u:0x%02X write %s", (unsigned) op.camera, (unsigned) op.page, (unsigned) op.reg, to_string(status));
    this->set_fault(op.camera, fault_of(status));
    if (!this->batch_failed) {
        this->batch_failed = true;
        this->failed_entry = op.entry;
    }
    this->failed_cameras = (std::uint8_t) (this->failed_cameras | (1U << op.camera));
}

// Camera, page and register follow the SCCB addressing order at every call site.
// NOLINTNEXTLINE(bugprone-easily-swappable-parameters)
SccbStatus CameraService::read_register(std::size_t camera, std::uint8_t page, std::uint8_t reg, std::uint8_t& value) {
    SccbStatus status = this->select_channel(camera);
    if (status == SccbStatus::OK) status = this->sensor.select_page(page);
    if (status == SccbStatus::OK) status = this->sensor.read(reg, value);
    return status;
}

std::uint8_t CameraService::unusable_cameras() const {
    std::uint8_t mask = 0U;

    for (std::size_t index = 0U; index < CAMERA_COUNT; ++index) {
        const std::uint8_t status = this->cameras[index].status;
        if ((status & transport::CAMERA_CONFIGURED) == 0U || (status & transport::CAMERA_FAULT) != 0U)
            mask = (std::uint8_t) (mask | (1U << index));
    }
    return mask;
}

bool CameraService::take_fault_event(std::uint8_t& camera, CameraFault& fault) {
    for (std::size_t index = 0U; index < CAMERA_COUNT; ++index) {
        CameraState& state = this->cameras[index];
        if (state.fault_reported) continue;
        state.fault_reported = true;
        camera = (std::uint8_t) index;
        fault = state.fault;
        return true;
    }
    return false;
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

void CameraService::set_fault(std::size_t camera, CameraFault fault) {
    CameraState& state = this->cameras[camera];
    state.status = (std::uint8_t) (state.status | transport::CAMERA_FAULT);
    if (state.fault == CameraFault::NONE) {
        state.fault = fault;
        state.fault_reported = false;
    }
}

} // namespace ft::camera
