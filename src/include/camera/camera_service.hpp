#pragma once

#include <array>
#include <cstddef>
#include <cstdint>

#include "camera/capture_config.hpp"
#include "camera/gc0308.hpp"
#include "camera/sccb_bus.hpp"

namespace ft::camera {

// Camera fault codes, as reported in the UART CAMERA_FAULT event.
enum class CameraFault : std::uint8_t {
    NONE = 0U,
    NOT_FOUND = 1U,
    SCCB_TIMEOUT = 2U,
    MUX_FAILED = 3U,
    VERIFY_FAILED = 4U,
    NO_FRAMES = 5U
};

// Owns the SCCB bus, the TCA9546A mux and the three GC0308 sensors. initialize()
// brings them up with blocking calls at boot; afterwards parameter changes go
// through a queue of register operations that poll() executes one per call, so a
// change never stalls the transport worker for longer than one register access.
class CameraService {
public:
    // Releases the JTDI pin (DVP0 PCLK), starts SCCB, then probes, configures and
    // applies the given parameters to every camera. Blocks for about a second.
    void initialize(const CaptureConfig& config, std::uint32_t xclk_hz);

    // Status bits of a camera (transport CAMERA_PRESENT, CAMERA_CONFIGURED,
    // CAMERA_FAULT), its chip ID (0 when it did not answer) and its fault code.
    std::uint8_t status(std::size_t camera) const {
        return this->cameras[camera].status;
    }
    std::uint8_t chip_id(std::size_t camera) const {
        return this->cameras[camera].chip_id;
    }
    CameraFault fault(std::size_t camera) const {
        return this->cameras[camera].fault;
    }

    // Queues register operations. Returns false, queueing none, when they do not fit.
    bool enqueue(const RegOp* ops, std::size_t count);
    // True when every queued operation has run.
    bool idle() const {
        return this->queue_count == 0U;
    }
    // Clears the result of the previous batch; call before enqueueing a new one.
    void clear_result() {
        this->batch_failed = false;
        this->failed_entry = 0xFFU;
        this->failed_cameras = 0U;
    }
    // True if an operation of the current batch failed; entry is its configure entry.
    bool failed(std::uint8_t& entry) const {
        entry = this->failed_entry;
        return this->batch_failed;
    }

    // Executes the next queued operation, if any.
    void poll();

    // Reads one register synchronously (for read-only parameters and RAW_REG).
    SccbStatus read_register(std::size_t camera, std::uint8_t page, std::uint8_t reg, std::uint8_t& value);

    // Takes the next camera whose fault is not yet reported. Returns false when none.
    bool take_fault_event(std::uint8_t& camera, CameraFault& fault);

    // Cameras that are not usable for capture (bit n is camera n): not
    // configured at bring-up, or faulted.
    std::uint8_t unusable_cameras() const;
    // Records that a camera started no frame when capture started, though it
    // answered on SCCB: it is faulted with NO_FRAMES and reported.
    void report_no_frames(std::size_t camera) {
        this->set_fault(camera, CameraFault::NO_FRAMES);
    }

private:
    struct CameraState {
        std::uint8_t status = 0U;
        std::uint8_t chip_id = 0U;
        CameraFault  fault = CameraFault::NONE;
        bool         fault_reported = true;
    };

    SccbStatus select_channel(std::size_t camera);
    SccbStatus execute(const RegOp& op);
    void       set_fault(std::size_t camera, CameraFault fault);
    void       bring_up(std::size_t camera, const CaptureConfig& config, std::uint32_t xclk_hz);

    // A configure request plans at most 3 x (25 timing + 22 parameter) operations
    // plus 39 raw writes (CaptureControl::OPS_MAX).
    static constexpr std::size_t QUEUE_CAPACITY = 256U;

    SccbBus                               bus {};
    Gc0308                                sensor { this->bus };
    std::array<CameraState, CAMERA_COUNT> cameras {};
    std::array<RegOp, QUEUE_CAPACITY>     queue {};
    std::size_t                           queue_head = 0U;
    std::size_t                           queue_count = 0U;
    bool                                  batch_failed = false;
    std::uint8_t                          failed_entry = 0xFFU;
    std::uint8_t                          failed_cameras = 0U;     // bit n: camera n failed in this batch
    std::uint8_t                          current_channel = 0xFFU; // 0xFF: unknown
};

} // namespace ft::camera
