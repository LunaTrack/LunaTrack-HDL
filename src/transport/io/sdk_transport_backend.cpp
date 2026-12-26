#include "transport/internal/transport_backend.hpp"

#include <board.h>
#include <crc.h>
#include <dmac.h>
#include <interrupt.h>
#include <peripherals.h>
#include <spi.h>
#include <uart.h>
#include <util.h>

#include "transport/internal/uart_rx_ring.hpp"

#if defined(FT_CRC_BACKEND_HOST_TEST)
// Host-test hook that maps a pointer to a fake DMA address. Defined in the test
// translation unit, which models the DMA engine.
std::uint32_t sdk_transport_test_address32(const volatile void* pointer);
#endif

namespace ft::transport::internal {
namespace {

// GPIO4 bits 1-3 are the chunk toggles and bit 4 is the capture-status acknowledgment.
// Both are inputs to the MCU.
constexpr std::uint8_t GPIO4_INPUTS = GPIO4_CHUNK_MASK | GPIO4_CAPTURE_STATUS;
// GPIO9 bit 2 is the AHB FIFO overflow flag. CAPTURE_CTRL (GPIO9 bit 1) is an output.
constexpr std::uint8_t GPIO9_INPUTS = GPIO9_AHB_OVF;
// DMA channel 0 streams the record payload into SPI1 phase 7.
constexpr DMAC_ChannelNumTypeDef SPI_DMA_CHANNEL = DMAC_CHANNEL0;
// DMA channel 1 feeds bytes into CRC0.
constexpr DMAC_ChannelNumTypeDef CRC_DMA_CHANNEL = DMAC_CHANNEL1;
// WRDMA phases 1-6 carry the address, dummy bytes and header, at most four bytes each.
static_assert(SPI_WRDMA_PREAMBLE_BYTES + TRANSPORT_HEADER_BYTES <= 6U * sizeof(std::uint32_t),
              "WRDMA preamble and header exceed SPI1 phases 1-6");
// SPI1 SCLK = SYSCLK (160 MHz) / 6 = 26.7 MHz. The SDK names only power-of-two
// dividers, but the 8-bit field takes any even value (odd values act as the next
// lower even one). In bring-up stage 6 this sustained 48-50 Mbps to the PC with
// little Wi-Fi back-pressure; 40 MHz only added Wi-Fi-limited headroom.
constexpr SPI_SclkDivTypeDef SPI1_SCLK_DIV6 = static_cast<SPI_SclkDivTypeDef>(6U << SPI_CTRL_SCLK_DIV_OFFSET);
// Upper bound for the halt waits in halt_crc_dma_blocking(), so cancellation cannot hang.
constexpr std::uint32_t CRC_HALT_TIMEOUT_US = 1000U;

// The control bytes received on UART1, filled by UART1_isr.
UartRxRing uart_rx;

// Moves everything the UART1 receive FIFO holds into uart_rx. Runs in UART1_isr, or in
// the main loop inside a critical section. Emptying the FIFO also clears the interrupt.
void drain_uart_rx() {
    while (!UART_IsRxFifoEmpty(UART1)) uart_rx.push(UART_ReceiveData(UART1));
}

// Convert a pointer to the 32-bit address the DMA engine uses. Host tests redirect
// this through sdk_transport_test_address32() because host pointers do not fit
// the 32-bit DMA address model.
template <typename Pointer> std::uint32_t address32(Pointer pointer) {
#if defined(FT_CRC_BACKEND_HOST_TEST)
    return sdk_transport_test_address32(reinterpret_cast<const volatile void*>(pointer));
#else
    return static_cast<std::uint32_t>(reinterpret_cast<std::uintptr_t>(pointer));
#endif
}

// Production TransportBackend that drives the AgRV SDK peripherals: GPIO, UART1,
// SPI1, CRC0 and DMA channels 0 and 1. Owns one CRC job, the WRDMA and WRDONE
// pending flags, and the critical-section nesting state. Only TransportService
// calls it.
class SdkTransportBackend final : public TransportBackend {
public:
    void initialize() override {
        // Clock the three GPIO ports first; their registers ignore writes until clocked.
        SYS_EnableAPBClock(APB_MASK_GPIO3);
        SYS_EnableAPBClock(APB_MASK_GPIO4);
        SYS_EnableAPBClock(APB_MASK_GPIO9);

        // Directions next. CAPTURE_CTRL and the camera mask are driven low before
        // they become outputs, so they do not start from a stale high level.
        GPIO_SetInput(GPIO3, GPIO_BIT0);
        GPIO_SetInput(GPIO4, GPIO4_INPUTS);
        GPIO_SetInput(GPIO9, GPIO9_INPUTS);
        GPIO_SetLow(GPIO9, GPIO9_CAPTURE_CTRL | GPIO9_CAMERA_MASK);
        GPIO_SetOutput(GPIO9, GPIO9_CAPTURE_CTRL | GPIO9_CAMERA_MASK);

        // Chunk-toggle interrupt: both edges, with stale pending bits cleared before
        // the interrupt is enabled.
        GPIO_IntConfig(GPIO4, GPIO4_CHUNK_MASK, GPIO_INTMODE_BOTHEDGE);
        GPIO_ClearInt(GPIO4, GPIO4_CHUNK_MASK);
        GPIO_EnableInt(GPIO4, GPIO4_CHUNK_MASK);
        INT_EnableIRQ(GPIO4_IRQn, 1U);

        // Peripherals: SPI1, UART1, DMA and the CRC block.
        PERIPHERAL_ENABLE_ALL(SPI, 1); // NOLINT(performance-no-int-to-ptr, bugprone-signed-bitwise)
        PERIPHERAL_ENABLE(UART, 1);    // NOLINT(performance-no-int-to-ptr, bugprone-signed-bitwise)
        PERIPHERAL_ENABLE(DMAC, 0);
        PERIPHERAL_ENABLE(CRC, 0);
        DMAC_Init();
        SPI_Init(SPI1, SPI1_SCLK_DIV6);
        UART_Init(UART1, UART_BAUDRATE_921600, UART_LCR_DATABITS_8, UART_LCR_STOPBITS_1, UART_LCR_PARITY_NONE, UART_LCR_FIFO_16);

        // Receive interrupt from 4 of the 16 FIFO bytes on, which leaves about 130 us
        // to serve it. Up to 3 bytes at the end of a frame raise none; uart_receive()
        // takes those itself.
        UART_SetRxIntFifoLevel(UART1, UART_INT_FIFO_1_4TH);
        UART_EnableInt(UART1, UART_INT_RX);
        INT_EnableIRQ(UART1_IRQn, 1U);

        // CRC0 configuration, then global interrupts last.
        this->configure_crc();
        INT_EnableIntGlobal();
    }

