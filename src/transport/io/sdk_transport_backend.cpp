#include "transport/internal/transport_backend.hpp"

#include <array>
#include <board.h>
#include <crc.h>
#include <dmac.h>
#include <interrupt.h>
#include <peripherals.h>
#include <spi.h>
#include <uart.h>
#include <util.h>

#include "transport/protocol/protocol_codec.hpp"

#if defined(FT_CRC_BACKEND_HOST_TEST)
std::uint32_t sdk_transport_test_address32(const volatile void* pointer);
#endif

namespace ft::transport::internal {
namespace {

constexpr std::uint8_t           GPIO4_INPUTS = GPIO4_CHUNK_MASK | GPIO4_CAPTURE_STATUS;
constexpr std::uint8_t           GPIO9_INPUTS = GPIO9_AHB_OVF;
constexpr DMAC_ChannelNumTypeDef SPI_DMA_CHANNEL = DMAC_CHANNEL0;
constexpr DMAC_ChannelNumTypeDef CRC_DMA_CHANNEL = DMAC_CHANNEL1;
constexpr std::uint32_t CRC_HALT_TIMEOUT_US = 1000U;

template <typename Pointer> std::uint32_t address32(Pointer pointer) {
#if defined(FT_CRC_BACKEND_HOST_TEST)
    return sdk_transport_test_address32(reinterpret_cast<const volatile void*>(pointer));
#else
    return static_cast<std::uint32_t>(reinterpret_cast<std::uintptr_t>(pointer));
#endif
}

class SdkTransportBackend final : public TransportBackend {
public:
    void initialize() override {
        SYS_EnableAPBClock(APB_MASK_GPIO3);
        SYS_EnableAPBClock(APB_MASK_GPIO4);
        SYS_EnableAPBClock(APB_MASK_GPIO9);
        GPIO_SetInput(GPIO3, GPIO_BIT0);
        GPIO_SetInput(GPIO4, GPIO4_INPUTS);
        GPIO_SetInput(GPIO9, GPIO9_INPUTS);
        GPIO_SetLow(GPIO9, GPIO9_CAPTURE_CTRL);
        GPIO_SetOutput(GPIO9, GPIO9_CAPTURE_CTRL);
        GPIO_IntConfig(GPIO4, GPIO4_CHUNK_MASK, GPIO_INTMODE_BOTHEDGE);
        GPIO_ClearInt(GPIO4, GPIO4_CHUNK_MASK);
        GPIO_EnableInt(GPIO4, GPIO4_CHUNK_MASK);
        INT_EnableIRQ(GPIO4_IRQn, 1U);

        PERIPHERAL_ENABLE_ALL(SPI, 1);
        PERIPHERAL_ENABLE(UART, 1);
        PERIPHERAL_ENABLE(DMAC, 0);
        PERIPHERAL_CRC_ENABLE(CRC0);
        DMAC_Init();
        SPI_Init(SPI1, SPI_CTRL_SCLK_DIV8);
        UART_Init(UART1, UART_BAUDRATE_921600, UART_LCR_DATABITS_8, UART_LCR_STOPBITS_1, UART_LCR_PARITY_NONE, UART_LCR_FIFO_16);
        this->configure_crc();
        INT_EnableIntGlobal();
    }

    std::uint8_t gpio4_levels() const override {
        return GPIO_GetValue(GPIO4, GPIO4_INPUTS);
    }

    bool capture_status() const override {
        return (this->gpio4_levels() & GPIO4_CAPTURE_STATUS) != 0U;
    }

    bool ahb_overflow() const override {
        return (GPIO_GetValue(GPIO9, GPIO9_AHB_OVF) & GPIO9_AHB_OVF) != 0U;
    }

    bool c5_ready() const override {
        return (GPIO_GetValue(GPIO3, GPIO_BIT0) & GPIO_BIT0) != 0U;
    }

    void set_capture_ctrl(bool enabled) override {
        if (enabled) GPIO_SetHigh(GPIO9, GPIO9_CAPTURE_CTRL);
        else GPIO_SetLow(GPIO9, GPIO9_CAPTURE_CTRL);
    }

    void clear_gpio4_interrupt(std::uint8_t mask) override {
        GPIO_ClearInt(GPIO4, mask & GPIO4_CHUNK_MASK);
    }

    bool uart_receive(std::uint8_t& value) override {
        unsigned char received = 0U;
        if (UART_ReceiveCh(UART1, &received, 0U) == 0U) return false;
        value = received;
        return true;
    }

