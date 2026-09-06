#ifndef FACIAL_V2_AG32_TRANSPORT_H
#define FACIAL_V2_AG32_TRANSPORT_H

#include <stdbool.h>
#include <stdint.h>

#include "transport_protocol.h"

/*
 * GPIO4 carries the three FPGA chunk-completion toggles. GPIO9 carries the
 * three frame-end toggles and cam_stabilized; GPIO4_7 remains reserved for
 * FlashSPI1 SCK. The physical SPI1/UART1/READY package map is enabled for the
 * current board.ve configuration.
 */
#ifndef AG32_C5_BOARD_PINMAP_READY
#define AG32_C5_BOARD_PINMAP_READY 1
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
} ag32_transport_status_t;

void AG32_Transport_Init(void);
void AG32_Transport_Poll(void);
const ag32_transport_status_t *AG32_Transport_GetStatus(void);

bool AG32_C5_ReadyIsAsserted(void);

#endif
