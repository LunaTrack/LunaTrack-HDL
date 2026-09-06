#include <board.h>

#include "ag32_transport.h"

#define AG32_CAMERA_SRAM_BASE       0x20010000u
#define AG32_CAMERA_CHUNK_COUNT     15u
#define AG32_CAMERA_REGION_BYTES    \
    (AG32_CAMERA_CHUNK_COUNT * CAMERA_TRANSPORT_CHUNK_BYTES)
#define AG32_SPI_DMA_CHANNEL         DMAC_CHANNEL0

#define AG32_CAMBUF_INTERRUPT_MASK  (GPIO_BIT1 | GPIO_BIT2 | GPIO_BIT3)
#define AG32_FRAME_END_MASK         (GPIO_BIT0 | GPIO_BIT1 | GPIO_BIT2)
#define AG32_C5_READY_MASK          GPIO_BIT0
#define AG32_CONTROL_ENCODED_MAX     72u
#define AG32_CONTROL_DECODED_MAX     \
    (CAMERA_CONTROL_MIN_DECODED_BYTES + CAMERA_CONTROL_MAX_PAYLOAD)

typedef struct {
    uint8_t encoded[AG32_CONTROL_ENCODED_MAX];
    uint8_t encoded_bytes;
} ag32_control_rx_t;

static ag32_transport_status_t g_status;
static uint8_t g_irq_level;
static uint8_t g_frame_end_level;
static uint8_t g_next_chunk[CAMERA_TRANSPORT_STREAM_COUNT];
static uint8_t g_frame_id[CAMERA_TRANSPORT_STREAM_COUNT];
static bool g_frame_end_pending[CAMERA_TRANSPORT_STREAM_COUNT];
static bool g_capture_start_pending[CAMERA_TRANSPORT_STREAM_COUNT];
static uint8_t g_rr_stream;
static ag32_control_rx_t g_control_rx;
static uint8_t g_last_control_type;
static uint16_t g_last_control_transaction;
static camera_control_type_t g_last_reply_type;
static uint8_t g_last_reply[8];
static uint16_t g_last_reply_bytes;

bool AG32_C5_ReadyIsAsserted(void)
{
    return (GPIO_GetValue(GPIO3, AG32_C5_READY_MASK) & AG32_C5_READY_MASK) != 0u;
}

static uint32_t ag32_read_le32(const uint8_t *src)
{
    return camera_transport_read_le32(src);
}

static const uint8_t *ag32_chunk_address(uint8_t stream, uint8_t chunk)
{
    return (const uint8_t *)(AG32_CAMERA_SRAM_BASE +
                             (uint32_t)stream * AG32_CAMERA_REGION_BYTES +
                             (uint32_t)chunk * CAMERA_TRANSPORT_CHUNK_BYTES);
}

static void ag32_sample_gpio_toggles(void)
{
    uint8_t levels = GPIO_GetValue(GPIO4, AG32_CAMBUF_INTERRUPT_MASK) &
                     AG32_CAMBUF_INTERRUPT_MASK;
    uint8_t changed = levels ^ g_irq_level;

    g_irq_level = levels;
    for (uint8_t stream = 0; stream < CAMERA_TRANSPORT_STREAM_COUNT; ++stream) {
        uint8_t bit = (uint8_t)(GPIO_BIT1 << stream);
        if ((changed & bit) == 0u) {
            continue;
        }
        if (!g_status.capture_active) {
            continue;
        }
        if (g_status.pending_chunks[stream] >= AG32_CAMERA_CHUNK_COUNT) {
            ++g_status.source_overruns;
            g_status.capture_active = false;
        } else {
            ++g_status.pending_chunks[stream];
        }
    }

    /* frame_endN is a toggle, not a pulse.  Latch a change until the next
     * chunk is transmitted, so a normal polling pass cannot lose the event. */
    {
        uint8_t frame_end_levels = GPIO_GetValue(GPIO9, AG32_FRAME_END_MASK) &
                                   AG32_FRAME_END_MASK;
        uint8_t changed_frame_end = frame_end_levels ^ g_frame_end_level;
        g_frame_end_level = frame_end_levels;
        for (uint8_t stream = 0; stream < CAMERA_TRANSPORT_STREAM_COUNT; ++stream) {
            if ((changed_frame_end & (uint8_t)(GPIO_BIT0 << stream)) != 0u) {
                g_frame_end_pending[stream] = true;
            }
        }
    }
}