    std::size_t uart_send(const std::uint8_t* data, std::size_t bytes) override {
        std::size_t sent = 0U;
        while (sent < bytes && !UART_IsTxFifoFull(UART1)) {
            UART1->DR = data[sent++];
        }
        return sent;
    }

    std::uint32_t now_us() const override {
        // If the low word rolls between two CSR reads, the composed 64-bit
        // timestamp would jump by almost 2^32 cycles.  Retry the
        // high/low/high sequence until the sample is coherent.
        std::uint32_t high_before = 0U;
        std::uint32_t low = 0U;
        std::uint32_t high_after = 0U;
        do {
            high_before = read_csr(mcycleh);
            low = read_csr(mcycle);
            high_after = read_csr(mcycleh);
        } while (high_before != high_after);
        return UTIL_McycleToUs(((std::uint64_t) high_after << 32U) | low);
    }

    void start_crc(const std::uint8_t* metadata,
                   std::size_t         metadata_bytes,
                   const std::uint8_t* payload,
                   std::size_t         payload_bytes) override {
        this->enter_critical();
        if (this->crc_pending) {
            this->leave_critical();
            return;
        }
        if (this->crc_busy || !this->crc_channel_idle()) {
            this->crc_start_failed = true;
            this->crc_pending = true;
            this->leave_critical();
            return;
        }

        this->crc_busy = true;
        CRC_ResetData(CRC0);
        this->crc_payload = payload;
        this->crc_payload_bytes = payload_bytes;
        this->crc_pending = true;
        this->crc_start_failed = false;
        DMAC_ClearChannelIntError(CRC_DMA_CHANNEL);
        DMAC_ClearChannelIntTC(CRC_DMA_CHANNEL);
        this->crc_dma_phase = CrcDmaPhase::METADATA;
        this->start_crc_dma(metadata, metadata_bytes);
        this->leave_critical();
    }

    BackendPoll poll_crc(std::uint32_t& value) override {
        if (this->crc_start_failed) {
            this->crc_start_failed = false;
            this->crc_pending = false;
            return BackendPoll::ERROR;
        }
        if (!this->crc_pending || !this->crc_busy) return BackendPoll::ERROR;
        if (DMAC_IsChannelMaskedIntErrorActive(CRC_DMA_CHANNEL)) return BackendPoll::ERROR;
        if (!this->crc_channel_idle()) return BackendPoll::PENDING;
        if (this->crc_dma_phase == CrcDmaPhase::METADATA) {
            DMAC_ClearChannelIntTC(CRC_DMA_CHANNEL);
            this->start_crc_dma(this->crc_payload, this->crc_payload_bytes);
            this->crc_dma_phase = CrcDmaPhase::PAYLOAD;
            return BackendPoll::PENDING;
        }
        // CRC0 does not apply the IEEE final XOR in hardware, so the wire
        // value is the complement of the raw data register.
        value = CRC_ReadData32(CRC0) ^ 0xFFFFFFFFU;
        return this->finish_record_crc() ? BackendPoll::DONE : BackendPoll::PENDING;
    }

    bool start_wrdma(const std::uint8_t* header,
                     std::size_t         header_bytes,
                     const std::uint8_t* payload,
                     std::size_t         payload_bytes) override {
        if (this->wrdma_pending) return false;
        SPI_SetPhaseCtrl(SPI1, SPI_PHASE_0, SPI_PHASE_ACTION_TX, SPI_PHASE_MODE_SINGLE, 1U);
        SPI_SetPhaseData(SPI1, SPI_PHASE_0, SPI_WRDMA_COMMAND);
        SPI_SetPhaseCtrl(SPI1, SPI_PHASE_1, SPI_PHASE_ACTION_TX, SPI_PHASE_MODE_QUAD, 1U);
        SPI_SetPhaseData(SPI1, SPI_PHASE_1, 0U);
        for (std::uint8_t phase = SPI_PHASE_2; phase <= SPI_PHASE_6; ++phase) {
            const std::size_t offset = (phase - SPI_PHASE_2) * sizeof(std::uint32_t);
            const std::size_t remaining = header_bytes - offset;
            const std::size_t bytes = remaining < sizeof(std::uint32_t) ? remaining : sizeof(std::uint32_t);
            std::uint32_t     phase_data = 0U;
            for (std::size_t index = 0U; index < bytes; ++index) {
                phase_data |= (std::uint32_t) header[offset + index] << (index * 8U);
            }
            SPI_SetPhaseCtrl(
                SPI1, (SPI_PhaseNumberTypeDef) phase, SPI_PHASE_ACTION_TX, SPI_PHASE_MODE_QUAD, (std::uint32_t) bytes);
            SPI_SetPhaseData(SPI1, (SPI_PhaseNumberTypeDef) phase, phase_data);
        }
        SPI_SetPhaseCtrl(SPI1, SPI_PHASE_7, SPI_PHASE_ACTION_TX, SPI_PHASE_MODE_QUAD, (std::uint32_t) payload_bytes);
        DMAC_Config(SPI_DMA_CHANNEL,
                    address32(payload),
                    address32(&SPI1->PHASE_DATA[SPI_PHASE_7]),
                    DMAC_ADDR_INCR_ON,
                    DMAC_ADDR_INCR_OFF,
                    DMAC_WIDTH_32_BIT,
                    DMAC_WIDTH_32_BIT,
                    DMAC_BURST_1,
                    DMAC_BURST_1,
                    (std::uint32_t) (payload_bytes / sizeof(std::uint32_t)),
                    DMAC_MEM_TO_PERIPHERAL_PERIPHERAL_CTRL,
                    0U,
                    SPI_TX_DMA_REQ(SPI1));
        SPI_Start(SPI1, SPI_CTRL_PHASE_CNT8, SPI_CTRL_DMA_ON, SPI_INTERRUPT_OFF);
        this->wrdma_pending = true;
        return true;
    }

