#include "app/application.hpp"

#include <board.h>

#include "assertions/assertion_handler.hpp"

namespace ft::app {

int Application::run() {
    // Bring up the board clocks and pins before any peripheral is configured.
    board_init();

    // The cameras need a 20 MHz XCLK. Without it they cannot run, so a failure is fatal.
    const clock::XclkStatus xclk_status = xclk_controller.configure(20U);
    ASSERT_MSG(xclk_status == clock::XclkStatus::OK, "failed to configure camera XCLK");

    // Transport remains deliberately disabled on the default application path:
    // the C5 and PC sides still speak record v1.
    return 0;
}

} // namespace ft::app