/* Keep this ISR short: capture the GPIO state and defer SPI/DMA work to the
 * foreground transport loop. */
void GPIO4_isr(void)
{
    uint8_t active = (uint8_t)GPIO_GetMaskedIntStatus(GPIO4) &
                     AG32_CAMBUF_INTERRUPT_MASK;
    GPIO_ClearInt(GPIO4, active);
    ag32_sample_gpio_toggles();
}

void GPIO9_isr(void)
{
    uint8_t active = (uint8_t)GPIO_GetMaskedIntStatus(GPIO9) &
                     AG32_FRAME_END_MASK;
    GPIO_ClearInt(GPIO9, active);
    ag32_sample_gpio_toggles();
}

static bool ag32_send_chunk(uint8_t stream, const uint8_t *payload)
{
    camera_transport_header_t header;
    const uint8_t *header_bytes = (const uint8_t *)&header;

    camera_transport_build_header(&header, stream, g_status.capture_epoch, 0u,
                                  g_status.next_sequence[stream], g_frame_id[stream],
                                  (uint8_t)((g_frame_end_pending[stream] ?
                                             CAMERA_CHUNK_FLAG_FRAME_END : 0u) |
                                            (g_capture_start_pending[stream] ?
                                             CAMERA_CHUNK_FLAG_CAPTURE_START : 0u)),
                                  payload,
                                  CAMERA_TRANSPORT_CHUNK_BYTES);

    /*
     * Wrdma: 1-byte single-line command, required 1-byte QIO address, then
     * five QIO header phases and a final QIO DMA payload phase.  The SDK
     * documents that DMA is supported only for the final phase.
     */
    SPI_SetPhaseCtrl(SPI1, SPI_PHASE_0, SPI_PHASE_ACTION_TX,
                     SPI_PHASE_MODE_SINGLE, 1u);
    SPI_SetPhaseData(SPI1, SPI_PHASE_0, CAMERA_TRANSPORT_SPI_WRDMA_CMD);
    SPI_SetPhaseCtrl(SPI1, SPI_PHASE_1, SPI_PHASE_ACTION_TX,
                     SPI_PHASE_MODE_QUAD, 1u);
    SPI_SetPhaseData(SPI1, SPI_PHASE_1, 0u);
    for (uint8_t phase = SPI_PHASE_2; phase <= SPI_PHASE_6; ++phase) {
        SPI_SetPhaseCtrl(SPI1, (SPI_PhaseNumberTypeDef)phase,
                         SPI_PHASE_ACTION_TX, SPI_PHASE_MODE_QUAD, 4u);
        SPI_SetPhaseData(SPI1, (SPI_PhaseNumberTypeDef)phase,
                         ag32_read_le32(header_bytes + (phase - SPI_PHASE_2) * 4u));
    }
    SPI_SetPhaseCtrl(SPI1, SPI_PHASE_7, SPI_PHASE_ACTION_TX,
                     SPI_PHASE_MODE_QUAD, CAMERA_TRANSPORT_CHUNK_BYTES);

    DMAC_Config(AG32_SPI_DMA_CHANNEL, (uint32_t)payload,
                (uint32_t)&SPI1->PHASE_DATA[SPI_PHASE_7],
                DMAC_ADDR_INCR_ON, DMAC_ADDR_INCR_OFF,
                DMAC_WIDTH_32_BIT, DMAC_WIDTH_32_BIT,
                DMAC_BURST_1, DMAC_BURST_1, 0,
                DMAC_MEM_TO_PERIPHERAL_PERIPHERAL_CTRL,
                0, SPI_TX_DMA_REQ(SPI1));
    SPI_Start(SPI1, SPI_CTRL_PHASE_CNT8, SPI_CTRL_DMA_ON, SPI_INTERRUPT_OFF);
    SPI_WaitForDone(SPI1);
    bool transfer_error = SPI_IsError(SPI1);
    DMAC_HaltChannel(AG32_SPI_DMA_CHANNEL);

    /* WR_DONE closes ESP-IDF's Wrdma segment even after a reported failure. */
    SPI_FLASH_SingleCmd(SPI1, CAMERA_TRANSPORT_SPI_WRDONE_CMD);
    if (transfer_error || SPI_IsError(SPI1)) {
        ++g_status.spi_errors;
        return false;
    }

    ++g_status.next_sequence[stream];
    ++g_status.records_sent;
    if (g_frame_end_pending[stream]) {
        ++g_frame_id[stream];
        g_frame_end_pending[stream] = false;
    }
    g_capture_start_pending[stream] = false;
    return true;
}

