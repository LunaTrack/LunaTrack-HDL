#pragma once

#include <array>
#include <cstddef>
#include <cstdint>

#include "transport/transport_types.hpp"

namespace ft::transport::protocol {

// Stateless helpers for the wire format: little-endian integer fields, the
// CRC-16/CCITT used by control frames, and the 18-byte v2 data record header.
class ProtocolCodec {
public:
    // Reads a little-endian 16-bit or 32-bit value from source.
    static std::uint16_t read_le16(const std::uint8_t* source);
    static std::uint32_t read_le32(const std::uint8_t* source);

    // Writes value to destination in little-endian byte order.
    static void write_le16(std::uint8_t* destination, std::uint16_t value);
    static void write_le32(std::uint8_t* destination, std::uint32_t value);

    // CRC-16/CCITT-FALSE over bytes bytes of data: polynomial 0x1021, initial
    // value 0xFFFF, no reflection, no final XOR.
    static std::uint16_t crc16_ccitt(const void* data, std::size_t bytes);

    // Fills header with the v2 data record header described by fields. The CRC
    // field is written as zero and is filled in after the CRC pass.
    static void build_metadata(std::array<std::uint8_t, TRANSPORT_HEADER_BYTES>& header, const TransportHeader& fields);
};

} // namespace ft::transport::protocol
