#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "facial_protocol.h"

int main(void)
{
    uint8_t control[] = {
        0x43u, 0xc5u, 1u, 6u, 0u, 1u, 0x40u, 0x30u,
        0x20u, 0x10u, 2u, 0u, 0xaau, 0x55u, 0xe8u, 0x32u
    };
    uint8_t record[FACIAL_RECORD_BYTES] = {0};
    uint8_t crc_bytes[16u + FACIAL_CHUNK_BYTES];
    const uint8_t uart_encoded[] = {
        0x06u, 0x01u, 0x06u, 0x34u, 0x12u, 0x02u, 0x05u, 0xaau, 0x55u, 0xb1u, 0xabu
    };
    const uint8_t uart_decoded[] = {
        0x01u, 0x06u, 0x34u, 0x12u, 0x02u, 0x00u, 0xaau, 0x55u, 0xb1u, 0xabu
    };
    uint8_t cobs_output[sizeof(uart_encoded)];
    size_t cobs_bytes;
    size_t index;

    assert(facial_crc32_ieee((const uint8_t *)"123456789", 9u) == 0xcbf43926u);
    assert(facial_crc16_ccitt_false((const uint8_t *)"123456789", 9u) == 0x29b1u);
    assert(facial_validate_pc_control(control, sizeof(control)));
    control[12] ^= 1u;
    assert(!facial_validate_pc_control(control, sizeof(control)));
    assert(facial_cobs_decode(uart_encoded, sizeof(uart_encoded), cobs_output,
                              sizeof(cobs_output), &cobs_bytes));
    assert(cobs_bytes == sizeof(uart_decoded));
    assert(memcmp(cobs_output, uart_decoded, sizeof(uart_decoded)) == 0);
    assert(facial_cobs_encode(uart_decoded, sizeof(uart_decoded), cobs_output,
                              sizeof(cobs_output)) == sizeof(uart_encoded));
    assert(memcmp(cobs_output, uart_encoded, sizeof(uart_encoded)) == 0);

    record[0] = 0x32u; record[1] = 0xc5u; record[2] = 1u; record[3] = 2u;
    record[4] = 0x34u; record[5] = 0x12u;
    record[8] = 0xefu; record[9] = 0xcdu; record[10] = 0xabu; record[11] = 0x89u;
    record[12] = 0x78u; record[13] = 0x05u; record[14] = 4u; record[15] = 3u;
    for (index = 0u; index < FACIAL_CHUNK_BYTES; ++index) {
        record[FACIAL_HEADER_BYTES + index] = (uint8_t)index;
    }
    memcpy(crc_bytes, record, 16u);
    memcpy(crc_bytes + 16u, record + FACIAL_HEADER_BYTES, FACIAL_CHUNK_BYTES);
    {
        uint32_t crc = facial_crc32_ieee(crc_bytes, sizeof(crc_bytes));
        assert(crc == 0x73ee1b2du);
        record[16] = (uint8_t)crc; record[17] = (uint8_t)(crc >> 8);
        record[18] = (uint8_t)(crc >> 16); record[19] = (uint8_t)(crc >> 24);
    }
    assert(facial_validate_record(record, sizeof(record)));
    puts("c5 protocol self-test: pass");
    return 0;
}
