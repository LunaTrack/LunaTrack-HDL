#include "transport/protocol/protocol_codec.hpp"

namespace ft::transport::protocol {

// Multi-byte fields are read and written byte by byte, so the code does not
// depend on host endianness or on the alignment of the buffer.
std::uint16_t ProtocolCodec::read_le16(const std::uint8_t* source) {
    return (std::uint16_t) ((std::uint32_t) source[0] | ((std::uint32_t) source[1] << 8U));
}

std::uint32_t ProtocolCodec::read_le32(const std::uint8_t* source) {
    return (std::uint32_t) source[0] | ((std::uint32_t) source[1] << 8U) | ((std::uint32_t) source[2] << 16U)
           | ((std::uint32_t) source[3] << 24U);
}

void ProtocolCodec::write_le16(std::uint8_t* destination, std::uint16_t value) {
    destination[0] = (std::uint8_t) value;
    destination[1] = (std::uint8_t) (value >> 8U);
}

void ProtocolCodec::write_le32(std::uint8_t* destination, std::uint32_t value) {
    destination[0] = (std::uint8_t) value;
    destination[1] = (std::uint8_t) (value >> 8U);
    destination[2] = (std::uint8_t) (value >> 16U);
    destination[3] = (std::uint8_t) (value >> 24U);
}

std::uint16_t ProtocolCodec::crc16_ccitt(const void* data, std::size_t bytes) {
    const std::uint8_t* source = (const std::uint8_t*) data;

    // Start from the CRC-16/CCITT-FALSE initial value.
    std::uint16_t crc = 0xFFFFU;

    // Bitwise, MSB-first update: each byte is XORed into the top of the register,
    // then the register is shifted eight times, applying the polynomial 0x1021
    // whenever a 1 falls off the top.
    while (bytes-- != 0U) {
        crc ^= (std::uint16_t) ((std::uint32_t) *source++ << 8U);
        for (unsigned int bit = 0U; bit < 8U; ++bit) {
            crc = (std::uint16_t) (((std::uint32_t) crc << 1U) ^ ((crc & 0x8000U) ? 0x1021U : 0U));
        }
    }
    return crc;
}

void ProtocolCodec::build_metadata(std::array<std::uint8_t, TRANSPORT_HEADER_BYTES>& header, const TransportHeader& fields) {
    // Magic and the version/stream identifiers, in wire order.
    write_le16(header.data() + 0U, fields.magic);
    header[2] = fields.version;
    header[3] = fields.stream_id;

    // Capture epoch, then the reserved flags field.
    write_le16(header.data() + 4U, fields.capture_epoch);
    write_le16(header.data() + 6U, 0U); // Reserved flags field: always zero on the wire.

    // Per-stream sequence and payload length, then the CRC placeholder.
    write_le32(header.data() + 8U, fields.sequence);
    write_le16(header.data() + 12U, fields.payload_bytes);
    write_le32(header.data() + TRANSPORT_CRC_OFFSET, 0U);
}

} // namespace ft::transport::protocol
