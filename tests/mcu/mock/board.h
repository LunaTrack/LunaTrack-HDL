#pragma once

#include <cstdint>

constexpr std::uint32_t GPIO3 = 3U;
constexpr std::uint32_t GPIO4 = 4U;
constexpr std::uint32_t GPIO9 = 9U;
constexpr std::uint32_t GPIO_BIT0 = 1U;
constexpr std::uint32_t APB_MASK_GPIO3 = 1U << 3U;
constexpr std::uint32_t APB_MASK_GPIO4 = 1U << 4U;
constexpr std::uint32_t APB_MASK_GPIO9 = 1U << 9U;
constexpr std::uint32_t GPIO_INTMODE_BOTHEDGE = 3U;
constexpr std::uint32_t GPIO4_IRQn = 4U;
constexpr std::uint32_t UART1_IRQn = 25U;

extern "C" {
void          SYS_EnableAPBClock(std::uint32_t mask);
void          GPIO_SetInput(std::uint32_t port, std::uint32_t mask);
void          GPIO_SetOutput(std::uint32_t port, std::uint32_t mask);
void          GPIO_SetLow(std::uint32_t port, std::uint32_t mask);
void          GPIO_SetHigh(std::uint32_t port, std::uint32_t mask);
void          GPIO_IntConfig(std::uint32_t port, std::uint32_t mask, std::uint32_t mode);
void          GPIO_ClearInt(std::uint32_t port, std::uint32_t mask);
void          GPIO_EnableInt(std::uint32_t port, std::uint32_t mask);
std::uint32_t GPIO_GetValue(std::uint32_t port, std::uint32_t mask);
}
