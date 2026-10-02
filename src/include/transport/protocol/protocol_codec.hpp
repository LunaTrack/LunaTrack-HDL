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

    static std::uint32_t crc32_ieee_update(
        std::uint32_t running_crc,
        const void* data,
        std::size_t bytes
    );

    static std::uint32_t crc32_ieee_finish(std::uint32_t running_crc);
    static std::uint32_t crc32_ieee(const void* data, std::size_t bytes);
    static std::uint16_t crc16_ccitt(const void* data, std::size_t bytes);

    static void build_header(
        std::array<std::uint8_t, k_transport_header_bytes>& header,
        const TransportHeader& fields,
        const std::uint8_t* payload
    );

    static void build_metadata(
        std::array<std::uint8_t, k_transport_header_bytes>& header,
        const TransportHeader& fields
    );

    static bool build_record(
        std::array<std::uint8_t, k_transport_record_bytes>& record,
        const TransportHeader& fields,
        const std::uint8_t* payload
    );

    static bool validate_record(
        const std::uint8_t* record,
        std::size_t record_bytes
    );
};

}  // namespace ft::transport::protocol
