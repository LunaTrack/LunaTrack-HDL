#pragma once

#include <cstddef>
#include <cstdint>

namespace ft::transport::internal {

// Bytes on their way from the UART1 receive interrupt to the main loop, so that a
// request survives a main-loop pass longer than the 16-byte UART FIFO can hold: a
// sensor register read alone takes about 720 us, the FIFO fills in about 170 us.
//
// One side pushes and the other pops. push() runs in the interrupt, or in the main
// loop with interrupts masked; pop() and empty() run in the main loop. Each index has
// one writer, so the main loop needs no critical section to pop.
class UartRxRing {
public:
    // Room for two of the longest frames. The C5 keeps one request outstanding, so
    // that is a request and its retransmission.
    static constexpr std::size_t CAPACITY = 512U;

    // Drops the byte when the ring is full. The frame it belongs to then fails its
    // checks, and the C5 sends it again.
    void push(std::uint8_t byte) {
        const std::size_t next = (this->write_index + 1U) % SLOTS;
        if (next == this->read_index) return;
        this->slots[this->write_index] = byte;
        this->write_index = next;
    }

    // Returns false when no byte is waiting.
    bool pop(std::uint8_t& byte) {
        const std::size_t index = this->read_index;
        if (index == this->write_index) return false;
        byte = this->slots[index];
        this->read_index = (index + 1U) % SLOTS;
        return true;
    }

    bool empty() const {
        return this->read_index == this->write_index;
    }

private:
    // One slot stays free to tell a full ring from an empty one.
    static constexpr std::size_t SLOTS = CAPACITY + 1U;

    // Shared with the interrupt. All of it is volatile, the bytes too, so that a byte
    // is in its slot before the index that announces it moves.
    volatile std::uint8_t slots[SLOTS] {};
    volatile std::size_t  write_index = 0U; // written by push() only
    volatile std::size_t  read_index = 0U;  // written by pop() only
};

} // namespace ft::transport::internal
