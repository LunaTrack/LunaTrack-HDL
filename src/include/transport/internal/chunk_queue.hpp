#pragma once

#include <array>
#include <atomic>
#include <cstdint>

#include "transport/transport_types.hpp"

namespace ft::transport::internal {

class ChunkQueue {
public:
    void reset() {
        read_index_.store(0U, std::memory_order_relaxed);
        write_index_.store(0U, std::memory_order_relaxed);
    }

    bool push(const ChunkDescriptor& descriptor) {
        const std::uint32_t write =
            write_index_.load(std::memory_order_relaxed);
        const std::uint32_t read = read_index_.load(std::memory_order_acquire);
        if (write - read >= k_transport_queue_capacity) return false;
        // The queue intentionally accepts fourteen descriptors, but uses a
        // power-of-two storage span.  A modulo fourteen ring eventually
        // reaches a non-zero phase at the uint32 index wrap (2^32 is not
        // divisible by fourteen), which can alias a live entry.  Keeping two
        // spare slots makes the index projection a mask while retaining the
        // required fourteen-descriptor outstanding limit.
        entries_[write & (k_storage_capacity - 1U)] = descriptor;
        write_index_.store(write + 1U, std::memory_order_release);
        return true;
    }

    bool pop(ChunkDescriptor& descriptor) {
        const std::uint32_t read = read_index_.load(std::memory_order_relaxed);
        const std::uint32_t write =
            write_index_.load(std::memory_order_acquire);
        if (read == write) return false;
        descriptor = entries_[read & (k_storage_capacity - 1U)];
        read_index_.store(read + 1U, std::memory_order_release);
        return true;
    }

    std::uint32_t size() const {
        return write_index_.load(std::memory_order_acquire) -
               read_index_.load(std::memory_order_acquire);
    }

private:
    static constexpr std::uint32_t k_storage_capacity = 16U;
    static_assert((k_storage_capacity & (k_storage_capacity - 1U)) == 0U);
    static_assert(k_storage_capacity > k_transport_queue_capacity);

    std::array<ChunkDescriptor, k_storage_capacity> entries_{};
    std::atomic<std::uint32_t> read_index_{0U};
    std::atomic<std::uint32_t> write_index_{0U};
};

}  // namespace ft::transport::internal
