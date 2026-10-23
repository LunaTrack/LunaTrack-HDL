// s3-dbg-tool: bench helper for the facial_v2 board bring-up.
//
// Current function: USB-to-UART bridge that follows the host's line coding,
// including parity. The AG32 ROM UART bootloader needs 8E1, which the CMSIS-DAP
// probe's serial port may not honour.
//
// The native (OTG) USB port enumerates as two CDC-ACM ports:
//   CDC 0 (first COM port):  the bridge to UART1, for the flash loader or a terminal.
//   CDC 1 (second COM port): diagnostics, once a second: byte counts, UART error
//                            counts, RX pin level and the last bytes in each direction.
//
// Wiring (3.3 V logic, common GND):
//   S3 GPIO17 (UART1 TX) -> J1 pin 6 (AG32 UART0 RX, package pin 69)
//   S3 GPIO18 (UART1 RX) <- J1 pin 4 (AG32 UART0 TX, package pin 68)
//   S3 GND               -- J1 pin 7 or 8

#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>

#include "driver/gpio.h"
#include "driver/uart.h"
#include "esp_log.h"
#include "freertos/FreeRTOS.h"
#include "freertos/queue.h"
#include "freertos/task.h"
#include "tinyusb.h"
#include "tinyusb_cdc_acm.h"
#include "tinyusb_default_config.h"

#define BRIDGE_UART      UART_NUM_1
#define BRIDGE_TX_GPIO   17
#define BRIDGE_RX_GPIO   18
#define BRIDGE_BAUD      115200
#define BRIDGE_UART_BUF  4096
#define BRIDGE_CHUNK     256

#define BRIDGE_CDC       TINYUSB_CDC_ACM_0
#define DIAG_CDC         TINYUSB_CDC_ACM_1

// Number of most recent bytes kept per direction for the diagnostic hex dump.
#define TRACE_LEN        16

static const char *TAG = "s3-dbg-tool";

// Last bytes seen in one direction, oldest first once full.
typedef struct {
    uint8_t  bytes[TRACE_LEN];
    uint32_t total;
} byte_trace_t;

static byte_trace_t usb_to_uart;
static byte_trace_t uart_to_usb;

static volatile uint32_t parity_errors;
static volatile uint32_t frame_errors;
static volatile uint32_t fifo_overflows;

static QueueHandle_t uart_events;

static void trace_add(byte_trace_t *trace, const uint8_t *data, size_t len) {
    for (size_t i = 0; i < len; i++) {
        trace->bytes[trace->total % TRACE_LEN] = data[i];
        trace->total++;
    }
}

// Formats the last bytes of a trace as hex, oldest first.
static void trace_format(const byte_trace_t *trace, char *out, size_t out_size) {
    const uint32_t count = trace->total < TRACE_LEN ? trace->total : TRACE_LEN;
    const uint32_t first = trace->total - count;

    size_t used = 0;
    out[0] = '\0';

    for (uint32_t i = 0; i < count && used + 4 < out_size; i++) {
        used += (size_t) snprintf(out + used, out_size - used, "%02X ", trace->bytes[(first + i) % TRACE_LEN]);
    }
}

// Writes one line to the diagnostic port. Output is dropped while no terminal
// has that port open, so it never blocks the bridge.
static void diag_printf(const char *format, ...) {
    char    line[192];
    va_list args;

    va_start(args, format);
    const int len = vsnprintf(line, sizeof(line), format, args);
    va_end(args);

    if (len <= 0) return;

    tinyusb_cdcacm_write_queue(DIAG_CDC, (const uint8_t *) line, (size_t) len < sizeof(line) ? (size_t) len : sizeof(line) - 1);
    tinyusb_cdcacm_write_flush(DIAG_CDC, 0);
}

// USB -> UART. Called by the TinyUSB task when the host sends data. Drain
// everything buffered: the callback does not fire again for bytes left behind,
// and a stranded tail stalls the loader mid-block (its write blocks exceed 256 B).
static void on_cdc_rx(int itf, cdcacm_event_t *event) {
    (void) event;

    uint8_t buf[BRIDGE_CHUNK];
    size_t  len = 0;

    while (tinyusb_cdcacm_read(itf, buf, sizeof(buf), &len) == ESP_OK && len > 0) {
        uart_write_bytes(BRIDGE_UART, buf, len);
        trace_add(&usb_to_uart, buf, len);
    }
}