    // GPIO signals.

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

    void set_camera_mask(std::uint8_t mask) override {
        const std::uint8_t pins = (std::uint8_t) (((unsigned) mask << GPIO9_CAMERA_MASK_SHIFT) & GPIO9_CAMERA_MASK);

        GPIO_SetHigh(GPIO9, pins);
        GPIO_SetLow(GPIO9, (std::uint8_t) (GPIO9_CAMERA_MASK & ~(unsigned) pins));
    }

    void clear_gpio4_interrupt(std::uint8_t mask) override {
        GPIO_ClearInt(GPIO4, mask & GPIO4_CHUNK_MASK);
    }

    // Control UART.

    bool uart_receive(std::uint8_t& value) override {
        // Only when the ring is empty are the FIFO's bytes the oldest ones. They go
        // through the ring as well, so the interrupt cannot overtake them.
        if (uart_rx.empty() && !UART_IsRxFifoEmpty(UART1)) {
            this->enter_critical();
            drain_uart_rx();
            this->leave_critical();
        }
        return uart_rx.pop(value);
    }

    std::size_t uart_send(const std::uint8_t* data, std::size_t bytes) override {
        // Stop as soon as the TX FIFO is full; the caller keeps the unsent bytes.
        std::size_t sent = 0U;
        while (sent < bytes && !UART_IsTxFifoFull(UART1)) {
            UART1->DR = data[sent++];
        }
        return sent;
    }

    // Time.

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

    // Record CRC.

    void start_crc(const std::uint8_t* metadata,
                   std::size_t         metadata_bytes,
                   const std::uint8_t* payload,
                   std::size_t         payload_bytes) override {
        // Start is ignored while a job is running. The state and channel checks run
        // inside a critical section so an ISR cannot interleave with them.
        this->enter_critical();
        if (this->crc_state != CrcState::IDLE) {
            this->leave_critical();
            return;
        }
        if (!this->crc_channel_idle()) {
            // Report the busy channel as ERROR on the next poll_crc() call.
            this->crc_state = CrcState::START_FAILED;
            this->leave_critical();
            return;
        }

        // Reset the CRC accumulator and clear stale DMA status before the job starts.
        // The metadata DMA is launched first, and payload follows in poll_crc().
        CRC_ResetData(CRC0);
        this->crc_payload = payload;
        this->crc_payload_bytes = payload_bytes;
        DMAC_ClearChannelIntError(CRC_DMA_CHANNEL);
        DMAC_ClearChannelIntTC(CRC_DMA_CHANNEL);
        this->crc_state = CrcState::METADATA;
        this->start_crc_dma(metadata, metadata_bytes);
        this->leave_critical();
    }

