#include "transport/protocol/protocol_codec.hpp"

#include <cstring>

namespace ft::transport::protocol {

std::uint16_t ProtocolCodec::read_le16(const std::uint8_t* source) {
    return (std::uint16_t) source[0] |
           ((std::uint16_t) source[1] << 8U);
}

std::uint32_t ProtocolCodec::read_le32(const std::uint8_t* source) {
    return (std::uint32_t) source[0] |
           ((std::uint32_t) source[1] << 8U) |
           ((std::uint32_t) source[2] << 16U) |
           ((std::uint32_t) source[3] << 24U);
}

void ProtocolCodec::write_le16(
    std::uint8_t* destination,
    std::uint16_t value
) {
    destination[0] = (std::uint8_t) value;
    destination[1] = (std::uint8_t) (value >> 8U);
}

void ProtocolCodec::write_le32(
    std::uint8_t* destination,
    std::uint32_t value
) {
    destination[0] = (std::uint8_t) value;
    destination[1] = (std::uint8_t) (value >> 8U);
    destination[2] = (std::uint8_t) (value >> 16U);
    destination[3] = (std::uint8_t) (value >> 24U);
}

std::uint32_t ProtocolCodec::crc32_ieee_update(
    std::uint32_t running_crc,
    const void* data,
    std::size_t bytes
) {
    const std::uint8_t* source = (const std::uint8_t*) data;
    std::uint32_t crc = running_crc;

    while (bytes-- != 0U) {
        crc ^= *source++;
        for (unsigned int bit = 0U; bit < 8U; ++bit) {
            crc = (crc >> 1U) ^ ((crc & 1U) ? 0xEDB88320U : 0U);
        }
    }
    return crc;
}

std::uint32_t ProtocolCodec::crc32_ieee_finish(std::uint32_t running_crc) {
    return running_crc ^ 0xFFFFFFFFU;
}

std::uint32_t ProtocolCodec::crc32_ieee(
    const void* data,
    std::size_t bytes
) {
    return crc32_ieee_finish(crc32_ieee_update(0xFFFFFFFFU, data, bytes));
}

std::uint16_t ProtocolCodec::crc16_ccitt(
    const void* data,
    std::size_t bytes
) {
    const std::uint8_t* source = (const std::uint8_t*) data;
    std::uint16_t crc = 0xFFFFU;

    while (bytes-- != 0U) {
        crc ^= (std::uint16_t) *source++ << 8U;
        for (unsigned int bit = 0U; bit < 8U; ++bit) {
            crc = (std::uint16_t) (
                (crc << 1U) ^ ((crc & 0x8000U) ? 0x1021U : 0U)
            );
        }
    }
    return crc;
}

void ProtocolCodec::build_header(
    std::array<std::uint8_t, k_transport_header_bytes>& header,
    const TransportHeader& fields,
    const std::uint8_t* payload
) {
    build_metadata(header, fields);
    std::uint32_t crc = crc32_ieee_update(
        0xFFFFFFFFU,
        header.data(),
        k_transport_metadata_bytes
    );
    crc = crc32_ieee_update(crc, payload, fields.payload_bytes);
    write_le32(header.data() + k_transport_crc_offset, crc32_ieee_finish(crc));
}

void ProtocolCodec::build_metadata(
    std::array<std::uint8_t, k_transport_header_bytes>& header,
    const TransportHeader& fields
) {
    write_le16(header.data() + 0U, fields.magic);
    header[2] = fields.version;
    header[3] = fields.stream_id;
    write_le16(header.data() + 4U, fields.capture_epoch);
    write_le16(header.data() + 6U, fields.flags);
    write_le32(header.data() + 8U, fields.sequence);
    write_le16(header.data() + 12U, fields.payload_bytes);
    header[14] = fields.frame_id;
    header[15] = fields.frame_flags;
    write_le32(header.data() + k_transport_crc_offset, 0U);
}

bool ProtocolCodec::build_record(
    std::array<std::uint8_t, k_transport_record_bytes>& record,
    const TransportHeader& fields,
    const std::uint8_t* payload
) {
    if (fields.payload_bytes != k_transport_chunk_bytes) return false;

    std::array<std::uint8_t, k_transport_header_bytes> header{};
    build_header(header, fields, payload);
    std::memcpy(record.data(), header.data(), header.size());
    std::memcpy(
        record.data() + k_transport_header_bytes,
        payload,
        k_transport_chunk_bytes
    );
    return true;
}

bool ProtocolCodec::validate_record(
    const std::uint8_t* record,
    std::size_t record_bytes
) {
    if (record_bytes < k_transport_header_bytes) return false;
    if (
        read_le16(record + 0U) != k_transport_magic ||
        record[2] != k_transport_version ||
        record[3] >= k_transport_stream_count ||
        (record[15] & (std::uint8_t) ~k_chunk_flags_valid) != 0U
    ) {
        return false;
    }

    const std::uint16_t payload_bytes = read_le16(record + 12U);
    if (
        payload_bytes != k_transport_chunk_bytes ||
        record_bytes != k_transport_header_bytes + payload_bytes
    ) {
        return false;
    }

    const std::uint32_t expected_crc =
        read_le32(record + k_transport_crc_offset);
    std::uint32_t actual_crc = crc32_ieee_update(
        0xFFFFFFFFU,
        record,
        k_transport_metadata_bytes
    );
    actual_crc = crc32_ieee_update(
        actual_crc,
        record + k_transport_header_bytes,
        payload_bytes
    );
    return expected_crc == crc32_ieee_finish(actual_crc);
}

}  // namespace ft::transport::protocol
