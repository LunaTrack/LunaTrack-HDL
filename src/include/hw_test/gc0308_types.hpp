#pragma once

#include <cstdint>

namespace ft::hw_test {

// One SCCB register write: register address and value.
struct RegValue {
    std::uint8_t reg;
    std::uint8_t value;
};

} // namespace ft::hw_test
