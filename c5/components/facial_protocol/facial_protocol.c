#include "facial_protocol.h"

static uint16_t read_le16(const uint8_t *bytes)
{
    return (uint16_t)bytes[0] | ((uint16_t)bytes[1] << 8);
}

static uint32_t read_le32(const uint8_t *bytes)
{
    return (uint32_t)read_le16(bytes) | ((uint32_t)read_le16(bytes + 2) << 16);
}

uint16_t facial_crc16_ccitt_false(const uint8_t *bytes, size_t byte_count)
{
    uint16_t crc = 0xffffu;
    while (byte_count-- != 0u) {
        crc ^= (uint16_t)(*bytes++) << 8;
        for (uint8_t bit = 0u; bit < 8u; ++bit) {
            crc = (uint16_t)((crc << 1) ^ ((crc & 0x8000u) ? 0x1021u : 0u));
        }
    }
    return crc;
}

uint32_t facial_crc32_ieee(const uint8_t *bytes, size_t byte_count)
{
    uint32_t crc = 0xffffffffu;
    while (byte_count-- != 0u) {
        crc ^= *bytes++;
        for (uint8_t bit = 0u; bit < 8u; ++bit) {
            crc = (crc >> 1) ^ ((crc & 1u) ? 0xedb88320u : 0u);
        }
    }
    return crc ^ 0xffffffffu;
}

size_t facial_cobs_encode(const uint8_t *input, size_t input_bytes,
                          uint8_t *output, size_t output_capacity)
{
    size_t read_index = 0u;
    size_t write_index = 1u;
    size_t code_index = 0u;
    uint8_t code = 1u;

    if (input == NULL || output == NULL || output_capacity == 0u) {
        return 0u;
    }
    while (read_index < input_bytes) {
        if (write_index >= output_capacity) {
            return 0u;
        }
        if (input[read_index] == 0u) {
            output[code_index] = code;
            code_index = write_index++;
            code = 1u;
        } else {
            output[write_index++] = input[read_index];
            ++code;
            if (code == 0xffu) {
                output[code_index] = code;
                if (write_index >= output_capacity) {
                    return 0u;
                }
                code_index = write_index++;
                code = 1u;
            }
        }
        ++read_index;
    }
    output[code_index] = code;
    return write_index;
}

bool facial_cobs_decode(const uint8_t *input, size_t input_bytes,
                        uint8_t *output, size_t output_capacity,
                        size_t *output_bytes)
{
    size_t read_index = 0u;
    size_t write_index = 0u;

    if (input == NULL || output == NULL || output_bytes == NULL) {
        return false;
    }
    while (read_index < input_bytes) {
        uint8_t code = input[read_index++];
        if (code == 0u || (size_t)(code - 1u) > input_bytes - read_index) {
            return false;
        }
        for (uint8_t count = 1u; count < code; ++count) {
            if (write_index >= output_capacity) {
                return false;
            }
            output[write_index++] = input[read_index++];
        }
        if (code != 0xffu && read_index < input_bytes) {
            if (write_index >= output_capacity) {
                return false;
            }
            output[write_index++] = 0u;
        }
    }
    *output_bytes = write_index;
    return true;
}

bool facial_validate_record(const uint8_t *record, size_t byte_count)
{
    uint32_t expected_crc;
    uint32_t crc = 0xffffffffu;
    size_t index;

    if (record == NULL || byte_count != FACIAL_RECORD_BYTES ||
        read_le16(record) != FACIAL_RECORD_MAGIC ||
        record[2] != FACIAL_PROTOCOL_VERSION || record[3] > 2u ||
        read_le16(record + 12) != FACIAL_CHUNK_BYTES ||
        (record[15] & (uint8_t)~0x03u) != 0u) {
        return false;
    }

    for (index = 0u; index < 16u; ++index) {
        crc ^= record[index];
        for (uint8_t bit = 0u; bit < 8u; ++bit) {
            crc = (crc >> 1) ^ ((crc & 1u) ? 0xedb88320u : 0u);
        }
    }
    for (index = FACIAL_HEADER_BYTES; index < FACIAL_RECORD_BYTES; ++index) {
        crc ^= record[index];
        for (uint8_t bit = 0u; bit < 8u; ++bit) {
            crc = (crc >> 1) ^ ((crc & 1u) ? 0xedb88320u : 0u);
        }
    }
    expected_crc = read_le32(record + 16);
    return (crc ^ 0xffffffffu) == expected_crc;
}

bool facial_validate_pc_control(const uint8_t *datagram, size_t byte_count)
{
    size_t payload_bytes;
    if (datagram == NULL || byte_count < 14u ||
        read_le16(datagram) != FACIAL_PC_CONTROL_MAGIC ||
        datagram[2] != FACIAL_PROTOCOL_VERSION ||
        (datagram[4] & (uint8_t)~0x03u) != 0u) {
        return false;
    }
    payload_bytes = read_le16(datagram + 10);
    return payload_bytes <= 48u && byte_count == payload_bytes + 14u &&
        facial_crc16_ccitt_false(datagram, byte_count - 2u) ==
        read_le16(datagram + byte_count - 2u);
}
