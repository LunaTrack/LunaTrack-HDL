#include <algorithm>
#include <array>
#include <cassert>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <unordered_map>

#include "crc.h"
#include "dmac.h"
#include "interrupt.h"
#include "spi.h"
#include "transport/internal/transport_backend.hpp"
#include "transport/protocol/protocol_codec.hpp"
#include "uart.h"

CRC_TypeDef sdk_test_crc0{};
DMAC_TypeDef sdk_test_dmac{};
SPI_TypeDef sdk_test_spi1{};
UART_TypeDef sdk_test_uart1{};

namespace {

enum class FakeDmaMode {
    COMPLETE,
    STUCK
};

FakeDmaMode dma_mode = FakeDmaMode::COMPLETE;
bool halt_clears_active = false;
bool corrupt_dma_bytes = false;
std::unordered_map<std::uint32_t, const volatile void*> dma_addresses;
std::uint32_t next_dma_address = 1U;
std::uint32_t dma_config_count = 0U;
std::uint32_t crc_reset_count = 0U;
std::uint32_t crc_read_count = 0U;
std::uint32_t halt_active_clear_with_enable_count = 0U;
std::uint64_t fake_cycles = 0U;
const std::uint8_t* last_dma_source = nullptr;
std::uint32_t last_dma_bytes = 0U;
std::array<std::uint8_t, 4092U> last_dma_consumed{};

std::uint32_t channel_bit(DMAC_ChannelNumTypeDef channel) {
    return 1U << static_cast<std::uint32_t>(channel);
}

void set_channel_active(DMAC_ChannelNumTypeDef channel, bool active) {
    const std::uint32_t mask = 1U << DMAC_CHANNEL_ACTIVE_OFFSET;
    if (active) sdk_test_dmac.Channels[channel].Configuration |= mask;
    else sdk_test_dmac.Channels[channel].Configuration &= ~mask;
}

void consume_dma_source() {
    assert(last_dma_source != nullptr);
    assert(last_dma_bytes <= last_dma_consumed.size());
    std::memcpy(last_dma_consumed.data(), last_dma_source, last_dma_bytes);
    for (std::uint32_t index = 0U; index < last_dma_bytes; ++index) {
        const std::uint8_t byte = index == 0U && corrupt_dma_bytes
            ? static_cast<std::uint8_t>(last_dma_source[index] ^ 1U)
            : last_dma_source[index];
        CRC_FeedData8(CRC0, byte);
    }
}

void complete_stuck_dma() {
    assert(DMAC_IsEnabledChannel(DMAC_CHANNEL1));
    consume_dma_source();
    sdk_test_dmac.EnabledChannels &= ~channel_bit(DMAC_CHANNEL1);
    set_channel_active(DMAC_CHANNEL1, false);
    sdk_test_dmac.IntTCStatus |= channel_bit(DMAC_CHANNEL1);
}

void finish_stuck_dma_with_enabled_channel() {
    assert(DMAC_IsEnabledChannel(DMAC_CHANNEL1));
    consume_dma_source();
    set_channel_active(DMAC_CHANNEL1, false);
    sdk_test_dmac.IntTCStatus |= channel_bit(DMAC_CHANNEL1);
}

void assert_qualification(
    ft::transport::internal::TransportBackend& backend,
    const std::uint8_t* data,
    std::size_t bytes
) {
    const std::uint32_t expected =
        ft::transport::protocol::ProtocolCodec::crc32_ieee(data, bytes);
    std::uint32_t actual = 0xA5A5A5A5U;
    assert(backend.crc32_qualification(data, bytes, actual));
    assert(actual == expected);
}

bool qualify_with_temporary_stack_input(
    ft::transport::internal::TransportBackend& backend,
    const std::array<std::uint8_t, 37U>& expected,
    const std::uint8_t*& caller_pointer,
    std::uint32_t& actual
) {
    std::array<std::uint8_t, 39U> stack_input{};
    std::copy(expected.begin(), expected.end(), stack_input.begin() + 1);
    caller_pointer = stack_input.data() + 1U;
    return backend.crc32_qualification(
        caller_pointer,
        expected.size(),
        actual
    );
}

}  // namespace