// Input on the diagnostic port is ignored; it still has to be drained.
static void on_diag_rx(int itf, cdcacm_event_t *event) {
    (void) event;

    uint8_t buf[64];
    size_t  len = 0;

    tinyusb_cdcacm_read(itf, buf, sizeof(buf), &len);
}

// Apply the host's baud rate, parity, data bits and stop bits to the UART.
static void on_line_coding(int itf, cdcacm_event_t *event) {
    (void) itf;

    const cdc_line_coding_t *coding = event->line_coding_changed_data.p_line_coding;

    uart_parity_t parity = UART_PARITY_DISABLE;
    if (coding->parity == 1) parity = UART_PARITY_ODD;
    if (coding->parity == 2) parity = UART_PARITY_EVEN;

    uart_word_length_t data_bits = UART_DATA_8_BITS;
    if (coding->data_bits == 5) data_bits = UART_DATA_5_BITS;
    if (coding->data_bits == 6) data_bits = UART_DATA_6_BITS;
    if (coding->data_bits == 7) data_bits = UART_DATA_7_BITS;

    uart_stop_bits_t stop_bits = UART_STOP_BITS_1;
    if (coding->stop_bits == 1) stop_bits = UART_STOP_BITS_1_5;
    if (coding->stop_bits == 2) stop_bits = UART_STOP_BITS_2;

    uart_set_baudrate(BRIDGE_UART, coding->bit_rate);
    uart_set_parity(BRIDGE_UART, parity);
    uart_set_word_length(BRIDGE_UART, data_bits);
    uart_set_stop_bits(BRIDGE_UART, stop_bits);

    static const char *PARITY_NAMES = "NOEMS";
    const char         parity_name = coding->parity < 5 ? PARITY_NAMES[coding->parity] : '?';
    const char        *stop_name = coding->stop_bits == 0 ? "1" : coding->stop_bits == 1 ? "1.5" : "2";

    ESP_LOGI(TAG, "line coding: %lu %u%c%s", (unsigned long) coding->bit_rate, (unsigned) coding->data_bits, parity_name, stop_name);
    diag_printf("line coding: %lu %u%c%s\r\n", (unsigned long) coding->bit_rate, (unsigned) coding->data_bits, parity_name, stop_name);
}

// DTR/RTS have no wiring to the AG32; only report them.
static void on_line_state(int itf, cdcacm_event_t *event) {
    (void) itf;

    const int dtr = event->line_state_changed_data.dtr;
    const int rts = event->line_state_changed_data.rts;

    ESP_LOGI(TAG, "line state: DTR=%d RTS=%d", dtr, rts);
    diag_printf("bridge port %s (DTR=%d RTS=%d)\r\n", dtr ? "opened" : "closed", dtr, rts);
}

// UART -> USB. Forwards whatever the AG32 sends.
static void uart_to_usb_task(void *arg) {
    (void) arg;

    uint8_t buf[BRIDGE_CHUNK];

    while (true) {
        // Wait at least one tick: pdMS_TO_TICKS(2) is 0 at the default 100 Hz tick,
        // which makes this loop spin and starves the idle task (task watchdog).
        const int len = uart_read_bytes(BRIDGE_UART, buf, sizeof(buf), 1);

        if (len > 0) {
            tinyusb_cdcacm_write_queue(BRIDGE_CDC, buf, (size_t) len);
            tinyusb_cdcacm_write_flush(BRIDGE_CDC, 0);
            trace_add(&uart_to_usb, buf, (size_t) len);
        }
    }
}

// Counts UART receive errors. A wrong baud rate or parity shows up here.
static void uart_event_task(void *arg) {
    (void) arg;

    uart_event_t event;

    while (true) {
        if (xQueueReceive(uart_events, &event, portMAX_DELAY) != pdTRUE) continue;

        if (event.type == UART_PARITY_ERR) parity_errors++;
        if (event.type == UART_FRAME_ERR) frame_errors++;

        if (event.type == UART_FIFO_OVF || event.type == UART_BUFFER_FULL) {
            fifo_overflows++;
            uart_flush_input(BRIDGE_UART);
            xQueueReset(uart_events);
        }
    }
}

