#ifndef FACIAL_PROTOCOL_H
#define FACIAL_PROTOCOL_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define FACIAL_RECORD_BYTES 1420u
#define FACIAL_HEADER_BYTES 20u
#define FACIAL_CHUNK_BYTES 1400u
#define FACIAL_RECORD_MAGIC 0xC532u
#define FACIAL_PROTOCOL_VERSION 1u
#define FACIAL_PC_CONTROL_MAGIC 0xC543u

uint16_t facial_crc16_ccitt_false(const uint8_t *bytes, size_t byte_count);
uint32_t facial_crc32_ieee(const uint8_t *bytes, size_t byte_count);
size_t facial_cobs_encode(const uint8_t *input, size_t input_bytes,
                          uint8_t *output, size_t output_capacity);
bool facial_cobs_decode(const uint8_t *input, size_t input_bytes,
                        uint8_t *output, size_t output_capacity,
                        size_t *output_bytes);
bool facial_validate_record(const uint8_t *record, size_t byte_count);
bool facial_validate_pc_control(const uint8_t *datagram, size_t byte_count);

#endif
