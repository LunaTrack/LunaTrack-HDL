#pragma once

#include <cstdint>

constexpr std::uint32_t mstatus = 0U;
constexpr std::uint32_t mcycle = 1U;
constexpr std::uint32_t mcycleh = 2U;
constexpr std::uint32_t MSTATUS_MIE = 1U << 3U;

extern "C" {
void          INT_EnableIRQ(std::uint32_t irq, std::uint32_t priority);
void          INT_EnableIntGlobal(void);
void          INT_DisableIntGlobal(void);
std::uint32_t sdk_test_read_csr(std::uint32_t csr);
}

#define read_csr(csr) sdk_test_read_csr(csr)