// Once a second, report on the diagnostic port. RX idles high; a steady 0 means
// the AG32 TX wire is not reaching GPIO18.
static void stats_task(void *arg) {
    (void) arg;

    char tx_hex[TRACE_LEN * 3 + 1];
    char rx_hex[TRACE_LEN * 3 + 1];

    while (true) {
        vTaskDelay(pdMS_TO_TICKS(1000));

        trace_format(&usb_to_uart, tx_hex, sizeof(tx_hex));
        trace_format(&uart_to_usb, rx_hex, sizeof(rx_hex));

        diag_printf("to AG32 %lu B [%s] | from AG32 %lu B [%s] | parity err %lu, frame err %lu, ovf %lu | RX pin=%d\r\n",
                    (unsigned long) usb_to_uart.total,
                    tx_hex,
                    (unsigned long) uart_to_usb.total,
                    rx_hex,
                    (unsigned long) parity_errors,
                    (unsigned long) frame_errors,
                    (unsigned long) fifo_overflows,
                    gpio_get_level(BRIDGE_RX_GPIO));
    }
}

static void bridge_uart_init(void) {
    const uart_config_t config = {
        .baud_rate = BRIDGE_BAUD,
        .data_bits = UART_DATA_8_BITS,
        .parity = UART_PARITY_EVEN,
        .stop_bits = UART_STOP_BITS_1,
        .flow_ctrl = UART_HW_FLOWCTRL_DISABLE,
        .source_clk = UART_SCLK_DEFAULT,
    };

    ESP_ERROR_CHECK(uart_driver_install(BRIDGE_UART, BRIDGE_UART_BUF, BRIDGE_UART_BUF, 20, &uart_events, 0));
    ESP_ERROR_CHECK(uart_param_config(BRIDGE_UART, &config));
    ESP_ERROR_CHECK(uart_set_pin(BRIDGE_UART, BRIDGE_TX_GPIO, BRIDGE_RX_GPIO, UART_PIN_NO_CHANGE, UART_PIN_NO_CHANGE));

    // Keep the RX line idle-high when the AG32 side is unplugged.
    gpio_pullup_en(BRIDGE_RX_GPIO);
}

static void bridge_usb_init(void) {
    const tinyusb_config_t usb_config = TINYUSB_DEFAULT_CONFIG();
    ESP_ERROR_CHECK(tinyusb_driver_install(&usb_config));

    const tinyusb_config_cdcacm_t bridge_config = {
        .cdc_port = BRIDGE_CDC,
        .callback_rx = on_cdc_rx,
        .callback_rx_wanted_char = NULL,
        .callback_line_state_changed = on_line_state,
        .callback_line_coding_changed = on_line_coding,
    };
    ESP_ERROR_CHECK(tinyusb_cdcacm_init(&bridge_config));

    const tinyusb_config_cdcacm_t diag_config = {
        .cdc_port = DIAG_CDC,
        .callback_rx = on_diag_rx,
        .callback_rx_wanted_char = NULL,
        .callback_line_state_changed = NULL,
        .callback_line_coding_changed = NULL,
    };
    ESP_ERROR_CHECK(tinyusb_cdcacm_init(&diag_config));
}

void app_main(void) {
    bridge_uart_init();
    bridge_usb_init();

    xTaskCreate(uart_to_usb_task, "uart_to_usb", 4096, NULL, 10, NULL);
    xTaskCreate(uart_event_task, "uart_events", 3072, NULL, 9, NULL);
    xTaskCreate(stats_task, "stats", 4096, NULL, 1, NULL);

    ESP_LOGI(TAG, "UART bridge ready: UART1 TX=GPIO%d RX=GPIO%d, default %d 8E1", BRIDGE_TX_GPIO, BRIDGE_RX_GPIO, BRIDGE_BAUD);
}
