#include <array>
#include <cassert>
#include <cstdint>
#include <cstdlib>
#include <memory>
#include <vector>

#include <system.h>
#include <util.h>

#include "app/build_identity.hpp"
#include "app/capture_control.hpp"
#include "camera/camera_service.hpp"
#include "camera/sccb_bus.hpp"
#include "clock/xclk_controller.hpp"
#include "led/ir_led.hpp"
#include "transport/control_handler.hpp"
#include "transport/internal/transport_backend.hpp"

// Reconnection of a camera (protocol/uart/CONTROL_UART.md) with the production camera
// service, sensor driver and capture control. Only the hardware below them is
// replaced: the SCCB bus with three simulated sensors behind the mux, the clock, and
// the LEDs.

namespace {

using ft::app::CaptureControl;
using ft::camera::CameraFault;
using ft::camera::CameraService;
using ft::camera::CaptureConfig;
using ft::camera::Param;
using ft::camera::SccbStatus;
using ft::transport::CaptureState;
using ft::transport::ConfigureProgress;
using ft::transport::ControlEvent;
using ft::transport::ControlReply;
using ft::transport::ControlType;

constexpr std::uint8_t OK_STATUS = ft::transport::CAMERA_PRESENT | ft::transport::CAMERA_CONFIGURED;

// A GC0308 as far as the driver sees it: two register pages behind 0xFE. It keeps its
// registers only while it has power, and outputs frames only when they are set up.
struct SimulatedSensor {
    using Registers = std::array<std::array<std::uint8_t, 256U>, 2U>;

    Registers registers {};
    bool      plugged = true;
    bool      stuck = false;   // the bus never completes a transfer to it
    bool      outputs = true;  // false: it answers on SCCB but its data lines are open
    bool      forgets = false; // a setting does not stay written
    unsigned  resets = 0U;

    void reset() {
        this->registers = {};
        this->registers[0][0x00] = ft::camera::Gc0308::CHIP_ID;
        ++this->resets;
    }
    void unplug() {
        this->plugged = false;
        this->reset();
    }
    bool delivers() const {
        return this->plugged && this->outputs && this->registers[0][0x25] == 0x0FU;
    }
    SccbStatus answer() const {
        if (this->stuck) return SccbStatus::TIMEOUT;
        return this->plugged ? SccbStatus::OK : SccbStatus::NACK;
    }
    std::uint8_t& at(std::uint8_t reg) {
        // 0xFE is on both pages.
        return this->registers[reg == 0xFEU ? 0U : this->registers[0][0xFE] & 1U][reg];
    }
};

std::array<SimulatedSensor, 3U> sensors;
std::uint8_t                    mux_channels = 0U;
unsigned                        bus_accesses = 0U;

SimulatedSensor* selected_sensor() {
    for (std::size_t index = 0U; index < sensors.size(); ++index)
        if (mux_channels == (1U << index)) return &sensors[index];
    return nullptr;
}

} // namespace

// The hardware layer under the code being tested.
// NOLINTBEGIN(readability-identifier-naming): SDK names
extern "C" void SYS_DisableJTDI(void) {}
extern "C" void UTIL_IdleMs(std::uint32_t) {}
// NOLINTEND(readability-identifier-naming)

namespace ft::camera {

const char* to_string(SccbStatus status) {
    return status == SccbStatus::OK ? "OK" : status == SccbStatus::NACK ? "NACK" : "TIMEOUT";
}
void       SccbBus::init(std::uint32_t) {}
SccbStatus SccbBus::write_byte(std::uint8_t, std::uint8_t value) {
    ++bus_accesses;
    mux_channels = value;
    return SccbStatus::OK;
}
SccbStatus SccbBus::write_reg(std::uint8_t, std::uint8_t reg, std::uint8_t value) {
    ++bus_accesses;
    SimulatedSensor* const sensor = selected_sensor();
    if (sensor == nullptr) return SccbStatus::NACK;
    if (sensor->answer() != SccbStatus::OK) return sensor->answer();
    if (reg == 0xFEU && (value & 0x80U) != 0U) sensor->reset();
    else if (!(sensor->forgets && reg == 0x25U)) sensor->at(reg) = value;
    return SccbStatus::OK;
}
SccbStatus SccbBus::read_reg(std::uint8_t, std::uint8_t reg, std::uint8_t& value) {
    ++bus_accesses;
    SimulatedSensor* const sensor = selected_sensor();
    if (sensor == nullptr) return SccbStatus::NACK;
    if (sensor->answer() == SccbStatus::OK) value = sensor->at(reg);
    return sensor->answer();
}

} // namespace ft::camera