    BackendPoll poll_wrdma() override {
        if (!this->wrdma_pending) return BackendPoll::ERROR;
        if (!SPI_IsDone(SPI1)) return BackendPoll::PENDING;
        if (!this->halt_dma_if_idle(SPI_DMA_CHANNEL)) return BackendPoll::PENDING;
        const bool dma_error = DMAC_IsChannelMaskedIntErrorActive(SPI_DMA_CHANNEL);
        if (dma_error) DMAC_ClearChannelIntError(SPI_DMA_CHANNEL);
        DMAC_ClearChannelIntTC(SPI_DMA_CHANNEL);
        this->wrdma_pending = false;
        return SPI_IsError(SPI1) || dma_error ? BackendPoll::ERROR : BackendPoll::DONE;
    }

    bool cancel_crc() override {
        if (this->crc_start_failed) {
            this->crc_start_failed = false;
            this->crc_pending = false;
            return true;
        }
        if (!this->crc_busy) return true;
        if (!this->halt_crc_dma_until_idle()) return false;
        this->clear_crc_dma_status();
        this->crc_pending = false;
        this->crc_dma_phase = CrcDmaPhase::IDLE;
        this->crc_payload = nullptr;
        this->crc_payload_bytes = 0U;
        this->crc_busy = false;
        return true;
    }

    bool cancel_wrdma() override {
        SPI_DisableDMA(SPI1);
        if (!this->halt_dma_if_idle(SPI_DMA_CHANNEL)) return false;
        if (!SPI_IsDone(SPI1)) SPI_Reset(SPI1);
        DMAC_ClearChannelIntError(SPI_DMA_CHANNEL);
        DMAC_ClearChannelIntTC(SPI_DMA_CHANNEL);
        this->wrdma_pending = false;
        return true;
    }

    bool start_wrdone() override {
        if (this->wrdone_pending) return false;
        SPI_SetPhaseCtrl(SPI1, SPI_PHASE_0, SPI_PHASE_ACTION_TX, SPI_PHASE_MODE_SINGLE, 1U);
        SPI_SetPhaseData(SPI1, SPI_PHASE_0, SPI_WRDONE_COMMAND);
        SPI_Start(SPI1, SPI_CTRL_PHASE_CNT1, SPI_CTRL_DMA_OFF, SPI_INTERRUPT_OFF);
        this->wrdone_pending = true;
        return true;
    }

    BackendPoll poll_wrdone() override {
        if (!this->wrdone_pending) return BackendPoll::ERROR;
        if (!SPI_IsDone(SPI1)) return BackendPoll::PENDING;
        this->wrdone_pending = false;
        return SPI_IsError(SPI1) ? BackendPoll::ERROR : BackendPoll::DONE;
    }

    bool cancel_wrdone() override {
        if (!this->wrdone_pending) return true;
        if (!SPI_IsDone(SPI1)) SPI_Reset(SPI1);
        this->wrdone_pending = false;
        return true;
    }

    void enter_critical() override {
        if (this->critical_depth == 0U) {
            this->critical_mstatus = read_csr(mstatus);
        }
        ++this->critical_depth;
        INT_DisableIntGlobal();
    }

    void leave_critical() override {
        if (this->critical_depth == 0U) return;
        --this->critical_depth;
        if (this->critical_depth == 0U && (this->critical_mstatus & MSTATUS_MIE) != 0U) {
            INT_EnableIntGlobal();
        }
    }

private:
    enum class CrcDmaPhase : std::uint8_t { IDLE = 0U, METADATA = 1U, PAYLOAD = 2U };

