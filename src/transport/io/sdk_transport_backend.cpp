#include "transport/internal/transport_backend.hpp"

#include <board.h>
#include <crc.h>
#include <dmac.h>
#include <interrupt.h>
#include <peripherals.h>
#include <spi.h>
#include <uart.h>
#include <util.h>

#include "transport/protocol/protocol_codec.hpp"

namespace ft::transport::internal {
namespace {

constexpr std::uint8_t k_gpio4_inputs =
    k_gpio4_chunk_mask | k_gpio4_capture_stopped;
constexpr std::uint8_t k_gpio9_inputs = k_gpio9_frame_snapshot_mask;
constexpr DMAC_ChannelNumTypeDef k_spi_dma_channel = DMAC_CHANNEL0;
constexpr DMAC_ChannelNumTypeDef k_crc_dma_channel = DMAC_CHANNEL1;

template <typename Pointer>
std::uint32_t address32(Pointer pointer) {
    return static_cast<std::uint32_t>(
        reinterpret_cast<std::uintptr_t>(pointer)
    );
}

class SdkTransportBackend final : public TransportBackend {
public:
    void initialize() override {
        SYS_EnableAPBClock(APB_MASK_GPIO3);
        SYS_EnableAPBClock(APB_MASK_GPIO4);
        SYS_EnableAPBClock(APB_MASK_GPIO9);
        GPIO_SetInput(GPIO3, GPIO_BIT0);
        GPIO_SetInput(GPIO4, k_gpio4_inputs);
        GPIO_SetInput(GPIO9, k_gpio9_inputs);
        GPIO_SetOutput(GPIO9, k_gpio9_cam_stabilized);
        GPIO_SetLow(GPIO9, k_gpio9_cam_stabilized);
        GPIO_IntConfig(GPIO4, k_gpio4_chunk_mask, GPIO_INTMODE_BOTHEDGE);
        GPIO_ClearInt(GPIO4, k_gpio4_chunk_mask);
        GPIO_EnableInt(GPIO4, k_gpio4_chunk_mask);
        INT_EnableIRQ(GPIO4_IRQn, 1U);

        PERIPHERAL_ENABLE_ALL(SPI, 1);
        PERIPHERAL_ENABLE(UART, 1);
        PERIPHERAL_ENABLE(DMAC, 0);
        PERIPHERAL_CRC_ENABLE(CRC0);
        DMAC_Init();
        SPI_Init(SPI1, SPI_CTRL_SCLK_DIV8);
        UART_Init(
            UART1,
            UART_BAUDRATE_921600,
            UART_LCR_DATABITS_8,
            UART_LCR_STOPBITS_1,
            UART_LCR_PARITY_NONE,
            UART_LCR_FIFO_16
        );
        configure_crc();
        INT_EnableIntGlobal();
    }

    std::uint8_t gpio4_levels() const override {
        return GPIO_GetValue(GPIO4, k_gpio4_inputs);
    }

    std::uint8_t gpio9_levels() const override {
        return GPIO_GetValue(
            GPIO9,
            k_gpio9_inputs | k_gpio9_cam_stabilized
        );
    }

    bool capture_stopped() const override {
        return (gpio4_levels() & k_gpio4_capture_stopped) != 0U;
    }

    bool c5_ready() const override {
        return (GPIO_GetValue(GPIO3, GPIO_BIT0) & GPIO_BIT0) != 0U;
    }

    void set_cam_stabilized(bool enabled) override {
        if (enabled) GPIO_SetHigh(GPIO9, k_gpio9_cam_stabilized);
        else GPIO_SetLow(GPIO9, k_gpio9_cam_stabilized);
    }

    void clear_gpio4_interrupt(std::uint8_t mask) override {
        GPIO_ClearInt(GPIO4, mask & k_gpio4_chunk_mask);
    }

    bool uart_receive(std::uint8_t& value) override {
        unsigned char received = 0U;
        if (UART_ReceiveCh(UART1, &received, 0U) == 0U) return false;
        value = received;
        return true;
    }