namespace ft::clock {

XclkStatus XclkController::configure_khz(std::uint32_t xclk_khz) {
    this->achieved_hz = xclk_khz * 1000U;
    return XclkStatus::OK;
}
std::uint32_t XclkController::predict_khz(std::uint32_t xclk_khz) const {
    return xclk_khz;
}
std::uint32_t XclkController::predict_hz(std::uint32_t xclk_khz) const {
    return xclk_khz * 1000U;
}

} // namespace ft::clock

namespace ft::led {

void IrLed::initialize(std::uint32_t) {}
void IrLed::set_frequency(std::uint32_t) {}
void IrLed::set_duty(std::size_t, std::uint32_t) {}

} // namespace ft::led

const char* ft::app::firmware_identity() {
    return "test";
}

// Only linked in with the reply encoding; no transport runs here.
ft::transport::internal::TransportBackend& ft::transport::internal::sdk_transport_backend() {
    std::abort();
}

namespace {

// The camera side of the main loop, one pass per millisecond. The transport's part is
// played by silent_after_ms: a camera in capture whose sensor delivers nothing is
// reported silent after 500 ms, one on trial that delivers is reported at once.
class Rig {
public:
    struct Event {
        std::uint32_t at_ms;
        ControlEvent  event;
        std::uint8_t  camera;
        std::uint8_t  value;
    };

    explicit Rig(bool boot = true) {
        for (SimulatedSensor& sensor : sensors) {
            sensor = SimulatedSensor {};
            sensor.reset();
        }
        mux_channels = 0U;
        if (boot) this->boot();
    }

    void boot() {
        const CaptureConfig defaults {};
        this->xclk.configure_khz((std::uint32_t) defaults.global.xclk_khz);
        this->cameras.initialize(defaults, this->xclk.xclk_hz());
        this->control.initialize(1U, 0U, defaults);
        this->now_ms = 2000U;
        this->drain_events();
        assert(!this->events.empty() && this->events[0].event == ControlEvent::BOOTED);
        this->events.erase(this->events.begin());
    }

    void run(std::uint32_t ms) {
        for (std::uint32_t step = 0U; step < ms; ++step) this->pass();
    }

    // Runs until the next event and returns it; fails when none comes within limit_ms.
    Event next_event(std::uint32_t limit_ms) {
        const std::size_t seen = this->events.size();
        for (std::uint32_t step = 0U; step < limit_ms && this->events.size() == seen; ++step) this->pass();
        assert(this->events.size() == seen + 1U);
        return this->events.back();
    }

    // NOLINTNEXTLINE(bugprone-easily-swappable-parameters): the order of the wire entry
    ControlReply set(Param param, std::uint8_t camera, std::int32_t value) {
        const std::uint32_t                raw = (std::uint32_t) value;
        const std::array<std::uint8_t, 8U> payload { 1U,
                                                     1U,
                                                     (std::uint8_t) param,
                                                     camera,
                                                     (std::uint8_t) raw,
                                                     (std::uint8_t) (raw >> 8U),
                                                     (std::uint8_t) (raw >> 16U),
                                                     (std::uint8_t) (raw >> 24U) };
        ControlReply                       reply;
        ConfigureProgress progress = this->control.configure(payload.data(), payload.size(), CaptureState::RUNNING, reply);
        while (progress == ConfigureProgress::PENDING) {
            this->pass();
            progress = this->control.poll_configure(reply);
        }
        return reply;
    }

    std::uint8_t out() const {
        return this->cameras.cameras_out(this->capturing);
    }

