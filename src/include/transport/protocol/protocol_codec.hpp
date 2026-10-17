#pragma once

#include <array>
#include <cstddef>
#include <cstdint>

#include "transport/transport_types.hpp"

namespace ft::transport::protocol {

class ProtocolCodec {
public:
    static std::uint16_t read_le16(const std::uint8_t* source);
    static std::uint32_t read_le32(const std::uint8_t* source);

    static void write_le16(std::uint8_t* destination, std::uint16_t value);
    static void write_le32(std::uint8_t* destination, std::uint32_t value);

    static std::uint16_t crc16_ccitt(const void* data, std::size_t bytes);

    static void build_metadata(std::array<std::uint8_t, TRANSPORT_HEADER_BYTES>& header, const TransportHeader& fields);
};

} // namespace ft::transport::protocol
