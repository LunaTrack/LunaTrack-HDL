#pragma once

#include <cstdint>

extern "C" {
std::uint32_t UTIL_McycleToUs(std::uint64_t cycles);
void          UTIL_IdleMs(std::uint32_t ms);
}
