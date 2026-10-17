#pragma once

#include <cstdint>

struct CRC_TypeDef {
    std::uint32_t DR = 0U;
    std::uint32_t CR = 0U;
    std::uint32_t INIT = 0xFFFFFFFFU;
    std::uint32_t POL = 0U;
};

extern CRC_TypeDef sdk_test_crc0;
#define CRC0 (&sdk_test_crc0)

constexpr std::uint32_t CRC_CR_POLY32 = 0U;
constexpr std::uint32_t CRC_CR_REV_IN_BYTE = 1U << 5U;
constexpr std::uint32_t CRC_CR_REV_OUT_BIT = 1U << 7U;
constexpr std::uint32_t CRC_CR_LITTLE_ENDIAN = 1U << 8U;

extern "C" {
void          CRC_SetPolySize(CRC_TypeDef* crc, std::uint32_t value);
void          CRC_SetReverseInput(CRC_TypeDef* crc, std::uint32_t value);
void          CRC_SetOutputDataReverseMode(CRC_TypeDef* crc, std::uint32_t value);
void          CRC_SetEndian(CRC_TypeDef* crc, std::uint32_t value);
void          CRC_SetInitData(CRC_TypeDef* crc, std::uint32_t value);
void          CRC_SetPolyCoef(CRC_TypeDef* crc, std::uint32_t value);
void          CRC_ResetData(CRC_TypeDef* crc);
void          CRC_FeedData8(CRC_TypeDef* crc, std::uint8_t value);
std::uint32_t CRC_ReadData32(CRC_TypeDef* crc);
}
