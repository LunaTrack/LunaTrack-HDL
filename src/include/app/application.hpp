#pragma once

#include <cstdint>

#include "app/capture_control.hpp"
#include "camera/camera_service.hpp"
#include "clock/xclk_controller.hpp"
#include "led/ir_led.hpp"
#include "transport/transport_service.hpp"

namespace ft::app {

// Top-level application object. It owns the board services (camera XCLK, IR LEDs,
// cameras, transport) and the control handler, and drives them from run(), which
// main() calls once.
class Application {
public:
    // Board setup, camera bring-up, then the main loop. Does not return; a failed
    // XCLK configuration halts the device through the assertion handler.
    int run();

private:
    // Connects the cameras with the transport: reports to the camera service which
    // cameras went silent and which deliver again, and leaves out of capture those
    // that are not usable, so the others still run.
    void follow_cameras();

    clock::XclkController       xclk_controller {};
    led::IrLed                  ir_led {};
    camera::CameraService       camera_service {};
    transport::TransportService transport_service {};
    CaptureControl              capture_control { this->camera_service, this->xclk_controller, this->ir_led };
};

} // namespace ft::app
