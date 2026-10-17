#pragma once

#include "clock/xclk_controller.hpp"
#include "transport/transport_service.hpp"

namespace ft::app {

// Top-level application object. It owns the board services (camera XCLK and the
// transport service) and drives them from run(), which main() calls once.
class Application {
public:
    // Board setup, camera XCLK configuration, then the default application path.
    // Returns 0 when that path finishes. A failed XCLK configuration halts the
    // device through the assertion handler instead of returning.
    int run();

private:
    // Owns the camera clock (CLKOUT4 to the dvp0_xclk pin).
    clock::XclkController xclk_controller {};

    // Constructed here, but not started on the default application path.
    transport::TransportService transport_service {};
};

} // namespace ft::app
