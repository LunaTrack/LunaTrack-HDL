#pragma once

#include <cstdint>

struct SPI_TypeDef {
    std::uint32_t PHASE_DATA[8] {};
};
extern SPI_TypeDef sdk_test_spi1;
#define SPI1 (&sdk_test_spi1)

enum SPI_PhaseNumberTypeDef : std::uint32_t {
    SPI_PHASE_0 = 0U,
    SPI_PHASE_1 = 1U,
    SPI_PHASE_2 = 2U,
    SPI_PHASE_3 = 3U,
    SPI_PHASE_4 = 4U,
    SPI_PHASE_5 = 5U,
    SPI_PHASE_6 = 6U,
    SPI_PHASE_7 = 7U
};
constexpr std::uint32_t SPI_PHASE_ACTION_TX = 0U;
constexpr std::uint32_t SPI_PHASE_MODE_SINGLE = 0U;
constexpr std::uint32_t SPI_PHASE_MODE_QUAD = 1U;
using SPI_SclkDivTypeDef = std::uint32_t;
constexpr std::uint32_t SPI_CTRL_SCLK_DIV_OFFSET = 12U;
constexpr std::uint32_t SPI_CTRL_PHASE_CNT1 = 1U;
constexpr std::uint32_t SPI_CTRL_PHASE_CNT2 = 2U;
constexpr std::uint32_t SPI_CTRL_PHASE_CNT8 = 8U;
constexpr std::uint32_t SPI_CTRL_DMA_OFF = 0U;
constexpr std::uint32_t SPI_CTRL_DMA_ON = 1U;
constexpr std::uint32_t SPI_INTERRUPT_OFF = 0U;
#define SPI_TX_DMA_REQ(spi) 0U

extern "C" {
void SPI_Init(SPI_TypeDef* spi, std::uint32_t config);
void SPI_SetPhaseCtrl(SPI_TypeDef*           spi,
                      SPI_PhaseNumberTypeDef phase,
                      std::uint32_t          action,
                      std::uint32_t          mode,
                      std::uint32_t          count);
void SPI_SetPhaseData(SPI_TypeDef* spi, SPI_PhaseNumberTypeDef phase, std::uint32_t value);
void SPI_Start(SPI_TypeDef* spi, std::uint32_t phase_count, std::uint32_t dma, std::uint32_t interrupt);
bool SPI_IsDone(SPI_TypeDef* spi);
bool SPI_IsError(SPI_TypeDef* spi);
void SPI_Reset(SPI_TypeDef* spi);
void SPI_DisableDMA(SPI_TypeDef* spi);
}
