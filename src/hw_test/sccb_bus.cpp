#include "hw_test/sccb_bus.hpp"

#include <i2c.h>
#include <peripherals.h>
#include <system.h>

namespace ft::hw_test {

namespace {

// One byte at 100 kHz takes about 90 us. A bound this large only trips when the
// controller or the bus is genuinely stuck.
constexpr std::uint32_t TRANSFER_POLL_LIMIT = 200000U;

} // namespace

const char* to_string(SccbStatus status) {
    switch (status) {
    case SccbStatus::OK:
        return "OK";
    case SccbStatus::NACK:
        return "NACK";
    case SccbStatus::TIMEOUT:
        return "TIMEOUT";
    }

    return "?";
}

void SccbBus::init(std::uint32_t scl_hz) {
    PERIPHERAL_ENABLE(I2C, 0);
    I2C_Init(I2C0, scl_hz);
    I2C_Enable(I2C0);
}

// command is a controller CR value and tx_byte the byte it shifts out; callers
// always pass an I2C_CR_* combination first.
// NOLINTNEXTLINE(bugprone-easily-swappable-parameters)
SccbStatus SccbBus::transfer(std::uint8_t command, std::uint8_t tx_byte, bool expect_ack) {
    if ((command & I2C_CR_WR) != 0U) I2C0->TXR = tx_byte;

    I2C0->CR = command;

    std::uint32_t polls = 0U;

    while (I2C_IsInTranser(I2C0)) {
        if (++polls > TRANSFER_POLL_LIMIT) return SccbStatus::TIMEOUT;
    }

    if (expect_ack && I2C_IsRxNACK(I2C0)) return SccbStatus::NACK;

    return SccbStatus::OK;
}

void SccbBus::abort() {
    I2C0->CR = I2C_CR_STO;

    std::uint32_t polls = 0U;

    while (I2C_IsInTranser(I2C0) && ++polls < TRANSFER_POLL_LIMIT) {
    }
}

// The device address, register and data bytes follow SCCB wire order; every
// caller passes named constants or table fields.
// NOLINTNEXTLINE(bugprone-easily-swappable-parameters)
SccbStatus SccbBus::write_byte(std::uint8_t address, std::uint8_t value) {
    SccbStatus status = this->transfer(I2C_CR_STA | I2C_CR_WR, I2C_WR_ADDR(address), true);

    if (status == SccbStatus::OK) status = this->transfer(I2C_CR_WR | I2C_CR_STO, value, true);
    if (status != SccbStatus::OK) this->abort();

    return status;
}

SccbStatus SccbBus::read_byte(std::uint8_t address, std::uint8_t& value) {
    SccbStatus status = this->transfer(I2C_CR_STA | I2C_CR_WR, I2C_RD_ADDR(address), true);

    // The last (only) byte is NACKed by the master, then STOP.
    if (status == SccbStatus::OK) status = this->transfer(I2C_CR_RD | I2C_CR_NACK | I2C_CR_STO, 0U, false);
    if (status != SccbStatus::OK) {
        this->abort();
        return status;
    }

    value = (std::uint8_t) I2C0->RXR;

    return SccbStatus::OK;
}

// The device address, register and data bytes follow SCCB wire order; every
// caller passes named constants or table fields.
// NOLINTNEXTLINE(bugprone-easily-swappable-parameters)
SccbStatus SccbBus::write_reg(std::uint8_t address, std::uint8_t reg, std::uint8_t value) {
    SccbStatus status = this->transfer(I2C_CR_STA | I2C_CR_WR, I2C_WR_ADDR(address), true);

    if (status == SccbStatus::OK) status = this->transfer(I2C_CR_WR, reg, true);
    if (status == SccbStatus::OK) status = this->transfer(I2C_CR_WR | I2C_CR_STO, value, true);
    if (status != SccbStatus::OK) this->abort();

    return status;
}

// The device address, register and data bytes follow SCCB wire order; every
// caller passes named constants or table fields.
// NOLINTNEXTLINE(bugprone-easily-swappable-parameters)
SccbStatus SccbBus::read_reg(std::uint8_t address, std::uint8_t reg, std::uint8_t& value) {
    // GC0308 datasheet §3: S, addr+W, reg, Sr, addr+R, data, NA, P (repeated start).
    SccbStatus status = this->transfer(I2C_CR_STA | I2C_CR_WR, I2C_WR_ADDR(address), true);

    if (status == SccbStatus::OK) status = this->transfer(I2C_CR_WR, reg, true);
    if (status != SccbStatus::OK) {
        this->abort();
        return status;
    }

    return this->read_byte(address, value);
}

} // namespace ft::hw_test