    std::size_t uart_send(
        const std::uint8_t* data,
        std::size_t bytes
    ) override {
        std::size_t sent = 0U;
        while (sent < bytes && !UART_IsTxFifoFull(UART1)) {
            UART1->DR = data[sent++];
        }
        return sent;
    }

    std::uint32_t now_us() const override {
        // UTIL_GetMcycle() reads mcycleh only once.  If the low word rolls
        // between those two CSR reads, a long running qualification can see
        // a timestamp jump of almost 2^32 cycles.  Retry the high/low/high
        // sequence until the sample is coherent before converting it.
        std::uint32_t high_before = 0U;
        std::uint32_t low = 0U;
        std::uint32_t high_after = 0U;
        do {
            high_before = read_csr(mcycleh);
            low = read_csr(mcycle);
            high_after = read_csr(mcycleh);
        } while (high_before != high_after);
        return UTIL_McycleToUs(
            ((std::uint64_t) high_after << 32U) | low
        );
    }

    std::uint32_t now_cycles() const override {
        return read_csr(mcycle);
    }

    void start_crc(
        const std::uint8_t* metadata,
        std::size_t metadata_bytes,
        const std::uint8_t* payload,
        std::size_t payload_bytes
    ) override {
        CRC_ResetData(CRC0);
        crc_dma_error_ = false;
        crc_dma_phase_ = CrcDmaPhase::IDLE;
        crc_payload_ = payload;
        crc_payload_bytes_ = payload_bytes;
        if (metadata_bytes != 0U) {
            if (!start_crc_dma(metadata, metadata_bytes)) {
                crc_dma_error_ = true;
            } else {
                crc_dma_phase_ = CrcDmaPhase::METADATA;
            }
        } else if (payload_bytes != 0U) {
            if (!start_crc_dma(payload, payload_bytes)) {
                crc_dma_error_ = true;
            } else {
                crc_dma_phase_ = CrcDmaPhase::PAYLOAD;
            }
        }
        crc_pending_ = true;
    }

    BackendPoll poll_crc(std::uint32_t& value) override {
        if (!crc_pending_) return BackendPoll::ERROR;
        if (crc_dma_error_) {
            crc_pending_ = false;
            crc_dma_phase_ = CrcDmaPhase::IDLE;
            return BackendPoll::ERROR;
        }
        if (crc_dma_phase_ == CrcDmaPhase::IDLE) {
            // The CRC data register retains the previous result after reset;
            // the wire contract defines CRC(empty) as the IEEE final value.
            value = 0U;
            crc_pending_ = false;
            return BackendPoll::DONE;
        }
        if (DMAC_IsChannelMaskedIntErrorActive(k_crc_dma_channel)) {
            DMAC_ClearChannelIntError(k_crc_dma_channel);
            crc_pending_ = false;
            crc_dma_phase_ = CrcDmaPhase::IDLE;
            return BackendPoll::ERROR;
        }
        if (DMAC_IsEnabledChannel(k_crc_dma_channel)) {
            return BackendPoll::PENDING;
        }
        if (crc_dma_phase_ == CrcDmaPhase::METADATA) {
            if (crc_payload_bytes_ == 0U) {
                value = CRC_ReadData32(CRC0);
                crc_pending_ = false;
                crc_dma_phase_ = CrcDmaPhase::IDLE;
                DMAC_ClearChannelIntTC(k_crc_dma_channel);
                return BackendPoll::DONE;
            }
            if (!start_crc_dma(crc_payload_, crc_payload_bytes_)) {
                crc_pending_ = false;
                crc_dma_phase_ = CrcDmaPhase::IDLE;
                return BackendPoll::ERROR;
            }
            crc_dma_phase_ = CrcDmaPhase::PAYLOAD;
            return BackendPoll::PENDING;
        }
        value = CRC_ReadData32(CRC0);
        crc_pending_ = false;
        crc_dma_phase_ = CrcDmaPhase::IDLE;
        DMAC_ClearChannelIntTC(k_crc_dma_channel);
        return BackendPoll::DONE;
    }

