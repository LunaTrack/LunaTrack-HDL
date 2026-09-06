#ifndef FACIAL_V2_TRANSPORT_PROTOCOL_H
#define FACIAL_V2_TRANSPORT_PROTOCOL_H

/*
 * Wire-format contract shared by AG32 firmware, ESP32-C5 firmware, and the
 * PC receiver.  This header intentionally has no AGM SDK dependency.
 */

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define CAMERA_TRANSPORT_MAGIC             0xC532u
#define CAMERA_TRANSPORT_VERSION           1u
#define CAMERA_TRANSPORT_STREAM_COUNT      3u
#define CAMERA_TRANSPORT_CHUNK_BYTES       1400u
#define CAMERA_TRANSPORT_HEADER_BYTES      20u
#define CAMERA_TRANSPORT_RECORD_BYTES      \
    (CAMERA_TRANSPORT_HEADER_BYTES + CAMERA_TRANSPORT_CHUNK_BYTES)
#define CAMERA_TRANSPORT_UDP_MAX_PAYLOAD   CAMERA_TRANSPORT_RECORD_BYTES

/* ESP-IDF SPI Slave HD QIO commands used by the AG32 master. */
#define CAMERA_TRANSPORT_SPI_WRDMA_CMD     0xA3u
#define CAMERA_TRANSPORT_SPI_WRDONE_CMD    0x07u

/* First 16 bytes precede the CRC-32/IEEE field.  Multibyte values are LE. */
#define CAMERA_TRANSPORT_METADATA_BYTES    16u
#define CAMERA_TRANSPORT_CRC_OFFSET        16u

/* Byte 14 is the frame ID of the frame occupying the start of this chunk.
 * Byte 15 reports only events observable from the sampled GPIO.  A frame may
 * start in the remainder of a chunk after its predecessor ends; that exact
 * condition is inferred by the decoder from the Rice stream. */
#define CAMERA_CHUNK_FLAG_FRAME_END        0x01u
#define CAMERA_CHUNK_FLAG_CAPTURE_START    0x02u
#define CAMERA_CHUNK_FLAGS_VALID           \
    (CAMERA_CHUNK_FLAG_FRAME_END | CAMERA_CHUNK_FLAG_CAPTURE_START)

#if defined(__GNUC__)
#define CAMERA_TRANSPORT_PACKED __attribute__((packed))
#else
#define CAMERA_TRANSPORT_PACKED
#endif

typedef struct CAMERA_TRANSPORT_PACKED {
    uint16_t magic;
    uint8_t version;
    uint8_t stream_id;
    uint16_t capture_epoch;
    uint16_t flags;
    uint32_t sequence;
    uint16_t payload_bytes;
    uint8_t frame_id;
    uint8_t frame_flags;
    uint32_t crc32_ieee;
} camera_transport_header_t;

typedef char camera_transport_header_must_be_20_bytes[
    sizeof(camera_transport_header_t) == CAMERA_TRANSPORT_HEADER_BYTES ? 1 : -1];

typedef enum {
    CAMERA_CONTROL_HELLO = 0x01,
    CAMERA_CONTROL_STATUS = 0x02,
    CAMERA_CONTROL_CONFIGURE_CAPTURE = 0x03,
    CAMERA_CONTROL_START_CAPTURE = 0x04,
    CAMERA_CONTROL_STOP_CAPTURE = 0x05,
    CAMERA_CONTROL_RESTART_CAPTURE = 0x06,
    /* Reserved for the separately designed AG32-over-C5 OTA phase. */
    CAMERA_CONTROL_OTA_STATUS = 0x20,
    CAMERA_CONTROL_ACK = 0x80,
    CAMERA_CONTROL_NACK = 0x81,
    CAMERA_CONTROL_EPOCH_STARTED = 0x82,
} camera_control_type_t;

#define CAMERA_CONTROL_VERSION             1u
#define CAMERA_CONTROL_MAX_PAYLOAD          48u
#define CAMERA_CONTROL_MIN_DECODED_BYTES    8u

uint16_t camera_transport_read_le16(const uint8_t *src);
uint32_t camera_transport_read_le32(const uint8_t *src);
void camera_transport_write_le16(uint8_t *dst, uint16_t value);
void camera_transport_write_le32(uint8_t *dst, uint32_t value);

/* CRC-32/ISO-HDLC ("CRC-32/IEEE"), init/xorout 0xffffffff, reflected. */
uint32_t camera_transport_crc32_ieee(const void *data, size_t bytes);
uint32_t camera_transport_crc32_ieee_update(uint32_t running_crc,
                                            const void *data, size_t bytes);
uint32_t camera_transport_crc32_ieee_finish(uint32_t running_crc);

/* CRC-16/CCITT-FALSE, used by COBS-framed control messages. */
uint16_t camera_transport_crc16_ccitt(const void *data, size_t bytes);

void camera_transport_build_header(camera_transport_header_t *header,
                                   uint8_t stream_id,
                                   uint16_t capture_epoch,
                                   uint16_t flags,
                                   uint32_t sequence,
                                   uint8_t frame_id,
                                   uint8_t frame_flags,
                                   const uint8_t *payload,
                                   uint16_t payload_bytes);

bool camera_transport_validate_record(const uint8_t *record, size_t record_bytes);

#endif
