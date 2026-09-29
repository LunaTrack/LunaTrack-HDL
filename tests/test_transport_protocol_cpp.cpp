#include <array>
#include <cassert>
#include <cstdint>

#include "transport/protocol/cobs_codec.hpp"
#include "transport/protocol/protocol_codec.hpp"

namespace {

using ft::transport::TransportHeader;
using ft::transport::k_control_encoded_max;
using ft::transport::k_transport_chunk_bytes;
using ft::transport::k_transport_record_bytes;
using ft::transport::protocol::CobsCodec;
using ft::transport::protocol::ProtocolCodec;

void test_crc_vectors() {
    constexpr std::array<std::uint8_t, 9U> input{
        '1', '2', '3', '4', '5', '6', '7', '8', '9'
    };
    assert(ProtocolCodec::crc32_ieee(input.data(), input.size()) == 0xCBF43926U);
    assert(ProtocolCodec::crc16_ccitt(input.data(), input.size()) == 0x29B1U);
}

void test_record_vector() {
    std::array<std::uint8_t, k_transport_chunk_bytes> payload{};
    for (std::size_t index = 0U; index < payload.size(); ++index) {
        payload[index] = (std::uint8_t) index;
    }

    TransportHeader fields;
    fields.stream_id = 2U;
    fields.capture_epoch = 0x1234U;
    fields.sequence = 0x89ABCDEFU;
    fields.payload_bytes = k_transport_chunk_bytes;
    fields.frame_id = 4U;
    fields.frame_flags = 3U;

    std::array<std::uint8_t, k_transport_record_bytes> record{};
    assert(ProtocolCodec::build_record(record, fields, payload.data()));
    assert(ProtocolCodec::validate_record(record.data(), record.size()));
    assert(ProtocolCodec::read_le32(record.data() + 16U) == 0x73EE1B2DU);

    record[142U] ^= 0x01U;
    assert(!ProtocolCodec::validate_record(record.data(), record.size()));

    record[142U] ^= 0x01U;
    auto invalid = record;
    invalid[0] ^= 0x01U;
    assert(!ProtocolCodec::validate_record(invalid.data(), invalid.size()));
    invalid = record;
    invalid[2] = 2U;
    assert(!ProtocolCodec::validate_record(invalid.data(), invalid.size()));
    invalid = record;
    invalid[3] = 3U;
    assert(!ProtocolCodec::validate_record(invalid.data(), invalid.size()));
    invalid = record;
    invalid[12] = (std::uint8_t) (k_transport_chunk_bytes - 1U);
    invalid[13] = 0U;
    assert(!ProtocolCodec::validate_record(invalid.data(), invalid.size()));
    invalid = record;
    invalid[15] = 0x04U;
    assert(!ProtocolCodec::validate_record(invalid.data(), invalid.size()));
    assert(!ProtocolCodec::validate_record(record.data(), record.size() - 1U));
}

void test_cobs_vectors_and_errors() {
    constexpr std::array<std::uint8_t, 10U> decoded{
        1U, 6U, 0x34U, 0x12U, 2U, 0U, 0xAAU, 0x55U, 0xB1U, 0xABU
    };
    constexpr std::array<std::uint8_t, 11U> expected_encoded{
        6U, 1U, 6U, 0x34U, 0x12U, 2U, 5U, 0xAAU, 0x55U, 0xB1U, 0xABU
    };

    std::array<std::uint8_t, k_control_encoded_max> encoded{};
    std::size_t encoded_bytes = 0U;
    assert(CobsCodec::encode(
        decoded.data(),
        decoded.size(),
        encoded.data(),
        encoded.size(),
        encoded_bytes
    ));
    assert(encoded_bytes == expected_encoded.size());
    for (std::size_t index = 0U; index < encoded_bytes; ++index) {
        assert(encoded[index] == expected_encoded[index]);
    }

    std::array<std::uint8_t, decoded.size()> roundtrip{};
    std::size_t decoded_bytes = 0U;
    assert(CobsCodec::decode(
        encoded.data(),
        encoded_bytes,
        roundtrip.data(),
        roundtrip.size(),
        decoded_bytes
    ));
    assert(decoded_bytes == decoded.size());
    assert(roundtrip == decoded);

    const std::array<std::uint8_t, 2U> malformed{0U, 1U};
    assert(!CobsCodec::decode(
        malformed.data(),
        malformed.size(),
        roundtrip.data(),
        roundtrip.size(),
        decoded_bytes
    ));
    assert(!CobsCodec::encode(
        decoded.data(),
        decoded.size(),
        encoded.data(),
        1U,
        encoded_bytes
    ));

    std::array<std::uint8_t, 254U> long_input{};
    long_input.fill(0xA5U);
    std::array<std::uint8_t, 256U> long_encoded{};
    std::size_t long_encoded_bytes = 0U;
    assert(CobsCodec::encode(
        long_input.data(),
        long_input.size(),
        long_encoded.data(),
        long_encoded.size(),
        long_encoded_bytes
    ));
    assert(long_encoded[0] == 0xFFU);
    assert(long_encoded_bytes == long_encoded.size());
    std::array<std::uint8_t, 254U> long_roundtrip{};
    std::size_t long_decoded_bytes = 0U;
    assert(CobsCodec::decode(
        long_encoded.data(),
        long_encoded_bytes,
        long_roundtrip.data(),
        long_roundtrip.size(),
        long_decoded_bytes
    ));
    assert(long_decoded_bytes == long_input.size());
    assert(long_roundtrip == long_input);
}

}  // namespace

int main() {
    test_crc_vectors();
    test_record_vector();
    test_cobs_vectors_and_errors();
    return 0;
}