    BackendPoll poll_crc(std::uint32_t& value) override {
        // A busy channel detected by start_crc() is reported once, then the job resets to IDLE.
        if (this->crc_state == CrcState::START_FAILED) {
            this->crc_state = CrcState::IDLE;
            return BackendPoll::ERROR;
        }
        if (!this->crc_running()) return BackendPoll::ERROR;
        if (DMAC_IsChannelMaskedIntErrorActive(CRC_DMA_CHANNEL)) return BackendPoll::ERROR;
        if (!this->crc_channel_idle()) return BackendPoll::PENDING;

        // Metadata finished. Chain the payload DMA on the same CRC accumulator.
        if (this->crc_state == CrcState::METADATA) {
            DMAC_ClearChannelIntTC(CRC_DMA_CHANNEL);
            this->start_crc_dma(this->crc_payload, this->crc_payload_bytes);
            this->crc_state = CrcState::PAYLOAD;
            return BackendPoll::PENDING;
        }

        // CRC0 does not apply the IEEE final XOR in hardware, so the wire
        // value is the complement of the raw data register.
        value = CRC_ReadData32(CRC0) ^ 0xFFFFFFFFU;
        return this->finish_record_crc() ? BackendPoll::DONE : BackendPoll::PENDING;
    }

    // SPI record write.

    bool start_wrdma(const std::uint8_t* header,
                     std::size_t         header_bytes,
                     const std::uint8_t* payload,
                     std::size_t         payload_bytes) override {
        if (this->wrdma_pending) return false;
        if (header_bytes != TRANSPORT_HEADER_BYTES) return false;

        // Phase 0: single-line WRDMA command.
        SPI_SetPhaseCtrl(SPI1, SPI_PHASE_0, SPI_PHASE_ACTION_TX, SPI_PHASE_MODE_SINGLE, 1U);
        SPI_SetPhaseData(SPI1, SPI_PHASE_0, SPI_WRDMA_COMMAND);

        // The ESP32 slave half-duplex protocol follows the command with an 8-bit
        // address and 8 dummy clocks (4 quad bytes) before the data. Without the
        // dummy clocks the C5 dropped the first 4 header bytes (stage 5 bring-up).
        std::array<std::uint8_t, SPI_WRDMA_PREAMBLE_BYTES + TRANSPORT_HEADER_BYTES> stream {};
        stream[0] = SPI_WRDMA_ADDRESS;
        for (std::size_t index = 0U; index < TRANSPORT_HEADER_BYTES; ++index) {
            stream[SPI_WRDMA_PREAMBLE_BYTES + index] = header[index];
        }

        // Phases 1-6: address, dummy bytes and the 18-byte header, packed
        // little-endian into four bytes per phase; phase 6 carries the last three.
        for (std::uint8_t phase = SPI_PHASE_1; phase <= SPI_PHASE_6; ++phase) {
            const std::size_t offset = (phase - SPI_PHASE_1) * sizeof(std::uint32_t);
            const std::size_t remaining = stream.size() - offset;
            const std::size_t bytes = remaining < sizeof(std::uint32_t) ? remaining : sizeof(std::uint32_t);
            std::uint32_t     phase_data = 0U;
            for (std::size_t index = 0U; index < bytes; ++index) {
                phase_data |= (std::uint32_t) stream[offset + index] << (index * 8U);
            }
            SPI_SetPhaseCtrl(SPI1,
                             (SPI_PhaseNumberTypeDef) phase,
                             SPI_PHASE_ACTION_TX,
                             SPI_PHASE_MODE_QUAD,
                             (std::uint32_t) bytes);
            SPI_SetPhaseData(SPI1, (SPI_PhaseNumberTypeDef) phase, phase_data);
        }

        // Phase 7: the payload, streamed from memory by DMA channel 0 in 32-bit words.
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

        // Start the transaction with DMA enabled and the eight phases configured above.
        SPI_Start(SPI1, SPI_CTRL_PHASE_CNT8, SPI_CTRL_DMA_ON, SPI_INTERRUPT_OFF);
        this->wrdma_pending = true;
        return true;
    }

