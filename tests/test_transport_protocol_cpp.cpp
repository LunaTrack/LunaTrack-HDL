#include <array>
#include <cassert>
#include <cstdint>
#include <cstring>
#include <fstream>
#include <iterator>
#include <string>

#include "transport/protocol/cobs_codec.hpp"
#include "transport/protocol/protocol_codec.hpp"

namespace {

using ft::transport::CONTROL_ENCODED_MAX;
using ft::transport::TRANSPORT_CHUNK_BYTES;
using ft::transport::TRANSPORT_CRC_OFFSET;
using ft::transport::TRANSPORT_HEADER_BYTES;
using ft::transport::TRANSPORT_METADATA_BYTES;
using ft::transport::TRANSPORT_RECORD_BYTES;
using ft::transport::TransportHeader;
using ft::transport::protocol::CobsCodec;
using ft::transport::protocol::ProtocolCodec;

// Wire record helpers live here, not in production, because the device only
// ever emits records through the CRC peripheral path.

std::uint32_t crc32_ieee_update(std::uint32_t running_crc, const void* data, std::size_t bytes) {
    const std::uint8_t* source = static_cast<const std::uint8_t*>(data);
    std::uint32_t       crc = running_crc;
    while (bytes-- != 0U) {
        crc ^= *source++;
        for (unsigned int bit = 0U; bit < 8U; ++bit) {
            crc = (crc >> 1U) ^ ((crc & 1U) ? 0xEDB88320U : 0U);
        }
    }
    return crc;
}

std::uint32_t crc32_ieee(const void* data, std::size_t bytes) {
    return crc32_ieee_update(0xFFFFFFFFU, data, bytes) ^ 0xFFFFFFFFU;
}

void build_header(std::array<std::uint8_t, TRANSPORT_HEADER_BYTES>& header,
                  const ft::transport::TransportHeader&              fields,
                  const std::uint8_t*                                payload) {
    ProtocolCodec::build_metadata(header, fields);
    std::uint32_t crc = crc32_ieee_update(0xFFFFFFFFU, header.data(), TRANSPORT_METADATA_BYTES);
    crc = crc32_ieee_update(crc, payload, fields.payload_bytes);
    ProtocolCodec::write_le32(header.data() + TRANSPORT_CRC_OFFSET, crc ^ 0xFFFFFFFFU);
}

bool build_record(std::array<std::uint8_t, TRANSPORT_RECORD_BYTES>& record,
                  const ft::transport::TransportHeader&              fields,
                  const std::uint8_t*                                payload) {
    if (fields.payload_bytes != ft::transport::TRANSPORT_CHUNK_BYTES) return false;
    std::array<std::uint8_t, TRANSPORT_HEADER_BYTES> header {};
    build_header(header, fields, payload);
    std::memcpy(record.data(), header.data(), header.size());
    std::memcpy(record.data() + TRANSPORT_HEADER_BYTES, payload, ft::transport::TRANSPORT_CHUNK_BYTES);
    return true;
}

bool validate_record(const std::uint8_t* record, std::size_t record_bytes) {
    if (record_bytes < TRANSPORT_HEADER_BYTES) return false;
    if (ProtocolCodec::read_le16(record + 0U) != ft::transport::TRANSPORT_MAGIC
        || record[2] != ft::transport::TRANSPORT_VERSION || record[3] >= ft::transport::TRANSPORT_STREAM_COUNT
        || ProtocolCodec::read_le16(record + 6U) != 0U) {
        return false;
    }
    const std::uint16_t payload_bytes = ProtocolCodec::read_le16(record + 12U);
    if (payload_bytes != ft::transport::TRANSPORT_CHUNK_BYTES || record_bytes != TRANSPORT_HEADER_BYTES + payload_bytes) {
        return false;
    }
    const std::uint32_t expected_crc = ProtocolCodec::read_le32(record + TRANSPORT_CRC_OFFSET);
    std::uint32_t       actual_crc = crc32_ieee_update(0xFFFFFFFFU, record, TRANSPORT_METADATA_BYTES);
    actual_crc = crc32_ieee_update(actual_crc, record + TRANSPORT_HEADER_BYTES, payload_bytes);
    return expected_crc == (actual_crc ^ 0xFFFFFFFFU);
}

void test_crc_vectors() {
    constexpr std::array<std::uint8_t, 9U> input { '1', '2', '3', '4', '5', '6', '7', '8', '9' };
    assert(crc32_ieee(input.data(), input.size()) == 0xCBF43926U);
    assert(ProtocolCodec::crc16_ccitt(input.data(), input.size()) == 0x29B1U);
}

void test_record_vector(const char* fixture_path) {
    std::array<std::uint8_t, TRANSPORT_CHUNK_BYTES> payload {};
    for (std::size_t index = 0U; index < payload.size(); ++index) {
        payload[index] = (std::uint8_t) index;
    }

    TransportHeader fields;
    fields.stream_id = 2U;
    fields.capture_epoch = 0x1234U;
    fields.sequence = 0x89ABCDEFU;
    fields.payload_bytes = TRANSPORT_CHUNK_BYTES;

    std::array<std::uint8_t, TRANSPORT_RECORD_BYTES> record {};
    assert(build_record(record, fields, payload.data()));
    assert(validate_record(record.data(), record.size()));
    std::ifstream fixture(fixture_path);
    assert(fixture);
    const std::string json((std::istreambuf_iterator<char>(fixture)), std::istreambuf_iterator<char>());
    const std::string key = "\"header_hex\": \"";
    const std::size_t key_offset = json.find(key);
    assert(key_offset != std::string::npos);
    const std::size_t start = key_offset + key.size();
    const std::size_t end = json.find('"', start);
    assert(end != std::string::npos);
    assert(end - start == ft::transport::TRANSPORT_HEADER_BYTES * 2U);
    for (std::size_t index = 0U; index < ft::transport::TRANSPORT_HEADER_BYTES; ++index) {
        assert(record[index] == std::stoul(json.substr(start + index * 2U, 2U), nullptr, 16));
    }

    record[142U] ^= 0x01U;
    assert(!validate_record(record.data(), record.size()));

    record[142U] ^= 0x01U;
    auto invalid = record;
    invalid[0] ^= 0x01U;
    assert(!validate_record(invalid.data(), invalid.size()));
    invalid = record;
    invalid[2] = 1U;
    assert(!validate_record(invalid.data(), invalid.size()));
    invalid = record;
    invalid[3] = 3U;
    assert(!validate_record(invalid.data(), invalid.size()));
    invalid = record;
    invalid[12] = (std::uint8_t) (TRANSPORT_CHUNK_BYTES - 1U);
    invalid[13] = 0U;
    assert(!validate_record(invalid.data(), invalid.size()));
    invalid = record;
    invalid[6] = 0x04U;
    assert(!validate_record(invalid.data(), invalid.size()));
    assert(!validate_record(record.data(), record.size() - 1U));

    // Reject legacy versions even with a valid CRC.
    fields.version = 1U;
    assert(build_record(record, fields, payload.data()));
    assert(!validate_record(record.data(), record.size()));
    fields.version = ft::transport::TRANSPORT_VERSION;
}

void test_cobs_vectors_and_errors() {
    constexpr std::array<std::uint8_t, 10U> decoded { 1U, 6U, 0x34U, 0x12U, 2U, 0U, 0xAAU, 0x55U, 0xB1U, 0xABU };
    constexpr std::array<std::uint8_t, 11U> expected_encoded { 6U, 1U, 6U, 0x34U, 0x12U, 2U, 5U, 0xAAU, 0x55U, 0xB1U, 0xABU };

    std::array<std::uint8_t, CONTROL_ENCODED_MAX> encoded {};
    std::size_t                                   encoded_bytes = 0U;
    assert(CobsCodec::encode(decoded.data(), decoded.size(), encoded.data(), encoded.size(), encoded_bytes));
    assert(encoded_bytes == expected_encoded.size());
    for (std::size_t index = 0U; index < encoded_bytes; ++index) {
        assert(encoded[index] == expected_encoded[index]);
    }

    std::array<std::uint8_t, decoded.size()> roundtrip {};
    std::size_t                              decoded_bytes = 0U;
    assert(CobsCodec::decode(encoded.data(), encoded_bytes, roundtrip.data(), roundtrip.size(), decoded_bytes));
    assert(decoded_bytes == decoded.size());
    assert(roundtrip == decoded);

    const std::array<std::uint8_t, 2U> malformed { 0U, 1U };
    assert(!CobsCodec::decode(malformed.data(), malformed.size(), roundtrip.data(), roundtrip.size(), decoded_bytes));
    assert(!CobsCodec::encode(decoded.data(), decoded.size(), encoded.data(), 1U, encoded_bytes));

    std::array<std::uint8_t, 254U> long_input {};
    long_input.fill(0xA5U);
    std::array<std::uint8_t, 256U> long_encoded {};
    std::size_t                    long_encoded_bytes = 0U;
    assert(CobsCodec::encode(long_input.data(), long_input.size(), long_encoded.data(), long_encoded.size(), long_encoded_bytes));
    assert(long_encoded[0] == 0xFFU);
    assert(long_encoded_bytes == long_encoded.size());
    std::array<std::uint8_t, 254U> long_roundtrip {};
    std::size_t                    long_decoded_bytes = 0U;
    assert(CobsCodec::decode(
        long_encoded.data(), long_encoded_bytes, long_roundtrip.data(), long_roundtrip.size(), long_decoded_bytes));
    assert(long_decoded_bytes == long_input.size());
    assert(long_roundtrip == long_input);
}

} // namespace

int main(int argc, char** argv) {
    test_crc_vectors();
    test_record_vector(argc > 1 ? argv[1] : "protocol/v2/golden_vectors.json");
    test_cobs_vectors_and_errors();
    return 0;
}
