#include <board.h>

#include "assertions.h"
#include "xclk.h"
#include "ag32_transport.h"

int main(void) {
    board_init();

    xclk_status_t xclk_status = set_xclk(20);
    ASSERT_MSG(xclk_status == XCLK_STATUS_OK, "failed to configure camera XCLK");

    // Transport_Init();
    // printf("facial_v2 AG32 transport: SPI1 QIO %s\n",
    //        Transport_GetStatus()->pinmap_ready ? "enabled" : "awaiting pin map");

    // while (1) {
    //     Transport_Poll();
    // }
}