    BackendPoll poll_wrdma() override {
        if (!this->wrdma_pending) return BackendPoll::ERROR;
        if (!SPI_IsDone(SPI1)) return BackendPoll::PENDING;

        // SPI is done, but the DMA channel must be halted and idle before the buffer is released.
        if (!this->try_halt_dma(SPI_DMA_CHANNEL)) return BackendPoll::PENDING;
        const bool dma_error = DMAC_IsChannelMaskedIntErrorActive(SPI_DMA_CHANNEL);
        if (dma_error) DMAC_ClearChannelIntError(SPI_DMA_CHANNEL);
        DMAC_ClearChannelIntTC(SPI_DMA_CHANNEL);
        this->wrdma_pending = false;
        return SPI_IsError(SPI1) || dma_error ? BackendPoll::ERROR : BackendPoll::DONE;
    }

    // Cancellation. Each cancel_* returns false while the hardware may still be
    // using the caller's buffer, and the caller must keep that buffer owned.

    bool cancel_crc() override {
        if (this->crc_state == CrcState::START_FAILED) {
            this->crc_state = CrcState::IDLE;
            return true;
        }
        if (!this->crc_running()) return true;
        if (!this->halt_crc_dma_blocking()) return false;
        this->reset_crc_job();
        return true;
    }

    bool cancel_wrdma() override {
        // Turn off SPI DMA requests, then halt the channel.
        SPI_DisableDMA(SPI1);
        if (!this->try_halt_dma(SPI_DMA_CHANNEL)) return false;
        if (!SPI_IsDone(SPI1)) SPI_Reset(SPI1);
        DMAC_ClearChannelIntError(SPI_DMA_CHANNEL);
        DMAC_ClearChannelIntTC(SPI_DMA_CHANNEL);
        this->wrdma_pending = false;
        return true;
    }

