#pragma once

#include <cstdint>

namespace ft::hw_test {

// Result of one SCCB/I2C transaction. OK is the only success value.
enum class SccbStatus : std::uint8_t {
    OK,
    NACK,    // The addressed device or register byte was not acknowledged.
    TIMEOUT, // The controller never finished the byte, so the bus may be stuck.
};

const char* to_string(SccbStatus status);

// Polled master on I2C0 (package pins 30/34), used for the TCA9546A mux and the
// GC0308 cameras behind it. Every wait is bounded, so a stuck bus reports TIMEOUT
// instead of hanging the test.
class SccbBus {
public:
    // Enables I2C0 at scl_hz. Call after the system clock is final; the prescaler
    // derives from the current APB clock.
    void init(std::uint32_t scl_hz);

    // Plain I2C write of one byte with no register address (the mux control byte).
    SccbStatus write_byte(std::uint8_t address, std::uint8_t value);
    SccbStatus read_byte(std::uint8_t address, std::uint8_t& value);

    // SCCB register access with 8-bit register addresses. Reads send the register
    // address, then a repeated START for the read phase (GC0308 datasheet §3).
    SccbStatus write_reg(std::uint8_t address, std::uint8_t reg, std::uint8_t value);
    SccbStatus read_reg(std::uint8_t address, std::uint8_t reg, std::uint8_t& value);

private:
    // Issues one controller command (optionally with a TX byte) and waits for it.
    SccbStatus transfer(std::uint8_t command, std::uint8_t tx_byte, bool expect_ack);

    // Sends STOP after a failed transfer so the next transaction starts clean.
    void abort();
};

} // namespace ft::hw_test