std::uint32_t sdk_transport_test_address32(const volatile void* pointer) {
    const std::uint32_t address = next_dma_address++;
    dma_addresses.emplace(address, pointer);
    return address;
}

extern "C" {

void SYS_EnableAPBClock(std::uint32_t) {}
void GPIO_SetInput(std::uint32_t, std::uint32_t) {}
void GPIO_SetOutput(std::uint32_t, std::uint32_t) {}
void GPIO_SetLow(std::uint32_t, std::uint32_t) {}
void GPIO_SetHigh(std::uint32_t, std::uint32_t) {}
void GPIO_IntConfig(std::uint32_t, std::uint32_t, std::uint32_t) {}
void GPIO_ClearInt(std::uint32_t, std::uint32_t) {}
void GPIO_EnableInt(std::uint32_t, std::uint32_t) {}
std::uint32_t GPIO_GetValue(std::uint32_t, std::uint32_t) { return 0U; }

void CRC_SetPolySize(CRC_TypeDef* crc, std::uint32_t value) {
    crc->CR = (crc->CR & ~0x18U) | value;
}
void CRC_SetReverseInput(CRC_TypeDef* crc, std::uint32_t value) {
    crc->CR = (crc->CR & ~(3U << 5U)) | value;
}
void CRC_SetOutputDataReverseMode(CRC_TypeDef* crc, std::uint32_t value) {
    crc->CR = (crc->CR & ~(1U << 7U)) | value;
}
void CRC_SetEndian(CRC_TypeDef* crc, std::uint32_t value) {
    crc->CR = (crc->CR & ~(1U << 8U)) | value;
}
void CRC_SetInitData(CRC_TypeDef* crc, std::uint32_t value) {
    crc->INIT = value;
}
void CRC_SetPolyCoef(CRC_TypeDef* crc, std::uint32_t value) {
    crc->POL = value;
}
void CRC_ResetData(CRC_TypeDef* crc) {
    crc->DR = crc->INIT;
    ++crc_reset_count;
}
void CRC_FeedData8(CRC_TypeDef* crc, std::uint8_t value) {
    crc->DR ^= value;
    for (unsigned int bit = 0U; bit < 8U; ++bit) {
        crc->DR = (crc->DR >> 1U) ^
            ((crc->DR & 1U) != 0U ? 0xEDB88320U : 0U);
    }
}
std::uint32_t CRC_ReadData32(CRC_TypeDef* crc) {
    ++crc_read_count;
    return crc->DR ^ 0xFFFFFFFFU;
}

void DMAC_Init(void) {
    sdk_test_dmac = {};
}
void DMAC_Config(
    DMAC_ChannelNumTypeDef channel,
    std::uint32_t srcAddr,
    std::uint32_t dstAddr,
    DMAC_AddrIncTypeDef,
    DMAC_AddrIncTypeDef,
    DMAC_WidthTypeDef,
    DMAC_WidthTypeDef,
    DMAC_BurstTypeDef,
    DMAC_BurstTypeDef,
    std::uint32_t transferSize,
    DMAC_FlowControlTypeDef,
    std::uint32_t,
    std::uint32_t
) {
    ++dma_config_count;
    DMAC_ChannelTypeDef& state = sdk_test_dmac.Channels[channel];
    state.SrcAddr = srcAddr;
    state.DstAddr = dstAddr;
    state.Control = transferSize;
    state.Configuration = 1U | (1U << DMAC_CHANNEL_ACTIVE_OFFSET);
    sdk_test_dmac.EnabledChannels |= channel_bit(channel);
    if (channel != DMAC_CHANNEL1) return;

    const auto source_address = dma_addresses.find(srcAddr);
    assert(source_address != dma_addresses.end());
    last_dma_source = const_cast<const std::uint8_t*>(
        reinterpret_cast<const volatile std::uint8_t*>(source_address->second)
    );
    last_dma_bytes = transferSize;
    if (dma_mode == FakeDmaMode::COMPLETE) {
        consume_dma_source();
        sdk_test_dmac.EnabledChannels &= ~channel_bit(channel);
        set_channel_active(channel, false);
        sdk_test_dmac.IntTCStatus |= channel_bit(channel);
    }
}
void DMAC_DisableChannel(DMAC_ChannelNumTypeDef channel) {
    sdk_test_dmac.EnabledChannels &= ~channel_bit(channel);
    sdk_test_dmac.Channels[channel].Configuration &= ~1U;
    if (channel == DMAC_CHANNEL1) last_dma_source = nullptr;
}
bool DMAC_IsEnabledChannel(DMAC_ChannelNumTypeDef channel) {
    return (sdk_test_dmac.EnabledChannels & channel_bit(channel)) != 0U;
}
bool DMAC_IsChannelMaskedIntErrorActive(DMAC_ChannelNumTypeDef channel) {
    return (sdk_test_dmac.IntErrorStatus & channel_bit(channel)) != 0U;
}
bool DMAC_IsChannelMaskedIntTCActive(DMAC_ChannelNumTypeDef channel) {
    return (sdk_test_dmac.IntTCStatus & channel_bit(channel)) != 0U;
}
void DMAC_ClearChannelIntError(DMAC_ChannelNumTypeDef channel) {
    sdk_test_dmac.IntErrorStatus &= ~channel_bit(channel);
}
void DMAC_ClearChannelIntTC(DMAC_ChannelNumTypeDef channel) {
    sdk_test_dmac.IntTCStatus &= ~channel_bit(channel);
}
void DMAC_SetConfiguration(
    DMAC_ChannelNumTypeDef channel,
    std::uint32_t configuration
) {
    const std::uint32_t active =
        sdk_test_dmac.Channels[channel].Configuration &
        (1U << DMAC_CHANNEL_ACTIVE_OFFSET);
    sdk_test_dmac.Channels[channel].Configuration =
        (configuration & ~(1U << DMAC_CHANNEL_ACTIVE_OFFSET)) | active;
    if (channel == DMAC_CHANNEL1 && halt_clears_active &&
        (configuration & (1U << DMAC_CHANNEL_HALT_OFFSET)) != 0U) {
        set_channel_active(channel, false);
        if (DMAC_IsEnabledChannel(channel)) {
            ++halt_active_clear_with_enable_count;
        }
    }
}
std::uint32_t DMAC_GetConfiguration(DMAC_ChannelNumTypeDef channel) {
    return sdk_test_dmac.Channels[channel].Configuration;
}

void INT_EnableIRQ(std::uint32_t, std::uint32_t) {}
void INT_EnableIntGlobal(void) {}
void INT_DisableIntGlobal(void) {}
std::uint32_t sdk_test_read_csr(std::uint32_t csr) {
    if (csr == mstatus) return MSTATUS_MIE;
    if (csr == mcycle) {
        fake_cycles += 100000U;
        return static_cast<std::uint32_t>(fake_cycles);
    }
    if (csr == mcycleh) {
        return static_cast<std::uint32_t>(fake_cycles >> 32U);
    }
    return 0U;
}
std::uint32_t UTIL_McycleToUs(std::uint64_t cycles) {
    return static_cast<std::uint32_t>(cycles / 100U);
}

void SPI_Init(SPI_TypeDef*, std::uint32_t) {}
void SPI_SetPhaseCtrl(
    SPI_TypeDef*,
    SPI_PhaseNumberTypeDef,
    std::uint32_t,
    std::uint32_t,
    std::uint32_t
) {}
void SPI_SetPhaseData(
    SPI_TypeDef* spi,
    SPI_PhaseNumberTypeDef phase,
    std::uint32_t value
) {
    spi->PHASE_DATA[phase] = value;
}
void SPI_Start(SPI_TypeDef*, std::uint32_t, std::uint32_t, std::uint32_t) {}
bool SPI_IsDone(SPI_TypeDef*) { return true; }
bool SPI_IsError(SPI_TypeDef*) { return false; }
void SPI_Reset(SPI_TypeDef*) {}
void SPI_DisableDMA(SPI_TypeDef*) {}

void UART_Init(
    UART_TypeDef*,
    std::uint32_t,
    std::uint32_t,
    std::uint32_t,
    std::uint32_t,
    std::uint32_t
) {}
std::uint32_t UART_ReceiveCh(UART_TypeDef*, unsigned char*, std::uint32_t) {
    return 0U;
}
bool UART_IsTxFifoFull(UART_TypeDef*) { return true; }

}  // extern "C"