    bool crc32_qualification(
        const std::uint8_t* data,
        std::size_t bytes,
        std::uint32_t& value
    ) override {
        CRC_ResetData(CRC0);
        if (bytes == 0U) {
            // ISO-HDLC final XOR of the configured initial value.
            value = 0U;
            return true;
        }
        const std::uint8_t* cursor = data;
        std::size_t remaining = bytes;
        while (remaining != 0U) {
            const std::size_t transfer = remaining > DMAC_MAX_TRANSFER_SIZE
                ? DMAC_MAX_TRANSFER_SIZE
                : remaining;
            if (!start_crc_dma(cursor, transfer)) return false;
            DMAC_WaitChannel(k_crc_dma_channel);
            if (DMAC_IsChannelMaskedIntErrorActive(k_crc_dma_channel)) {
                DMAC_ClearChannelIntError(k_crc_dma_channel);
                return false;
            }
            DMAC_ClearChannelIntTC(k_crc_dma_channel);
            cursor += transfer;
            remaining -= transfer;
        }
        value = CRC_ReadData32(CRC0);
        return true;
    }

    bool start_wrdma(
        const std::uint8_t* header,
        std::size_t header_bytes,
        const std::uint8_t* payload,
        std::size_t payload_bytes
    ) override {
        if (header == nullptr ||
            header_bytes != k_transport_header_bytes ||
            payload == nullptr ||
            payload_bytes == 0U ||
            (payload_bytes % sizeof(std::uint32_t)) != 0U ||
            wrdma_pending_) return false;
        SPI_SetPhaseCtrl(
            SPI1,
            SPI_PHASE_0,
            SPI_PHASE_ACTION_TX,
            SPI_PHASE_MODE_SINGLE,
            1U
        );
        SPI_SetPhaseData(SPI1, SPI_PHASE_0, k_spi_wrdma_command);
        SPI_SetPhaseCtrl(
            SPI1,
            SPI_PHASE_1,
            SPI_PHASE_ACTION_TX,
            SPI_PHASE_MODE_QUAD,
            1U
        );
        SPI_SetPhaseData(SPI1, SPI_PHASE_1, 0U);
        for (std::uint8_t phase = SPI_PHASE_2; phase <= SPI_PHASE_6; ++phase) {
            SPI_SetPhaseCtrl(
                SPI1,
                (SPI_PhaseNumberTypeDef) phase,
                SPI_PHASE_ACTION_TX,
                SPI_PHASE_MODE_QUAD,
                4U
            );
            SPI_SetPhaseData(
                SPI1,
                (SPI_PhaseNumberTypeDef) phase,
                protocol::ProtocolCodec::read_le32(
                    header + (phase - SPI_PHASE_2) * 4U
                )
            );
        }
        SPI_SetPhaseCtrl(
            SPI1,
            SPI_PHASE_7,
            SPI_PHASE_ACTION_TX,
            SPI_PHASE_MODE_QUAD,
            (std::uint32_t) payload_bytes
        );
        DMAC_Config(
            k_spi_dma_channel,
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
            SPI_TX_DMA_REQ(SPI1)
        );
        SPI_Start(SPI1, SPI_CTRL_PHASE_CNT8, SPI_CTRL_DMA_ON, SPI_INTERRUPT_OFF);
        wrdma_pending_ = true;
        return true;
    }

    BackendPoll poll_wrdma() override {
        if (!wrdma_pending_) return BackendPoll::ERROR;
        if (!SPI_IsDone(SPI1)) return BackendPoll::PENDING;
        if (!halt_dma_if_idle(k_spi_dma_channel)) return BackendPoll::PENDING;
        const bool dma_error =
            DMAC_IsChannelMaskedIntErrorActive(k_spi_dma_channel);
        if (dma_error) DMAC_ClearChannelIntError(k_spi_dma_channel);
        DMAC_ClearChannelIntTC(k_spi_dma_channel);
        wrdma_pending_ = false;
        return SPI_IsError(SPI1) || dma_error
            ? BackendPoll::ERROR
            : BackendPoll::DONE;
    }

    bool cancel_crc() override {
        if (!halt_dma_if_idle(k_crc_dma_channel)) return false;
        DMAC_ClearChannelIntError(k_crc_dma_channel);
        DMAC_ClearChannelIntTC(k_crc_dma_channel);
        crc_pending_ = false;
        crc_dma_phase_ = CrcDmaPhase::IDLE;
        return true;
    }