static void ag32_begin_new_epoch(void)
{
    ++g_status.capture_epoch;
    if (g_status.capture_epoch == 0u) {
        ++g_status.capture_epoch;
    }
    for (uint8_t stream = 0; stream < CAMERA_TRANSPORT_STREAM_COUNT; ++stream) {
        g_status.next_sequence[stream] = 0u;
        g_status.pending_chunks[stream] = 0u;
        g_next_chunk[stream] = 0u;
        g_frame_id[stream] = 0u;
        g_frame_end_pending[stream] = false;
        g_capture_start_pending[stream] = true;
    }
    g_irq_level = GPIO_GetValue(GPIO4, AG32_CAMBUF_INTERRUPT_MASK) &
                  AG32_CAMBUF_INTERRUPT_MASK;
    g_frame_end_level = GPIO_GetValue(GPIO9, AG32_FRAME_END_MASK) &
                        AG32_FRAME_END_MASK;
    g_rr_stream = 0u;
    g_status.capture_active = true;
}

static size_t ag32_cobs_decode(const uint8_t *encoded, size_t encoded_bytes,
                               uint8_t *decoded, size_t decoded_capacity)
{
    size_t read = 0u;
    size_t write = 0u;

    while (read < encoded_bytes) {
        uint8_t code = encoded[read++];
        if (code == 0u || (size_t)(code - 1u) > encoded_bytes - read) {
            return 0u;
        }
        if (write + (size_t)(code - 1u) > decoded_capacity) {
            return 0u;
        }
        for (uint8_t copy = 1u; copy < code; ++copy) {
            decoded[write++] = encoded[read++];
        }
        if (code != 0xFFu && read < encoded_bytes) {
            if (write == decoded_capacity) {
                return 0u;
            }
            decoded[write++] = 0u;
        }
    }
    return write;
}

static size_t ag32_cobs_encode(const uint8_t *decoded, size_t decoded_bytes,
                               uint8_t *encoded, size_t encoded_capacity)
{
    size_t code_index = 0u;
    size_t write = 1u;
    uint8_t code = 1u;

    if (encoded_capacity == 0u) {
        return 0u;
    }
    for (size_t read = 0u; read < decoded_bytes; ++read) {
        if (decoded[read] == 0u) {
            if (code_index >= encoded_capacity || write >= encoded_capacity) {
                return 0u;
            }
            encoded[code_index] = code;
            code_index = write++;
            code = 1u;
        } else {
            if (write >= encoded_capacity) {
                return 0u;
            }
            encoded[write++] = decoded[read];
            if (++code == 0xFFu) {
                if (code_index >= encoded_capacity || write >= encoded_capacity) {
                    return 0u;
                }
                encoded[code_index] = code;
                code_index = write++;
                code = 1u;
            }
        }
    }
    if (code_index >= encoded_capacity) {
        return 0u;
    }
    encoded[code_index] = code;
    return write;
}

static void ag32_send_control_reply(camera_control_type_t type, uint16_t transaction,
                                    const uint8_t *payload, uint16_t payload_bytes)
{
    uint8_t decoded[AG32_CONTROL_DECODED_MAX];
    uint8_t encoded[AG32_CONTROL_ENCODED_MAX];
    size_t decoded_bytes = CAMERA_CONTROL_MIN_DECODED_BYTES + payload_bytes;
    size_t encoded_bytes;
    uint16_t crc;

    if (payload_bytes > CAMERA_CONTROL_MAX_PAYLOAD) {
        return;
    }
    decoded[0] = CAMERA_CONTROL_VERSION;
    decoded[1] = (uint8_t)type;
    camera_transport_write_le16(decoded + 2, transaction);
    camera_transport_write_le16(decoded + 4, payload_bytes);
    if (payload_bytes != 0u) {
        memcpy(decoded + 6, payload, payload_bytes);
    }
    crc = camera_transport_crc16_ccitt(decoded, 6u + payload_bytes);
    camera_transport_write_le16(decoded + 6u + payload_bytes, crc);
    encoded_bytes = ag32_cobs_encode(decoded, decoded_bytes, encoded, sizeof(encoded));
    if (encoded_bytes != 0u) {
        UART_Send(UART1, encoded, (unsigned int)encoded_bytes);
        UART_SendCh(UART1, 0u);
    }
}