int main() {
    using ft::transport::BackendPoll;
    using ft::transport::internal::TransportBackend;
    using ft::transport::internal::sdk_transport_backend;
    using ft::transport::protocol::ProtocolCodec;

    TransportBackend& backend = sdk_transport_backend();
    backend.initialize();

    std::uint32_t actual = 0xA5A5A5A5U;
    const std::uint32_t reads_before_empty = crc_read_count;
    const std::uint32_t dma_before_empty = dma_config_count;
    assert(backend.crc32_qualification(nullptr, 0U, actual));
    assert(actual == 0U);
    assert(crc_read_count == reads_before_empty);
    assert(dma_config_count == dma_before_empty);

    const std::array<std::uint8_t, 9U> check_vector{
        '1', '2', '3', '4', '5', '6', '7', '8', '9'
    };
    assert_qualification(backend, check_vector.data(), check_vector.size());
    actual = 0xA5A5A5A5U;
    corrupt_dma_bytes = true;
    assert(!backend.crc32_qualification(
        check_vector.data(), check_vector.size(), actual
    ));
    assert(actual == 0xA5A5A5A5U);
    corrupt_dma_bytes = false;

    std::array<std::uint8_t, 1402U> unaligned_payload{};
    for (std::size_t index = 0U; index < unaligned_payload.size(); ++index) {
        unaligned_payload[index] = static_cast<std::uint8_t>(index * 73U + 19U);
    }
    const std::uint8_t* unaligned_data = unaligned_payload.data() + 1U;
    const std::uint32_t before_unaligned = dma_config_count;
    assert_qualification(backend, unaligned_data, 1400U);
    assert(dma_config_count - before_unaligned == 6U);
    assert(last_dma_source != unaligned_data);

    assert_qualification(backend, unaligned_data, 1401U);
    assert(last_dma_source != unaligned_data);

    std::array<std::uint8_t, 16U> metadata{};
    std::array<std::uint8_t, 1400U> payload{};
    std::array<std::uint8_t, 1416U> wire_crc_input{};
    for (std::size_t index = 0U; index < metadata.size(); ++index) {
        metadata[index] = static_cast<std::uint8_t>(0x80U + index);
    }
    for (std::size_t index = 0U; index < payload.size(); ++index) {
        payload[index] = static_cast<std::uint8_t>(index * 11U + 3U);
    }
    std::copy(metadata.begin(), metadata.end(), wire_crc_input.begin());
    std::copy(payload.begin(), payload.end(), wire_crc_input.begin() + 16U);

    std::uint32_t record_crc = 0U;
    const std::uint32_t before_record = dma_config_count;
    backend.start_crc(
        metadata.data(), metadata.size(), payload.data(), payload.size()
    );
    assert(backend.poll_crc(record_crc) == BackendPoll::PENDING);
    assert(backend.poll_crc(record_crc) == BackendPoll::DONE);
    assert(record_crc == ProtocolCodec::crc32_ieee(
        wire_crc_input.data(), wire_crc_input.size()
    ));
    assert(dma_config_count - before_record == 2U);

    dma_mode = FakeDmaMode::STUCK;
    halt_clears_active = true;
    const std::uint32_t halt_active_clear_before =
        halt_active_clear_with_enable_count;
    backend.start_crc(
        metadata.data(), metadata.size(), payload.data(), payload.size()
    );
    assert(DMAC_IsEnabledChannel(DMAC_CHANNEL1));
    assert((DMAC_GetConfiguration(DMAC_CHANNEL1) &
            (1U << DMAC_CHANNEL_ACTIVE_OFFSET)) != 0U);
    assert(backend.cancel_crc());
    assert(!DMAC_IsEnabledChannel(DMAC_CHANNEL1));
    assert(halt_active_clear_with_enable_count == halt_active_clear_before + 1U);
    assert((DMAC_GetConfiguration(DMAC_CHANNEL1) &
            (1U << DMAC_CHANNEL_ACTIVE_OFFSET)) == 0U);
    assert(last_dma_source == nullptr);
    halt_clears_active = false;

    dma_mode = FakeDmaMode::STUCK;
    const std::uint32_t before_record_dma = dma_config_count;
    backend.start_crc(
        metadata.data(), metadata.size(), payload.data(), payload.size()
    );
    assert(dma_config_count == before_record_dma + 1U);
    assert(backend.poll_crc(record_crc) == BackendPoll::PENDING);
    const std::uint32_t reset_count_before_blocked_qualification =
        crc_reset_count;
    const std::uint32_t config_count_before_blocked_qualification =
        dma_config_count;
    assert(!backend.crc32_qualification(
        check_vector.data(), check_vector.size(), actual
    ));
    assert(crc_reset_count == reset_count_before_blocked_qualification);
    assert(dma_config_count == config_count_before_blocked_qualification);
    assert(!backend.cancel_crc());
    complete_stuck_dma();
    assert(backend.cancel_crc());

    std::array<std::uint8_t, 37U> expected_stack_bytes{};
    for (std::size_t index = 0U; index < expected_stack_bytes.size(); ++index) {
        expected_stack_bytes[index] = static_cast<std::uint8_t>(index ^ 0xB6U);
    }
    const std::uint8_t* caller_pointer = nullptr;
    actual = 0xA5A5A5A5U;
    const std::uint32_t before_stuck_qualification = dma_config_count;
    assert(!qualify_with_temporary_stack_input(
        backend,
        expected_stack_bytes,
        caller_pointer,
        actual
    ));
    assert(actual == 0xA5A5A5A5U);
    assert(dma_config_count == before_stuck_qualification + 1U);
    assert(last_dma_source != caller_pointer);
    assert(std::equal(
        expected_stack_bytes.begin(),
        expected_stack_bytes.end(),
        last_dma_source
    ));

    const std::uint32_t before_blocked_start = dma_config_count;
    backend.start_crc(nullptr, 0U, check_vector.data(), check_vector.size());
    assert(backend.poll_crc(record_crc) == BackendPoll::ERROR);
    assert(!backend.cancel_crc());
    assert(dma_config_count == before_blocked_start);

    std::array<std::uint8_t, 512U> stack_pressure{};
    stack_pressure.fill(0xE7U);
    assert(stack_pressure.front() == 0xE7U);
    finish_stuck_dma_with_enabled_channel();
    assert(DMAC_IsEnabledChannel(DMAC_CHANNEL1));
    assert((DMAC_GetConfiguration(DMAC_CHANNEL1) &
            (1U << DMAC_CHANNEL_ACTIVE_OFFSET)) == 0U);
    assert(std::equal(
        expected_stack_bytes.begin(),
        expected_stack_bytes.end(),
        last_dma_consumed.begin()
    ));

    dma_mode = FakeDmaMode::COMPLETE;
    assert_qualification(
        backend,
        expected_stack_bytes.data(),
        expected_stack_bytes.size()
    );
    assert(!DMAC_IsEnabledChannel(DMAC_CHANNEL1));
    assert(!backend.crc32_qualification(nullptr, 1U, actual));
    assert(!backend.crc32_qualification(
        check_vector.data(), 16385U, actual
    ));

    std::puts("SDK CRC qualification host register-stub tests passed");
    return 0;
}
