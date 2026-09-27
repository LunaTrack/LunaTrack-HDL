#ifndef FACIAL_V2_TRANSPORT_H
#define FACIAL_V2_TRANSPORT_H

#include <stdbool.h>
#include <stdint.h>

#include "transport_protocol.h"

/*
 * GPIO4 carries the three FPGA chunk-completion toggles. GPIO9 carries the
 * three frame-end toggles and cam_stabilized; GPIO4_7 remains reserved for
 * FlashSPI1 SCK. The physical SPI1/UART1/READY package map is enabled for the
 * current board.ve configuration.
 */
#ifndef TRANSPORT_C5_BOARD_PINMAP_READY
#define TRANSPORT_C5_BOARD_PINMAP_READY 1
#endif

typedef struct {
    uint32_t records_sent;
    uint32_t spi_errors;
    uint32_t ready_low_polls;
    uint32_t source_overruns;
    uint32_t control_crc_errors;
    uint32_t control_format_errors;
    uint32_t pending_chunks[CAMERA_TRANSPORT_STREAM_COUNT];
    uint32_t next_sequence[CAMERA_TRANSPORT_STREAM_COUNT];
    uint16_t capture_epoch;
    bool capture_active;
    bool pinmap_ready;
} transport_status_t;

void Transport_Init(void);
void Transport_Poll(void);
const transport_status_t *Transport_GetStatus(void);

bool C5_ReadyIsAsserted(void);

#endif
