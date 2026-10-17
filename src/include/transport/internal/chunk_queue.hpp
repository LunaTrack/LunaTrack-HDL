#pragma once

#include <array>
#include <atomic>
#include <cstdint>

#include "transport/transport_types.hpp"

namespace ft::transport::internal {

class ChunkQueue {
public:
    void reset() {
        this->read_index.store(0U, std::memory_order_relaxed);
        this->write_index.store(0U, std::memory_order_relaxed);
    }

    bool push(const ChunkDescriptor& descriptor) {
        const std::uint32_t write = this->write_index.load(std::memory_order_relaxed);
        const std::uint32_t read = this->read_index.load(std::memory_order_acquire);
        if (write - read >= TRANSPORT_QUEUE_CAPACITY) return false;
        // The queue intentionally accepts fourteen descriptors, but uses a
        // power-of-two storage span.  A modulo fourteen ring eventually
        // reaches a non-zero phase at the uint32 index wrap (2^32 is not
        // divisible by fourteen), which can alias a live entry.  Keeping two
        // spare slots makes the index projection a mask while retaining the
        // required fourteen-descriptor outstanding limit.
        this->entries[write & (STORAGE_CAPACITY - 1U)] = descriptor;
        this->write_index.store(write + 1U, std::memory_order_release);
        return true;
    }

    bool pop(ChunkDescriptor& descriptor) {
        const std::uint32_t read = this->read_index.load(std::memory_order_relaxed);
        const std::uint32_t write = this->write_index.load(std::memory_order_acquire);
        if (read == write) return false;
        descriptor = this->entries[read & (STORAGE_CAPACITY - 1U)];
        this->read_index.store(read + 1U, std::memory_order_release);
        return true;
    }

    std::uint32_t size() const {
        return this->write_index.load(std::memory_order_acquire) - this->read_index.load(std::memory_order_acquire);
    }

private:
    static constexpr std::uint32_t STORAGE_CAPACITY = 16U;
    static_assert((STORAGE_CAPACITY & (STORAGE_CAPACITY - 1U)) == 0U);
    static_assert(STORAGE_CAPACITY > TRANSPORT_QUEUE_CAPACITY);

    std::array<ChunkDescriptor, STORAGE_CAPACITY> entries {};
    std::atomic<std::uint32_t>                    read_index { 0U };
    std::atomic<std::uint32_t>                    write_index { 0U };
};

} // namespace ft::transport::internal