    ft::clock::XclkController xclk {};
    ft::led::IrLed            leds {};
    CameraService             cameras {};
    CaptureControl            control { this->cameras, this->xclk, this->leds };
    bool                      capturing = true;
    std::uint32_t             now_ms = 0U;
    std::vector<Event>        events {};
    unsigned                  peak_accesses = 0U; // most bus accesses in a window of STEP_MS

private:
    void pass() {
        ++this->now_ms;

        // The transport's report, for the cameras it does not mask.
        const std::uint8_t mask = this->out();
        for (std::size_t camera = 0U; camera < sensors.size(); ++camera) {
            const bool in_capture = this->capturing && (mask & (1U << camera)) == 0U;
            if (!in_capture || sensors[camera].delivers()) {
                if (in_capture && !this->cameras.usable(camera)) this->cameras.report_streaming(camera, this->now_ms);
                this->silent_ms[camera] = 0U;
            } else if (++this->silent_ms[camera] > 500U) {
                this->cameras.report_silent(camera, this->now_ms);
                this->silent_ms[camera] = 0U;
            }
        }

        const unsigned before = bus_accesses;
        this->cameras.poll(this->now_ms);
        this->control.supply_camera_parameters();
        this->window[this->now_ms % this->window.size()] = bus_accesses - before;
        this->control.poll_watchdog(this->now_ms);
        unsigned accesses = 0U;
        for (const unsigned count : this->window) accesses += count;
        if (accesses > this->peak_accesses) this->peak_accesses = accesses;

        this->drain_events();
    }

    void drain_events() {
        std::array<std::uint8_t, ft::transport::CONTROL_MAX_PAYLOAD> payload {};
        ControlType                                                  type = ControlType::LOG;
        std::uint16_t                                                bytes = 0U;
        while (this->control.next_unsolicited(type, payload.data(), bytes))
            if (type == ControlType::EVENT)
                this->events.push_back(Event { this->now_ms, (ControlEvent) payload[0], payload[1], payload[2] });
    }

