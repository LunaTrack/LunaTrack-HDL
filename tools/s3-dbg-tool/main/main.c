// s3-dbg-tool: bench helper for the facial_v2 board bring-up.
//
// Current function: three-channel frequency counter for clocks the multimeter
// cannot measure (XCLK at TP13 and the 22 ohm camera-side resistors, PCLK at TP21
// and TP22). Each channel counts rising edges with one PCNT unit over a gate of
// about one second and prints the result on the console (UART0 connector).
//
// A fourth PCNT unit counts a 10 MHz LEDC output on its own pin as a self-test.
// It needs no wiring; a reading far from 10 000 000 Hz means the counter itself
// is not trustworthy.
//
// Wiring (3.3 V logic, common GND, keep wires short):
//   S3 GPIO4 / GPIO5 / GPIO6 -> 100..330 ohm -> signal under test
//   S3 GND                   -- board GND, close to the probed point
// The 2.8 V camera-side clocks are only just above the S3 input-high threshold;
// a jumpy reading points at wiring or grounding first.
//
// The previous USB-UART bridge is archived in archive/uart_bridge.

#include <stdint.h>
#include <stdio.h>

#include "driver/gpio.h"
#include "driver/ledc.h"
#include "driver/pulse_cnt.h"
#include "esp_err.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"

#define CHANNEL_COUNT     3
#define SELF_TEST_GPIO    7
#define SELF_TEST_HZ      10000000U

#define GATE_MS           1000U

// PCNT counts in 16 bits; the driver accumulates overflows at this limit.
#define PCNT_HIGH_LIMIT   32767
#define PCNT_LOW_LIMIT    (-1)

typedef struct {
    const char        *name;
    int                gpio;
    pcnt_unit_handle_t unit;
} counter_t;

static counter_t counters[CHANNEL_COUNT + 1] = {
    {.name = "CH0", .gpio = 4},
    {.name = "CH1", .gpio = 5},
    {.name = "CH2", .gpio = 6},
    {.name = "self-test", .gpio = SELF_TEST_GPIO},
};

static void counter_init(counter_t *counter) {
    const pcnt_unit_config_t unit_config = {
        .low_limit = PCNT_LOW_LIMIT,
        .high_limit = PCNT_HIGH_LIMIT,
        .flags.accum_count = 1,
    };
    ESP_ERROR_CHECK(pcnt_new_unit(&unit_config, &counter->unit));

    // No glitch filter: the filter's minimum width would reject a 20 MHz clock.
    const pcnt_chan_config_t channel_config = {
        .edge_gpio_num = counter->gpio,
        .level_gpio_num = -1,
    };
    pcnt_channel_handle_t channel;
    ESP_ERROR_CHECK(pcnt_new_channel(counter->unit, &channel_config, &channel));
    ESP_ERROR_CHECK(pcnt_channel_set_edge_action(channel, PCNT_CHANNEL_EDGE_ACTION_INCREASE, PCNT_CHANNEL_EDGE_ACTION_HOLD));

    // The driver adds the high limit to its accumulator each time the count wraps.
    ESP_ERROR_CHECK(pcnt_unit_add_watch_point(counter->unit, PCNT_HIGH_LIMIT));

    ESP_ERROR_CHECK(pcnt_unit_enable(counter->unit));
    ESP_ERROR_CHECK(pcnt_unit_start(counter->unit));
}

// 80 MHz APB clock divided by 2^3 gives exactly 10 MHz at 50 % duty.
static void self_test_source_init(void) {
    const ledc_timer_config_t timer_config = {
        .speed_mode = LEDC_LOW_SPEED_MODE,
        .duty_resolution = LEDC_TIMER_3_BIT,
        .timer_num = LEDC_TIMER_0,
        .freq_hz = SELF_TEST_HZ,
        .clk_cfg = LEDC_USE_APB_CLK,
    };
    ESP_ERROR_CHECK(ledc_timer_config(&timer_config));

    const ledc_channel_config_t channel_config = {
        .gpio_num = SELF_TEST_GPIO,
        .speed_mode = LEDC_LOW_SPEED_MODE,
        .channel = LEDC_CHANNEL_0,
        .timer_sel = LEDC_TIMER_0,
        .duty = 4,
        .hpoint = 0,
    };
    ESP_ERROR_CHECK(ledc_channel_config(&channel_config));

    // The PCNT unit on this pin reads the pad back, so keep its input path enabled.
    gpio_input_enable(SELF_TEST_GPIO);
}

// Prints a frequency as MHz with three decimals, plus the exact count.
static void print_frequency(const counter_t *counter, uint64_t hz) {
    printf("%-9s GPIO%-2d %4llu.%06llu MHz",
           counter->name,
           counter->gpio,
           (unsigned long long) (hz / 1000000U),
           (unsigned long long) (hz % 1000000U));
}

void app_main(void) {
    self_test_source_init();

    for (int i = 0; i <= CHANNEL_COUNT; i++) counter_init(&counters[i]);

    printf("\ns3-dbg-tool frequency counter: CH0..CH2 on GPIO4..6, self-test %u Hz on GPIO%d\n",
           SELF_TEST_HZ,
           SELF_TEST_GPIO);

    while (true) {
        // Clear every unit, then time the gate with esp_timer so scheduling delay
        // around vTaskDelay does not turn into a frequency error.
        for (int i = 0; i <= CHANNEL_COUNT; i++) pcnt_unit_clear_count(counters[i].unit);

        const int64_t start_us = esp_timer_get_time();
        vTaskDelay(pdMS_TO_TICKS(GATE_MS));

        int counts[CHANNEL_COUNT + 1];
        for (int i = 0; i <= CHANNEL_COUNT; i++) pcnt_unit_get_count(counters[i].unit, &counts[i]);

        const int64_t elapsed_us = esp_timer_get_time() - start_us;

        for (int i = 0; i <= CHANNEL_COUNT; i++) {
            const uint64_t hz = (uint64_t) counts[i] * 1000000U / (uint64_t) elapsed_us;

            print_frequency(&counters[i], hz);
            printf(i < CHANNEL_COUNT ? " | " : "\n");
        }
    }
}