    bool cancel_wrdma() override {
        SPI_DisableDMA(SPI1);
        if (!halt_dma_if_idle(k_spi_dma_channel)) return false;
        if (!SPI_IsDone(SPI1)) SPI_Reset(SPI1);
        DMAC_ClearChannelIntError(k_spi_dma_channel);
        DMAC_ClearChannelIntTC(k_spi_dma_channel);
        wrdma_pending_ = false;
        return true;
    }

    bool start_wrdone() override {
        if (wrdone_pending_) return false;
        SPI_SetPhaseCtrl(
            SPI1,
            SPI_PHASE_0,
            SPI_PHASE_ACTION_TX,
            SPI_PHASE_MODE_SINGLE,
            1U
        );
        SPI_SetPhaseData(SPI1, SPI_PHASE_0, k_spi_wrdone_command);
        SPI_Start(SPI1, SPI_CTRL_PHASE_CNT1, SPI_CTRL_DMA_OFF, SPI_INTERRUPT_OFF);
        wrdone_pending_ = true;
        return true;
    }

    BackendPoll poll_wrdone() override {
        if (!wrdone_pending_) return BackendPoll::ERROR;
        if (!SPI_IsDone(SPI1)) return BackendPoll::PENDING;
        wrdone_pending_ = false;
        return SPI_IsError(SPI1) ? BackendPoll::ERROR : BackendPoll::DONE;
    }

    bool cancel_wrdone() override {
        if (!wrdone_pending_) return true;
        if (!SPI_IsDone(SPI1)) SPI_Reset(SPI1);
        wrdone_pending_ = false;
        return true;
    }

    void enter_critical() override {
        if (critical_depth_ == 0U) {
            critical_mstatus_ = read_csr(mstatus);
        }
        ++critical_depth_;
        INT_DisableIntGlobal();
    }

    void leave_critical() override {
        if (critical_depth_ == 0U) return;
        --critical_depth_;
        if (critical_depth_ == 0U &&
            (critical_mstatus_ & MSTATUS_MIE) != 0U) {
            INT_EnableIntGlobal();
        }
    }

private:
    enum class CrcDmaPhase : std::uint8_t {
        IDLE = 0U,
        METADATA = 1U,
        PAYLOAD = 2U
    };

    bool start_crc_dma(const std::uint8_t* data, std::size_t bytes) {
        if (data == nullptr || bytes == 0U ||
            bytes > DMAC_MAX_TRANSFER_SIZE) return false;
        // Byte-wide DMA preserves the protocol's byte order for metadata,
        // tails, and arbitrary qualification buffers.  The destination is
        // the CRC data register; the CRC peripheral consumes each byte.
        DMAC_Config(
            k_crc_dma_channel,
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
            0U
        );
        return true;
    }

    bool halt_dma_if_idle(DMAC_ChannelNumTypeDef channel) {
        if (!DMAC_IsEnabledChannel(channel)) return true;
        std::uint32_t configuration = DMAC_GetConfiguration(channel);
        configuration |= (1U << DMAC_CHANNEL_HALT_OFFSET);
        DMAC_SetConfiguration(channel, configuration);
        if ((configuration & (1U << DMAC_CHANNEL_ACTIVE_OFFSET)) != 0U ||
            (DMAC_GetConfiguration(channel) &
             (1U << DMAC_CHANNEL_ACTIVE_OFFSET)) != 0U) {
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

    bool crc_pending_ = false;
    bool crc_dma_error_ = false;
    CrcDmaPhase crc_dma_phase_ = CrcDmaPhase::IDLE;
    const std::uint8_t* crc_payload_ = nullptr;
    std::size_t crc_payload_bytes_ = 0U;
    std::uint32_t critical_mstatus_ = 0U;
    std::uint32_t critical_depth_ = 0U;
    bool wrdma_pending_ = false;
    bool wrdone_pending_ = false;
};

}  // namespace

TransportBackend& sdk_transport_backend() {
    static SdkTransportBackend backend;
    return backend;
}

}  // namespace ft::transport::internal