    std::array<std::uint32_t, 3U>                silent_ms {};
    std::array<unsigned, CameraService::STEP_MS> window {};
};

bool is_event(const Rig::Event& event, ControlEvent kind, std::uint8_t camera, std::uint8_t value) {
    return event.event == kind && event.camera == camera && event.value == value;
}

constexpr std::uint8_t RECONNECTING = 1U;
constexpr std::uint8_t BACK = 0U;

// A cable that loses contact for a moment: the camera is set up again and is back
// within a few seconds, with the registers it had, and without a fault.
void test_short_loss() {
    const auto rig = std::make_unique<Rig>();
    for (std::size_t camera = 0U; camera < 3U; ++camera) assert(rig->cameras.status(camera) == OK_STATUS);
    const SimulatedSensor::Registers before = sensors[1].registers;
    rig->run(1000U);
    assert(rig->events.empty() && rig->out() == 0U);

    sensors[1].unplug();
    const std::uint32_t lost_ms = rig->now_ms;
    Rig::Event          event = rig->next_event(600U);
    assert(is_event(event, ControlEvent::CAMERA_RECONNECT, 1U, RECONNECTING));
    assert(rig->out() == 0x02U);

    // The first attempt finds no camera; the contact is back before the second.
    rig->run(300U);
    assert(rig->cameras.status(1U) == ft::transport::CAMERA_RECONNECTING);
    sensors[1].plugged = true;
    rig->peak_accesses = 0U;
    event = rig->next_event(4000U);
    assert(is_event(event, ControlEvent::CAMERA_RECONNECT, 1U, BACK));
    assert(event.at_ms - lost_ms < 4000U);
    assert(rig->cameras.status(1U) == OK_STATUS && rig->out() == 0U);
    for (std::size_t page = 0U; page < 2U; ++page)
        for (std::size_t reg = 0U; reg < 256U; ++reg)
            if (reg != 0xFEU) assert(sensors[1].registers[page][reg] == before[page][reg]);

    // The attempt left the bus and the main loop free for the others: one operation
    // of at most 6 transfers (channel, page, merge) per STEP_MS.
    assert(rig->peak_accesses <= 6U);
    assert(sensors[0].resets == 2U && sensors[2].resets == 2U); // the test's and the boot's
}

// An unplugged camera is faulted with NO_FRAMES after three attempts, is then tried
// every 10 s without further events, and is back once it is plugged in again.
void test_unplugged() {
    const auto rig = std::make_unique<Rig>();
    sensors[2].unplug();
    const std::uint32_t lost_ms = rig->now_ms;
    assert(is_event(rig->next_event(600U), ControlEvent::CAMERA_RECONNECT, 2U, RECONNECTING));
    const Rig::Event fault = rig->next_event(4000U);
    assert(is_event(fault, ControlEvent::CAMERA_FAULT, 2U, (std::uint8_t) CameraFault::NO_FRAMES));
    assert(fault.at_ms - lost_ms > 2000U && fault.at_ms - lost_ms < 3000U);
    assert(rig->cameras.status(2U)
           == (ft::transport::CAMERA_FAULT | ((unsigned) CameraFault::NO_FRAMES << ft::transport::CAMERA_FAULT_CODE_SHIFT)));

    rig->run(60000U);
    assert(rig->events.size() == 2U && rig->out() == 0x04U);

    sensors[2].plugged = true;
    const std::uint32_t plugged_ms = rig->now_ms;
    const Rig::Event    back = rig->next_event(13000U);
    assert(is_event(back, ControlEvent::CAMERA_RECONNECT, 2U, BACK));
    assert(back.at_ms - plugged_ms < 13000U);
    assert(rig->cameras.status(2U) == OK_STATUS && rig->cameras.fault(2U) == CameraFault::NONE);

    // A later loss gets three quick attempts again.
    rig->run(CameraService::STABLE_MS + 1U);
    sensors[2].unplug();
    assert(is_event(rig->next_event(600U), ControlEvent::CAMERA_RECONNECT, 2U, RECONNECTING));
    rig->run(1500U);
    assert(rig->cameras.fault(2U) == CameraFault::NONE);
}

// Every way an attempt can fail leads to the same fault: the sensor answers but sends
// nothing, it does not keep a setting, or it blocks the bus.
void test_failed_attempts() {
    for (unsigned way = 0U; way < 3U; ++way) {
        const auto rig = std::make_unique<Rig>();
        sensors[0].unplug();
        sensors[0].plugged = true;
        sensors[0].outputs = way != 0U;
        sensors[0].forgets = way == 1U;
        sensors[0].stuck = way == 2U;
        assert(is_event(rig->next_event(600U), ControlEvent::CAMERA_RECONNECT, 0U, RECONNECTING));
        assert(is_event(rig->next_event(12000U), ControlEvent::CAMERA_FAULT, 0U, (std::uint8_t) CameraFault::NO_FRAMES));
        assert(rig->out() == 0x01U);
        assert(rig->cameras.status(1U) == OK_STATUS && rig->cameras.status(2U) == OK_STATUS);
        assert((mux_channels & 0x01U) == 0U || way == 0U); // cut off from the bus after a bus error
    }
}

// A loose contact that comes back only for a moment each time ends in the fault
// instead of reconnecting for ever.
void test_loose_contact() {
    const auto rig = std::make_unique<Rig>();
    unsigned   returns = 0U;
    for (;;) {
        sensors[1].unplug();
        Rig::Event event = rig->next_event(600U);
        if (event.event == ControlEvent::CAMERA_FAULT) break;
        assert(is_event(event, ControlEvent::CAMERA_RECONNECT, 1U, RECONNECTING));
        sensors[1].plugged = true;
        event = rig->next_event(5000U);
        assert(is_event(event, ControlEvent::CAMERA_RECONNECT, 1U, BACK));
        ++returns;
        assert(returns <= CameraService::RECONNECT_ATTEMPTS);
        rig->run(1000U);
    }
    assert(returns == CameraService::RECONNECT_ATTEMPTS);
}

// A camera missing at boot is faulted at once and joins when it is plugged in.
void test_missing_at_boot() {
    const auto rig = std::make_unique<Rig>(false);
    sensors[0].plugged = false;
    rig->boot();
    assert(rig->events.size() == 1U);
    assert(is_event(rig->events[0], ControlEvent::CAMERA_FAULT, 0U, (std::uint8_t) CameraFault::NOT_FOUND));
    assert(rig->out() == 0x01U);
    rig->run(25000U);
    assert(rig->events.size() == 1U);
    sensors[0].plugged = true;
    assert(is_event(rig->next_event(13000U), ControlEvent::CAMERA_RECONNECT, 0U, BACK));
    assert(rig->out() == 0U);
}

// While capture is stopped a camera is set up but stays out, so that it cannot hold
// up the next start; it joins as soon as capture runs.
void test_stopped_capture() {
    const auto rig = std::make_unique<Rig>();
    sensors[1].unplug();
    rig->next_event(600U);
    sensors[1].plugged = true;
    rig->capturing = false;
    rig->run(5000U);
    assert(sensors[1].delivers());
    assert(rig->cameras.cameras_out(false) == 0x02U && rig->cameras.cameras_out(true) == 0U);
    assert(rig->events.size() == 1U);
    rig->capturing = true;
    assert(is_event(rig->next_event(10U), ControlEvent::CAMERA_RECONNECT, 1U, BACK));
}

// Settings changed at any moment of a reconnection are in effect afterwards, and the
// request succeeds although the camera is away.
void test_settings_meanwhile() {
    for (std::uint32_t moment = 0U; moment < 3000U; moment += 130U) {
        const auto rig = std::make_unique<Rig>();
        sensors[1].unplug();
        rig->next_event(600U);
        sensors[1].plugged = true;
        rig->run(moment);
        assert(rig->set(Param::GAIN, 1U, 40).type == ControlType::ACK);
        assert(rig->set(Param::ROI_X, 1U, 60).type == ControlType::ACK);
        rig->run(4000U);
        assert(rig->cameras.status(1U) == OK_STATUS);
        assert(sensors[1].registers[0][0x50] == 40U && sensors[1].registers[0][0x48] == 60U);
    }
}

// A failed register write fails the request that made it, and the camera is set up
// again by itself, with the new value.
void test_failed_write() {
    const auto rig = std::make_unique<Rig>();
    sensors[2].stuck = true;
    const ControlReply reply = rig->set(Param::GAIN, 2U, 30);
    assert(reply.type == ControlType::NACK && reply.payload[1] == (std::uint8_t) ft::transport::ControlReason::FAILED);
    assert(is_event(rig->events.back(), ControlEvent::CAMERA_RECONNECT, 2U, RECONNECTING));
    sensors[2].stuck = false;
    assert(is_event(rig->next_event(5000U), ControlEvent::CAMERA_RECONNECT, 2U, BACK));
    assert(sensors[2].registers[0][0x50] == 30U);
}

// All three cameras at once: each is set up in turn.
void test_all_cameras() {
    const auto rig = std::make_unique<Rig>();
    for (SimulatedSensor& sensor : sensors) sensor.unplug();
    rig->run(600U);
    assert(rig->events.size() == 3U && rig->out() == ft::transport::ALL_CAMERAS);
    for (SimulatedSensor& sensor : sensors) sensor.plugged = true;
    rig->run(9000U);
    assert(rig->events.size() == 6U && rig->out() == 0U);
}

// Raw reads would change the page a setup relies on, so they are refused during one.
void test_raw_read_during_setup() {
    const auto rig = std::make_unique<Rig>();
    sensors[0].unplug();
    rig->next_event(600U);
    sensors[0].plugged = true;
    rig->run(1200U);
    std::uint8_t value = 0U;
    assert(rig->cameras.read_register(0U, 1U, 0x54U, value) != SccbStatus::OK);
    assert(rig->cameras.read_register(1U, 1U, 0x54U, value) == SccbStatus::OK);
    assert(is_event(rig->next_event(3000U), ControlEvent::CAMERA_RECONNECT, 0U, BACK));
}

} // namespace

int main() {
    test_short_loss();
    test_unplugged();
    test_failed_attempts();
    test_loose_contact();
    test_missing_at_boot();
    test_stopped_capture();
    test_settings_meanwhile();
    test_failed_write();
    test_all_cameras();
    test_raw_read_during_setup();
    return 0;
}
