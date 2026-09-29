#include "app/application.hpp"

#include <board.h>

#include "assertions/assertion_handler.hpp"

namespace ft::app {

int Application::run() {
    board_init();

    const clock::XclkStatus xclk_status = xclk_controller_.configure(20U);
    ASSERT_MSG(
        xclk_status == clock::XclkStatus::OK,
        "failed to configure camera XCLK"
    );

    /* Transport remains deliberately disabled on the default application path. */
    return 0;
}

}  // namespace ft::app