    bool start_wrdone() override {
        if (this->wrdone_pending) return false;

        // WRDONE is single-line with no DMA: opcode 0x07, then the address byte and
        // 8 dummy clocks the ESP32 slave expects after every command. With the
        // opcode alone the C5 raised a command error and never closed the record.
        SPI_SetPhaseCtrl(SPI1, SPI_PHASE_0, SPI_PHASE_ACTION_TX, SPI_PHASE_MODE_SINGLE, 1U);
        SPI_SetPhaseData(SPI1, SPI_PHASE_0, SPI_WRDONE_COMMAND);
        SPI_SetPhaseCtrl(SPI1, SPI_PHASE_1, SPI_PHASE_ACTION_TX, SPI_PHASE_MODE_SINGLE, SPI_WRDONE_TRAILING_BYTES);
        SPI_SetPhaseData(SPI1, SPI_PHASE_1, 0U);
        SPI_Start(SPI1, SPI_CTRL_PHASE_CNT2, SPI_CTRL_DMA_OFF, SPI_INTERRUPT_OFF);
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

    // Interrupt masking.

    void enter_critical() override {
        // Only the outermost call saves mstatus. Nested calls just increase the depth.
        if (this->critical_depth == 0U) {
            this->critical_mstatus = read_csr(mstatus);
        }
        ++this->critical_depth;
        INT_DisableIntGlobal();
    }

    void leave_critical() override {
        if (this->critical_depth == 0U) return;
        --this->critical_depth;

        // Re-enable interrupts only at the outermost level, and only if they were enabled on entry.
        if (this->critical_depth == 0U && (this->critical_mstatus & MSTATUS_MIE) != 0U) {
            INT_EnableIntGlobal();
        }
    }

private:
    // IDLE: no job. START_FAILED: the channel was busy at start. METADATA and
    // PAYLOAD: the CRC DMA is running over those two regions.
    enum class CrcState : std::uint8_t { IDLE, START_FAILED, METADATA, PAYLOAD };

    // DMA helpers.

    void start_crc_dma(const std::uint8_t* data, std::size_t bytes) {
        // Word-aligned whole words go in as 32-bit writes: each DMA beat costs
        // about the same as a byte beat, so this is four times faster. CRC0's
        // little-endian setting feeds a word's bytes in address order, so the
        // result matches byte-wide feeding. Anything else, such as the 14
        // metadata bytes, goes byte-wide. The destination is the CRC data register.
        const bool              aligned = reinterpret_cast<std::uintptr_t>(data) % sizeof(std::uint32_t) == 0U;
        const bool              words = aligned && bytes % sizeof(std::uint32_t) == 0U;
        const DMAC_WidthTypeDef width = words ? DMAC_WIDTH_32_BIT : DMAC_WIDTH_8_BIT;

        DMAC_Config(CRC_DMA_CHANNEL,
                    address32(data),
                    address32(&CRC0->DR),
                    DMAC_ADDR_INCR_ON,
                    DMAC_ADDR_INCR_OFF,
                    width,
                    width,
                    DMAC_BURST_1,
                    DMAC_BURST_1,
                    (std::uint32_t) (words ? bytes / sizeof(std::uint32_t) : bytes),
                    DMAC_MEM_TO_MEM_DMA_CTRL,
                    0U,
                    0U);
    }

    // True when the CRC channel is disabled and its hardware active flag is clear.
    bool crc_channel_idle() const {
        return !DMAC_IsEnabledChannel(CRC_DMA_CHANNEL) && !this->crc_channel_active();
    }

    bool crc_channel_active() const {
        return (DMAC_GetConfiguration(CRC_DMA_CHANNEL) & (1U << DMAC_CHANNEL_ACTIVE_OFFSET)) != 0U;
    }

    // True while a CRC job is in its metadata or payload stage.
    bool crc_running() const {
        return this->crc_state == CrcState::METADATA || this->crc_state == CrcState::PAYLOAD;
    }

    // Halt the CRC DMA and wait, up to CRC_HALT_TIMEOUT_US per wait, for the channel to go idle.
    // Returns false if either wait times out, and the caller must keep the buffer owned.
    bool halt_crc_dma_blocking() {
        // Request a halt and wait for the active flag to drop.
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

        // Disable the channel and wait until it is fully idle.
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

    // Return the CRC job to IDLE and drop the payload reference.
    void reset_crc_job() {
        this->clear_crc_dma_status();
        this->crc_state = CrcState::IDLE;
        this->crc_payload = nullptr;
        this->crc_payload_bytes = 0U;
    }

    // Complete a CRC job once the channel is idle. Returns false while DMA is still running.
    bool finish_record_crc() {
        if (!this->crc_channel_idle()) return false;
        this->reset_crc_job();
        return true;
    }

    // Halt a DMA channel without waiting. Returns false while the channel is still active.
    bool try_halt_dma(DMAC_ChannelNumTypeDef channel) {
        if (!DMAC_IsEnabledChannel(channel)) return true;

        // Request the halt. The channel counts as busy if it was active in the value
        // read before the halt request or in a fresh read after it.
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

    // CRC0 setup. CRC-32/IEEE: reflected polynomial, byte-wide input reflection,
    // bit-reflected output, and initial value 0xFFFFFFFF.
    void configure_crc() {
        CRC_SetPolySize(CRC0, CRC_CR_POLY32);
        CRC_SetReverseInput(CRC0, CRC_CR_REV_IN_BYTE);
        CRC_SetOutputDataReverseMode(CRC0, CRC_CR_REV_OUT_BIT);
        CRC_SetEndian(CRC0, CRC_CR_LITTLE_ENDIAN);
        CRC_SetInitData(CRC0, 0xFFFFFFFFU);
        CRC_SetPolyCoef(CRC0, 0x04C11DB7U);
    }

    // CRC job state. The payload pointer is set while the CRC job runs.
    CrcState            crc_state = CrcState::IDLE;
    const std::uint8_t* crc_payload = nullptr;
    std::size_t         crc_payload_bytes = 0U;

    // Critical-section nesting state, saved by the outermost enter_critical().
    std::uint32_t critical_mstatus = 0U;
    std::uint32_t critical_depth = 0U;

    // Transaction pending flags for WRDMA and WRDONE.
    bool wrdma_pending = false;
    bool wrdone_pending = false;
};

} // namespace

// Return the single SDK backend instance. Its state lives for the program lifetime.
TransportBackend& sdk_transport_backend() {
    static SdkTransportBackend backend;
    return backend;
}

} // namespace ft::transport::internal

// UART1 receive interrupt vector. The SDK vector table fixes this name.
// NOLINTNEXTLINE(readability-identifier-naming)
extern "C" void UART1_isr(void) {
    ft::transport::internal::drain_uart_rx();
}