static bool ag32_is_duplicate_control(uint8_t type, uint16_t transaction)
{
    return type == g_last_control_type && transaction == g_last_control_transaction;
}

static void ag32_remember_control_reply(uint8_t request_type, uint16_t transaction,
                                        camera_control_type_t reply_type,
                                        const uint8_t *payload, uint16_t payload_bytes)
{
    g_last_control_type = request_type;
    g_last_control_transaction = transaction;
    g_last_reply_type = reply_type;
    g_last_reply_bytes = payload_bytes;
    if (payload_bytes != 0u) {
        memcpy(g_last_reply, payload, payload_bytes);
    }
}

static void ag32_handle_control_message(const uint8_t *frame, size_t frame_bytes)
{
    uint16_t transaction;
    uint16_t payload_bytes;
    uint16_t expected_crc;
    uint8_t reply[8];

    if (frame_bytes < CAMERA_CONTROL_MIN_DECODED_BYTES ||
        frame[0] != CAMERA_CONTROL_VERSION) {
        ++g_status.control_format_errors;
        return;
    }
    payload_bytes = camera_transport_read_le16(frame + 4);
    if (payload_bytes > CAMERA_CONTROL_MAX_PAYLOAD ||
        frame_bytes != CAMERA_CONTROL_MIN_DECODED_BYTES + payload_bytes) {
        ++g_status.control_format_errors;
        return;
    }
    expected_crc = camera_transport_read_le16(frame + 6u + payload_bytes);
    if (expected_crc != camera_transport_crc16_ccitt(frame, 6u + payload_bytes)) {
        ++g_status.control_crc_errors;
        return;
    }

    transaction = camera_transport_read_le16(frame + 2);
    if (ag32_is_duplicate_control(frame[1], transaction)) {
        ag32_send_control_reply(g_last_reply_type, transaction, g_last_reply,
                                g_last_reply_bytes);
        return;
    }
    switch ((camera_control_type_t)frame[1]) {
    case CAMERA_CONTROL_HELLO:
    case CAMERA_CONTROL_STATUS:
        camera_transport_write_le16(reply + 0, g_status.capture_epoch);
        camera_transport_write_le32(reply + 2, g_status.records_sent);
        reply[6] = g_status.capture_active ? 1u : 0u;
        reply[7] = g_status.pinmap_ready ? 1u : 0u;
        ag32_send_control_reply(CAMERA_CONTROL_ACK, transaction, reply, sizeof(reply));
        break;
    case CAMERA_CONTROL_CONFIGURE_CAPTURE:
        /* Camera geometry remains owned by the existing FPGA image. */
        ag32_send_control_reply(CAMERA_CONTROL_ACK, transaction, NULL, 0u);
        ag32_remember_control_reply(frame[1], transaction, CAMERA_CONTROL_ACK, NULL, 0u);
        break;
    case CAMERA_CONTROL_START_CAPTURE:
    case CAMERA_CONTROL_RESTART_CAPTURE:
        ag32_begin_new_epoch();
        camera_transport_write_le16(reply, g_status.capture_epoch);
        ag32_send_control_reply(CAMERA_CONTROL_EPOCH_STARTED, transaction, reply, 2u);
        ag32_remember_control_reply(frame[1], transaction,
                                    CAMERA_CONTROL_EPOCH_STARTED, reply, 2u);
        break;
    case CAMERA_CONTROL_STOP_CAPTURE:
        g_status.capture_active = false;
        ag32_send_control_reply(CAMERA_CONTROL_ACK, transaction, NULL, 0u);
        ag32_remember_control_reply(frame[1], transaction, CAMERA_CONTROL_ACK, NULL, 0u);
        break;
    default:
        ag32_send_control_reply(CAMERA_CONTROL_NACK, transaction, NULL, 0u);
        break;
    }
}

static void ag32_poll_control_uart(void)
{
    uint8_t byte;
    uint8_t decoded[AG32_CONTROL_DECODED_MAX];
    size_t decoded_bytes;

    while (UART_ReceiveCh(UART1, &byte, 0u) != 0u) {
        if (byte == 0u) {
            if (g_control_rx.encoded_bytes != 0u) {
                decoded_bytes = ag32_cobs_decode(g_control_rx.encoded,
                                                  g_control_rx.encoded_bytes,
                                                  decoded, sizeof(decoded));
                if (decoded_bytes == 0u) {
                    ++g_status.control_format_errors;
                } else {
                    ag32_handle_control_message(decoded, decoded_bytes);
                }
            }
            g_control_rx.encoded_bytes = 0u;
        } else if (g_control_rx.encoded_bytes < sizeof(g_control_rx.encoded)) {
            g_control_rx.encoded[g_control_rx.encoded_bytes++] = byte;
        } else {
            ++g_status.control_format_errors;
            g_control_rx.encoded_bytes = 0u;
        }
    }
}

