#pragma once

#include <cstdint>

constexpr std::uint32_t DMAC_MAX_TRANSFER_SIZE = 4092U;
constexpr std::uint32_t DMAC_CHANNEL_ACTIVE_OFFSET = 17U;
constexpr std::uint32_t DMAC_CHANNEL_HALT_OFFSET = 18U;

enum DMAC_ChannelNumTypeDef : std::uint32_t { DMAC_CHANNEL0 = 0U, DMAC_CHANNEL1 = 1U };
enum DMAC_AddrIncTypeDef : std::uint32_t { DMAC_ADDR_INCR_OFF = 0U, DMAC_ADDR_INCR_ON = 1U };
enum DMAC_WidthTypeDef : std::uint32_t { DMAC_WIDTH_8_BIT = 0U, DMAC_WIDTH_32_BIT = 2U };
enum DMAC_BurstTypeDef : std::uint32_t { DMAC_BURST_1 = 0U };
enum DMAC_FlowControlTypeDef : std::uint32_t { DMAC_MEM_TO_MEM_DMA_CTRL = 0U, DMAC_MEM_TO_PERIPHERAL_PERIPHERAL_CTRL = 5U };

struct DMAC_ChannelTypeDef {
    std::uint32_t SrcAddr = 0U;
    std::uint32_t DstAddr = 0U;
    std::uint32_t LLI = 0U;
    std::uint32_t Control = 0U;
    std::uint32_t Configuration = 0U;
};
struct DMAC_TypeDef {
    std::uint32_t       EnabledChannels = 0U;
    std::uint32_t       IntTCStatus = 0U;
    std::uint32_t       IntErrorStatus = 0U;
    DMAC_ChannelTypeDef Channels[8] {};
};

extern DMAC_TypeDef sdk_test_dmac;
#define DMAC0 (&sdk_test_dmac)

extern "C" {
void          DMAC_Init(void);
void          DMAC_Config(DMAC_ChannelNumTypeDef  channel,
                          std::uint32_t           srcAddr,
                          std::uint32_t           dstAddr,
                          DMAC_AddrIncTypeDef     srcIncr,
                          DMAC_AddrIncTypeDef     dstIncr,
                          DMAC_WidthTypeDef       srcWidth,
                          DMAC_WidthTypeDef       dstWidth,
                          DMAC_BurstTypeDef       srcBurst,
                          DMAC_BurstTypeDef       dstBurst,
                          std::uint32_t           transferSize,
                          DMAC_FlowControlTypeDef transferType,
                          std::uint32_t           srcPeripheral,
                          std::uint32_t           dstPeripheral);
void          DMAC_DisableChannel(DMAC_ChannelNumTypeDef channel);
bool          DMAC_IsEnabledChannel(DMAC_ChannelNumTypeDef channel);
bool          DMAC_IsChannelMaskedIntErrorActive(DMAC_ChannelNumTypeDef channel);
bool          DMAC_IsChannelMaskedIntTCActive(DMAC_ChannelNumTypeDef channel);
void          DMAC_ClearChannelIntError(DMAC_ChannelNumTypeDef channel);
void          DMAC_ClearChannelIntTC(DMAC_ChannelNumTypeDef channel);
void          DMAC_SetConfiguration(DMAC_ChannelNumTypeDef channel, std::uint32_t configuration);
std::uint32_t DMAC_GetConfiguration(DMAC_ChannelNumTypeDef channel);
}
