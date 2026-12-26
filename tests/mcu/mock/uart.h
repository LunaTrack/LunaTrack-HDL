#pragma once

#include <cstdint>

struct UART_TypeDef {
    std::uint32_t DR = 0U;
};
extern UART_TypeDef sdk_test_uart1;
#define UART1 (&sdk_test_uart1)

constexpr std::uint32_t UART_BAUDRATE_921600 = 921600U;
constexpr std::uint32_t UART_LCR_DATABITS_8 = 0U;
constexpr std::uint32_t UART_LCR_STOPBITS_1 = 0U;
constexpr std::uint32_t UART_LCR_PARITY_NONE = 0U;
constexpr std::uint32_t UART_LCR_FIFO_16 = 0U;
constexpr std::uint32_t UART_INT_RX = 1U << 4U;
constexpr std::uint32_t UART_INT_FIFO_1_4TH = 1U;

extern "C" {
void         UART_Init(UART_TypeDef* uart,
                       std::uint32_t baud,
                       std::uint32_t data_bits,
                       std::uint32_t stop_bits,
                       std::uint32_t parity,
                       std::uint32_t fifo);
bool         UART_IsRxFifoEmpty(UART_TypeDef* uart);
std::uint8_t UART_ReceiveData(UART_TypeDef* uart);
void         UART_SetRxIntFifoLevel(UART_TypeDef* uart, std::uint32_t level);
void         UART_EnableInt(UART_TypeDef* uart, std::uint32_t bits);
bool         UART_IsTxFifoFull(UART_TypeDef* uart);
void         UART1_isr(void);
}