void AG32_Transport_Init(void)
{
    memset(&g_status, 0, sizeof(g_status));
    memset(g_next_chunk, 0, sizeof(g_next_chunk));
    memset(g_frame_id, 0, sizeof(g_frame_id));
    memset(g_frame_end_pending, 0, sizeof(g_frame_end_pending));
    memset(g_capture_start_pending, 0, sizeof(g_capture_start_pending));
    memset(&g_control_rx, 0, sizeof(g_control_rx));
    g_last_control_type = 0xFFu;

    SYS_EnableAPBClock(APB_MASK_GPIO3);
    SYS_EnableAPBClock(APB_MASK_GPIO4);
    SYS_EnableAPBClock(APB_MASK_GPIO9);
    GPIO_SetInput(GPIO3, AG32_C5_READY_MASK);
    GPIO_IntConfig(GPIO4, AG32_CAMBUF_INTERRUPT_MASK, GPIO_INTMODE_BOTHEDGE);
    GPIO_ClearInt(GPIO4, AG32_CAMBUF_INTERRUPT_MASK);
    GPIO_EnableInt(GPIO4, AG32_CAMBUF_INTERRUPT_MASK);
    GPIO_IntConfig(GPIO9, AG32_FRAME_END_MASK, GPIO_INTMODE_BOTHEDGE);
    GPIO_ClearInt(GPIO9, AG32_FRAME_END_MASK);
    GPIO_EnableInt(GPIO9, AG32_FRAME_END_MASK);
    INT_EnableIRQ(GPIO4_IRQn, 1u);
    INT_EnableIRQ(GPIO9_IRQn, 1u);
    INT_EnableIntGlobal();
    g_irq_level = GPIO_GetValue(GPIO4, AG32_CAMBUF_INTERRUPT_MASK) &
                  AG32_CAMBUF_INTERRUPT_MASK;
    g_frame_end_level = GPIO_GetValue(GPIO9, AG32_FRAME_END_MASK) &
                        AG32_FRAME_END_MASK;
    g_status.pinmap_ready = AG32_C5_BOARD_PINMAP_READY != 0;

    if (g_status.pinmap_ready) {
        /* Requires the validated SPI1/QIO/UART1 mapping in board.ve. */
        PERIPHERAL_ENABLE_ALL(SPI, 1);
        PERIPHERAL_ENABLE(UART, 1);
        PERIPHERAL_ENABLE(DMAC, 0);
        SPI_Init(SPI1, SPI_CTRL_SCLK_DIV8);
        UART_Init(UART1, UART_BAUDRATE_921600, UART_LCR_DATABITS_8,
                  UART_LCR_STOPBITS_1, UART_LCR_PARITY_NONE, UART_LCR_FIFO_16);
    }
}

void AG32_Transport_Poll(void)
{
    uint8_t stream;
    const uint8_t *payload;

    ag32_sample_gpio_toggles();
    if (!g_status.pinmap_ready) {
        return;
    }
    ag32_poll_control_uart();
    if (!g_status.capture_active) {
        return;
    }
    if (!AG32_C5_ReadyIsAsserted()) {
        ++g_status.ready_low_polls;
        return;
    }
    for (uint8_t attempts = 0u; attempts < CAMERA_TRANSPORT_STREAM_COUNT; ++attempts) {
        stream = (uint8_t)((g_rr_stream + attempts) % CAMERA_TRANSPORT_STREAM_COUNT);
        if (g_status.pending_chunks[stream] != 0u) {
            payload = ag32_chunk_address(stream, g_next_chunk[stream]);
            if (ag32_send_chunk(stream, payload)) {
                --g_status.pending_chunks[stream];
                g_next_chunk[stream] = (uint8_t)((g_next_chunk[stream] + 1u) %
                                                  AG32_CAMERA_CHUNK_COUNT);
                g_rr_stream = (uint8_t)((stream + 1u) % CAMERA_TRANSPORT_STREAM_COUNT);
            }
            return;
        }
    }
}

const ag32_transport_status_t *AG32_Transport_GetStatus(void)
{
    return &g_status;
}