    void start_crc_dma(const std::uint8_t* data, std::size_t bytes) {
        // Byte-wide DMA preserves the protocol's byte order for metadata and
        // payload.  The destination is the CRC data register.
        DMAC_Config(CRC_DMA_CHANNEL,
                    address32(data),
                    address32(&CRC0->DR),
                    DMAC_ADDR_INCR_ON,
                    DMAC_ADDR_INCR_OFF,
                    DMAC_WIDTH_8_BIT,
                    DMAC_WIDTH_8_BIT,
                    DMAC_BURST_1,
                    DMAC_BURST_1,
                    (std::uint32_t) bytes,
                    DMAC_MEM_TO_MEM_DMA_CTRL,
                    0U,
                    0U);
    }

    bool crc_channel_idle() const {
        return !DMAC_IsEnabledChannel(CRC_DMA_CHANNEL) && !this->crc_channel_active();
    }

    bool crc_channel_active() const {
        return (DMAC_GetConfiguration(CRC_DMA_CHANNEL) & (1U << DMAC_CHANNEL_ACTIVE_OFFSET)) != 0U;
    }

    bool halt_crc_dma_until_idle() {
        if (this->crc_channel_active()) {
            std::uint32_t configuration = DMAC_GetConfiguration(CRC_DMA_CHANNEL);
            configuration |= 1U << DMAC_CHANNEL_HALT_OFFSET;
            DMAC_SetConfiguration(CRC_DMA_CHANNEL, configuration);
            const std::uint32_t start_us = this->now_us();
            while (this->crc_channel_active()) {
                if (this->now_us() - start_us >= CRC_HALT_TIMEOUT_US) {
                    return false;
                }
            }
        }
        DMAC_DisableChannel(CRC_DMA_CHANNEL);
        const std::uint32_t start_us = this->now_us();
        while (!this->crc_channel_idle()) {
            if (this->now_us() - start_us >= CRC_HALT_TIMEOUT_US) {
                return false;
            }
        }
        return true;
    }

    void clear_crc_dma_status() {
        DMAC_ClearChannelIntError(CRC_DMA_CHANNEL);
        DMAC_ClearChannelIntTC(CRC_DMA_CHANNEL);
    }

    bool finish_record_crc() {
        if (!this->crc_channel_idle()) return false;
        this->clear_crc_dma_status();
        this->crc_pending = false;
        this->crc_dma_phase = CrcDmaPhase::IDLE;
        this->crc_payload = nullptr;
        this->crc_payload_bytes = 0U;
        this->crc_busy = false;
        return true;
    }

    bool halt_dma_if_idle(DMAC_ChannelNumTypeDef channel) {
        if (!DMAC_IsEnabledChannel(channel)) return true;
        std::uint32_t configuration = DMAC_GetConfiguration(channel);
        configuration |= (1U << DMAC_CHANNEL_HALT_OFFSET);
        DMAC_SetConfiguration(channel, configuration);
        if ((configuration & (1U << DMAC_CHANNEL_ACTIVE_OFFSET)) != 0U
            || (DMAC_GetConfiguration(channel) & (1U << DMAC_CHANNEL_ACTIVE_OFFSET)) != 0U) {
            return false;
        }
        DMAC_DisableChannel(channel);
        return !DMAC_IsEnabledChannel(channel);
    }

    void configure_crc() {
        CRC_SetPolySize(CRC0, CRC_CR_POLY32);
        CRC_SetReverseInput(CRC0, CRC_CR_REV_IN_BYTE);
        CRC_SetOutputDataReverseMode(CRC0, CRC_CR_REV_OUT_BIT);
        CRC_SetEndian(CRC0, CRC_CR_LITTLE_ENDIAN);
        CRC_SetInitData(CRC0, 0xFFFFFFFFU);
        CRC_SetPolyCoef(CRC0, 0x04C11DB7U);
    }

    bool                crc_pending = false;
    bool                crc_start_failed = false;
    bool                crc_busy = false;
    CrcDmaPhase         crc_dma_phase = CrcDmaPhase::IDLE;
    const std::uint8_t* crc_payload = nullptr;
    std::size_t         crc_payload_bytes = 0U;
    std::uint32_t critical_mstatus = 0U;
    std::uint32_t critical_depth = 0U;
    bool          wrdma_pending = false;
    bool          wrdone_pending = false;
};

} // namespace

TransportBackend& sdk_transport_backend() {
    static SdkTransportBackend backend;
    return backend;
}

} // namespace ft::transport::internal
