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

// What happened to a camera, for the events to the C5.
enum class CameraNotice : std::uint8_t {
    NONE,
    RECONNECTING, // it left capture and is being set up again
    FAULTED,      // the attempts to bring it back failed; they go on more slowly
    BACK          // it delivers data again
};

// Owns the SCCB bus, the TCA9546A mux and the three GC0308 sensors. initialize()
// brings them up with blocking calls at boot; afterwards parameter changes go
// through a queue of register operations that poll() executes one per call, so a
// change never stalls the transport worker for longer than one register access.
//
// A camera that fails later, most often through a loose cable, is reconnected
// (protocol/uart/CONTROL_UART.md, "Camera reconnection"): it leaves capture, poll()
// sets it up again step by step, and it joins capture on trial until its first
// chunk. After RECONNECT_ATTEMPTS failures in a row it is faulted and tried again
// at longer intervals.
class CameraService {
public:
    static constexpr std::uint32_t RECONNECT_ATTEMPTS = 3U;
    static constexpr std::uint32_t RETRY_MS = 1000U;       // between the first attempts
    static constexpr std::uint32_t SLOW_RETRY_MS = 10000U; // while faulted
    // Time a camera has to deliver after it came back before its failures are
    // forgotten, so a loose contact does not reconnect for ever.
    static constexpr std::uint32_t STABLE_MS = 5000U;
    // Pause between the register accesses of an attempt. One access keeps the main
    // loop from the record sender for up to 1.3 ms.
    static constexpr std::uint32_t STEP_MS = 4U;

    // Releases the JTDI pin (DVP0 PCLK), starts SCCB, then probes, configures and
    // applies the given parameters to every camera. Blocks for about a second.
    void initialize(const CaptureConfig& config, std::uint32_t xclk_hz);

    // Status byte of a camera (the transport CAMERA_ bits and the fault code), its
    // chip ID (0 when it did not answer) and its fault code.
    std::uint8_t status(std::size_t camera) const;
    std::uint8_t chip_id(std::size_t camera) const {
        return this->cameras[camera].chip_id;
    }
    CameraFault fault(std::size_t camera) const {
        return this->cameras[camera].fault;
    }

    // True for a camera that takes part in capture.
    bool usable(std::size_t camera) const {
        return this->cameras[camera].stage == Stage::IN_USE;
    }
    // True for a camera whose registers hold the configuration, so that changes to
    // it have to be written. The others get the whole configuration later.
    bool takes_writes(std::size_t camera) const;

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
    }
    // True if an operation of the current batch failed on a camera in use; entry is
    // its configure entry.
    bool failed(std::uint8_t& entry) const {
        entry = this->failed_entry;
        return this->batch_failed;
    }

    // Executes the next queued operation, or else the next step of a reconnection.
    void poll(std::uint32_t now_ms);

    // Reads one register synchronously (for read-only parameters and RAW_REG).
    // Refused while the camera is being set up, whose steps depend on the page.
    SccbStatus read_register(std::size_t camera, std::uint8_t page, std::uint8_t reg, std::uint8_t& value);

    // Takes the next camera with news. Returns false when there is none.
    bool take_notice(std::uint8_t& camera, CameraNotice& notice);

    // Cameras to leave out of capture (bit n is camera n). A camera on trial joins
    // only a running capture, so that a dead one never delays a start.
    std::uint8_t cameras_out(bool capture_running) const;

    // The transport's findings: the camera completed no chunk within its limit, or
    // its first one after it joined capture.
    void report_silent(std::size_t camera, std::uint32_t now_ms);
    void report_streaming(std::size_t camera, std::uint32_t now_ms);

    // The camera whose sensor is set up and now needs its capture parameters, which
    // the owner of the configuration supplies. False when there is none.
    bool needs_parameters(std::size_t& camera) const;
    void supply_parameters(std::size_t camera, const RegOp* ops, std::size_t count);

private:
    enum class Stage : std::uint8_t {
        IN_USE,             // takes part in capture
        WAITING,            // the next attempt is due at due_ms
        SETUP,              // the attempt writes the sensor's own registers
        NEEDS_PARAMETERS,   // those are done; waits for supply_parameters()
        WRITING_PARAMETERS, // the parameters are in the queue
        TRIAL               // set up; joins capture until its first chunk or silence
    };

    struct CameraState {
        Stage         stage = Stage::WAITING;
        bool          present = false;
        std::uint8_t  chip_id = 0U;
        CameraFault   fault = CameraFault::NONE; // set after the last quick attempt
        CameraFault   cause = CameraFault::NONE; // what started the reconnection
        CameraNotice  notice = CameraNotice::NONE;
        std::uint32_t failures = 0U;   // failed attempts, kept while proving
        bool          proving = false; // came back less than STABLE_MS ago
        std::uint32_t back_ms = 0U;    // when it came back
        std::uint32_t due_ms = 0U;     // next attempt while WAITING
    };

    static constexpr std::size_t NO_CAMERA = CAMERA_COUNT;

    SccbStatus select_channel(std::size_t camera);
    SccbStatus execute(const RegOp& op);
    bool       probe(std::size_t camera, SccbStatus& status);

    // Boot bring-up of one camera; returns its fault, or NONE.
    CameraFault bring_up(std::size_t camera, const CaptureConfig& config, std::uint32_t xclk_hz);

    void run_operation(std::uint32_t now_ms);
    void poll_reconnect(std::uint32_t now_ms);
    void start_attempt(std::uint32_t now_ms);
    void run_attempt_step(std::uint32_t now_ms);

    // A camera in use failed: out of capture, and the first attempt is due.
    void drop(std::size_t camera, CameraFault cause, std::uint32_t now_ms);
    // An attempt failed; schedules the next one, and faults the camera after the last
    // quick one.
    void attempt_failed(std::size_t camera, const char* reason, std::uint32_t now_ms);
    // The same after a bus error. Closes the mux channel, so that the camera cannot
    // disturb the bus until the next attempt.
    void attempt_failed_on_bus(std::size_t camera, const char* reason, std::uint32_t now_ms);

    // The largest configure request plans 3 x CAMERA_SETUP_OPS operations plus 39 raw
    // writes, and at most one camera's parameters are queued before it.
    static constexpr std::size_t QUEUE_CAPACITY = 256U;

    SccbBus                               bus {};
    Gc0308                                sensor { this->bus };
    std::array<CameraState, CAMERA_COUNT> cameras {};
    std::array<RegOp, QUEUE_CAPACITY>     queue {};
    std::size_t                           queue_head = 0U;
    std::size_t                           queue_count = 0U;
    bool                                  batch_failed = false;
    std::uint8_t                          failed_entry = 0xFFU;
    std::uint8_t                          current_channel = 0xFFU; // 0xFF: unknown

    // The attempt in progress. The cameras are set up one after another.
    Gc0308Setup   setup { this->sensor };
    std::size_t   setup_camera = NO_CAMERA;
    bool          probed = false;
    std::uint32_t next_step_ms = 0U;
};

} // namespace ft::camera
