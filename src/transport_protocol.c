#include "transport_protocol.h"

uint16_t camera_transport_read_le16(const uint8_t *src)
{
    return (uint16_t)src[0] | ((uint16_t)src[1] << 8);
}

uint32_t camera_transport_read_le32(const uint8_t *src)
{
    return (uint32_t)src[0] |
           ((uint32_t)src[1] << 8) |
           ((uint32_t)src[2] << 16) |
           ((uint32_t)src[3] << 24);
}

void camera_transport_write_le16(uint8_t *dst, uint16_t value)
{
    dst[0] = (uint8_t)value;
    dst[1] = (uint8_t)(value >> 8);
}

void camera_transport_write_le32(uint8_t *dst, uint32_t value)
{
    dst[0] = (uint8_t)value;
    dst[1] = (uint8_t)(value >> 8);
    dst[2] = (uint8_t)(value >> 16);
    dst[3] = (uint8_t)(value >> 24);
}

uint32_t camera_transport_crc32_ieee_update(uint32_t running_crc,
                                            const void *data, size_t bytes)
{
    const uint8_t *src = (const uint8_t *)data;
    uint32_t crc = running_crc;

    while (bytes-- != 0u) {
        crc ^= *src++;
        for (unsigned int bit = 0; bit < 8u; ++bit) {
            crc = (crc >> 1) ^ ((crc & 1u) ? 0xEDB88320u : 0u);
        }
    }
    return crc;
}

uint32_t camera_transport_crc32_ieee_finish(uint32_t running_crc)
{
    return running_crc ^ 0xFFFFFFFFu;
}

uint32_t camera_transport_crc32_ieee(const void *data, size_t bytes)
{
    return camera_transport_crc32_ieee_finish(
        camera_transport_crc32_ieee_update(0xFFFFFFFFu, data, bytes));
}

uint16_t camera_transport_crc16_ccitt(const void *data, size_t bytes)
{
    const uint8_t *src = (const uint8_t *)data;
    uint16_t crc = 0xFFFFu;

    while (bytes-- != 0u) {
        crc ^= (uint16_t)*src++ << 8;
        for (unsigned int bit = 0; bit < 8u; ++bit) {
            crc = (uint16_t)((crc << 1) ^ ((crc & 0x8000u) ? 0x1021u : 0u));
        }
    }
    return crc;
}

void camera_transport_build_header(camera_transport_header_t *header,
                                   uint8_t stream_id,
                                   uint16_t capture_epoch,
                                   uint16_t flags,
                                   uint32_t sequence,
                                   uint8_t frame_id,
                                   uint8_t frame_flags,
                                   const uint8_t *payload,
                                   uint16_t payload_bytes)
{
    uint8_t *raw = (uint8_t *)header;
    uint32_t crc;

    camera_transport_write_le16(raw + 0, CAMERA_TRANSPORT_MAGIC);
    raw[2] = CAMERA_TRANSPORT_VERSION;
    raw[3] = stream_id;
    camera_transport_write_le16(raw + 4, capture_epoch);
    camera_transport_write_le16(raw + 6, flags);
    camera_transport_write_le32(raw + 8, sequence);
    camera_transport_write_le16(raw + 12, payload_bytes);
    raw[14] = frame_id;
    raw[15] = frame_flags;

    crc = camera_transport_crc32_ieee_update(0xFFFFFFFFu, raw,
                                               CAMERA_TRANSPORT_METADATA_BYTES);
    crc = camera_transport_crc32_ieee_update(crc, payload, payload_bytes);
    camera_transport_write_le32(raw + CAMERA_TRANSPORT_CRC_OFFSET,
                                camera_transport_crc32_ieee_finish(crc));
}

bool camera_transport_validate_record(const uint8_t *record, size_t record_bytes)
{
    uint16_t payload_bytes;
    uint32_t expected_crc;
    uint32_t actual_crc;

    if (record_bytes < CAMERA_TRANSPORT_HEADER_BYTES ||
        camera_transport_read_le16(record + 0) != CAMERA_TRANSPORT_MAGIC ||
        record[2] != CAMERA_TRANSPORT_VERSION ||
        record[3] >= CAMERA_TRANSPORT_STREAM_COUNT ||
        (record[15] & (uint8_t)~CAMERA_CHUNK_FLAGS_VALID) != 0u) {
        return false;
    }

    payload_bytes = camera_transport_read_le16(record + 12);
    if (payload_bytes != CAMERA_TRANSPORT_CHUNK_BYTES ||
        record_bytes != CAMERA_TRANSPORT_HEADER_BYTES + payload_bytes) {
        return false;
    }

    expected_crc = camera_transport_read_le32(record + CAMERA_TRANSPORT_CRC_OFFSET);
    actual_crc = camera_transport_crc32_ieee_update(0xFFFFFFFFu, record,
                                                      CAMERA_TRANSPORT_METADATA_BYTES);
    actual_crc = camera_transport_crc32_ieee_update(actual_crc,
                                                      record + CAMERA_TRANSPORT_HEADER_BYTES,
                                                      payload_bytes);
    return expected_crc == camera_transport_crc32_ieee_finish(actual_crc);
}
