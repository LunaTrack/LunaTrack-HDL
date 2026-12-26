#include <algorithm>
#include <array>
#include <board.h>
#include <cassert>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <random>
#include <unordered_map>
#include <vector>

#include "crc.h"
#include "dmac.h"
#include "interrupt.h"
#include "spi.h"
#include "transport/internal/transport_backend.hpp"
#include "transport/internal/uart_rx_ring.hpp"
#include "uart.h"

// Peripheral register images for the fake SDK. The production SDK backend writes
// these through the same SDK calls it uses on hardware.
CRC_TypeDef  sdk_test_crc0 {};
DMAC_TypeDef sdk_test_dmac {};
SPI_TypeDef  sdk_test_spi1 {};
UART_TypeDef sdk_test_uart1 {};

namespace {

// How the fake DMA completes a transfer. COMPLETE finishes at once. STUCK leaves the
// channel enabled and ACTIVE until the test calls complete_stuck_dma().
enum class FakeDmaMode : std::uint8_t { COMPLETE, STUCK };

// Recorded fake state. The stubs below update these as the production driver calls
// them, so the checks in main() can see what the driver did, not only the final CRC.
//   dma_mode, halt_clears_active:    how DMAC1 finishes, and whether a halt clears ACTIVE.
//   corrupt_dma_bytes:              when set, flips the first byte fed to CRC0. No block below sets it.
//   dma_addresses, next_dma_address: fake DMA addresses mapped back to host pointers.
//   dma_config_count, crc_*_count:  how many DMA and CRC register operations ran.
//   halt_active_clear_with_enable_count: halts that cleared ACTIVE while the channel was still enabled.
//   last_dma_*:                     the source, width, byte count and bytes consumed by the last DMAC1 transfer.
//   gpio_*, spi_phase_bytes:        GPIO direction and level registers, and the byte count per SPI phase.
FakeDmaMode                                             dma_mode = FakeDmaMode::COMPLETE;
bool                                                    halt_clears_active = false;
bool                                                    corrupt_dma_bytes = false;
std::unordered_map<std::uint32_t, const volatile void*> dma_addresses;
std::uint32_t                                           next_dma_address = 1U;
std::uint32_t                                           dma_config_count = 0U;
std::uint32_t                                           halt_active_clear_with_enable_count = 0U;
std::uint64_t                                           fake_cycles = 0U;
const std::uint8_t*                                     last_dma_source = nullptr;
DMAC_WidthTypeDef                                       last_dma_width = DMAC_WIDTH_8_BIT;
std::uint32_t                                           last_dma_bytes = 0U;
std::array<std::uint8_t, 4092U>                         last_dma_consumed {};
std::array<std::uint32_t, GPIO9 + 1U>                   gpio_inputs {};
std::array<std::uint32_t, GPIO9 + 1U>                   gpio_outputs {};
std::array<std::uint32_t, GPIO9 + 1U>                   gpio_levels {};
std::array<std::uint32_t, SPI_PHASE_7 + 1U>             spi_phase_bytes {};

// The UART1 receiver: a 16-byte FIFO that loses what arrives while it is full, and its
// interrupt, which runs at once unless interrupts are masked.
//   uart_rx_level, uart_rx_irq:  the FIFO level that raises the interrupt, and whether
//                                the driver enabled it at the UART and at the PLIC.
//   interrupts_enabled:          the global interrupt enable.
//   uart_lost:                   bytes that found the FIFO full.
//   uart_during_read:            bytes that arrive while the driver reads the FIFO.
constexpr std::size_t     UART_FIFO_BYTES = 16U;
std::vector<std::uint8_t> uart_fifo;
std::size_t               uart_rx_level = UART_FIFO_BYTES / 2U;
bool                      uart_rx_int = false;
bool                      uart_rx_irq = false;
bool                      interrupts_enabled = false;
std::uint32_t             uart_lost = 0U;
std::vector<std::uint8_t> uart_during_read;

void serve_uart_interrupt() {
    if (uart_rx_int && uart_rx_irq && interrupts_enabled && uart_fifo.size() >= uart_rx_level) {
        // An interrupt handler runs with interrupts masked.
        interrupts_enabled = false;
        UART1_isr();
        interrupts_enabled = true;
        assert(uart_fifo.size() < uart_rx_level);
    }
}

// One byte arrives on the wire.
void uart_arrives(std::uint8_t byte) {
    if (uart_fifo.size() == UART_FIFO_BYTES) ++uart_lost;
    else uart_fifo.push_back(byte);
    serve_uart_interrupt();
}

// The enable bit for one DMA channel in the EnabledChannels and IntTCStatus registers.
std::uint32_t channel_bit(DMAC_ChannelNumTypeDef channel) {
    return 1U << static_cast<std::uint32_t>(channel);
}

// Sets or clears the ACTIVE bit of one channel's configuration register.
void set_channel_active(DMAC_ChannelNumTypeDef channel, bool active) {
    const std::uint32_t mask = 1U << DMAC_CHANNEL_ACTIVE_OFFSET;
    if (active) sdk_test_dmac.Channels[channel].Configuration |= mask;
    else sdk_test_dmac.Channels[channel].Configuration &= ~mask;
}

// Stands in for the DMA engine: copies the source bytes as the transfer reads them, then
// feeds each byte into CRC0 with CRC_FeedData8, the way the hardware CRC path sees them.
// A 32-bit transfer feeds each word's bytes in address order, which is what CRC0's
// little-endian setting does with a word write.
// With corrupt_dma_bytes set, the first byte is flipped before it reaches the CRC.
void consume_dma_source() {
    assert(last_dma_source != nullptr);
    assert(last_dma_bytes <= last_dma_consumed.size());
    std::memcpy(last_dma_consumed.data(), last_dma_source, last_dma_bytes);
    for (std::uint32_t index = 0U; index < last_dma_bytes; ++index) {
        const std::uint8_t byte
            = index == 0U && corrupt_dma_bytes ? static_cast<std::uint8_t>(last_dma_source[index] ^ 1U) : last_dma_source[index];
        CRC_FeedData8(CRC0, byte);
    }
}

// Finishes a STUCK transfer by hand: consumes the source, disables the channel, clears
// ACTIVE, and raises the terminal-count status. The test calls this to let the driver proceed.
void complete_stuck_dma() {
    assert(DMAC_IsEnabledChannel(DMAC_CHANNEL1));
    consume_dma_source();
    sdk_test_dmac.EnabledChannels &= ~channel_bit(DMAC_CHANNEL1);
    set_channel_active(DMAC_CHANNEL1, false);
    sdk_test_dmac.IntTCStatus |= channel_bit(DMAC_CHANNEL1);
}

// Reference IEEE CRC-32 (reflected polynomial 0xEDB88320, initial value and final
// XOR 0xFFFFFFFF). The CRC0 result must match this over the whole record.
std::uint32_t crc32_ieee(const void* data, std::size_t bytes) {
    const std::uint8_t* source = static_cast<const std::uint8_t*>(data);
    std::uint32_t       crc = 0xFFFFFFFFU;
    for (std::size_t index = 0U; index < bytes; ++index) {
        crc ^= source[index];
        for (unsigned int bit = 0U; bit < 8U; ++bit) {
            crc = (crc >> 1U) ^ ((crc & 1U) != 0U ? 0xEDB88320U : 0U);
        }
    }
    return crc ^ 0xFFFFFFFFU;
}

} // namespace

// Hands out a fake DMA address for a host pointer. The production driver programs DMA
// with this address, and DMAC_Config maps it back to the pointer.
std::uint32_t sdk_transport_test_address32(const volatile void* pointer) {
    const std::uint32_t address = next_dma_address++;
    dma_addresses.emplace(address, pointer);
    return address;
}

extern "C" {

// GPIO stubs. GPIO_SetInput and GPIO_SetOutput record the direction; GPIO_SetHigh and
// GPIO_SetLow drive the level register; GPIO_GetValue reads it back.
void SYS_EnableAPBClock(std::uint32_t) {}
void GPIO_SetInput(std::uint32_t port, std::uint32_t mask) {
    gpio_inputs[port] |= mask;
}
void GPIO_SetOutput(std::uint32_t port, std::uint32_t mask) {
    gpio_outputs[port] |= mask;
}
void GPIO_SetLow(std::uint32_t port, std::uint32_t mask) {
    gpio_levels[port] &= ~mask;
}
void GPIO_SetHigh(std::uint32_t port, std::uint32_t mask) {
    gpio_levels[port] |= mask;
}
void          GPIO_IntConfig(std::uint32_t, std::uint32_t, std::uint32_t) {}
void          GPIO_ClearInt(std::uint32_t, std::uint32_t) {}
void          GPIO_EnableInt(std::uint32_t, std::uint32_t) {}
std::uint32_t GPIO_GetValue(std::uint32_t port, std::uint32_t mask) {
    return gpio_levels[port] & mask;
}

// CRC0 stubs. The CR setters update only their own field, the same way the SDK does.
// CRC_FeedData8 runs the reflected CRC-32 step on the data register, one byte at a time.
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
}
void CRC_FeedData8(CRC_TypeDef* crc, std::uint8_t value) {
    crc->DR ^= value;
    for (unsigned int bit = 0U; bit < 8U; ++bit) {
        crc->DR = (crc->DR >> 1U) ^ ((crc->DR & 1U) != 0U ? 0xEDB88320U : 0U);
    }
}
std::uint32_t CRC_ReadData32(CRC_TypeDef* crc) {
    // Models CRC0: the data register is returned raw, without the IEEE
    // final XOR.  The driver applies that XOR itself.
    return crc->DR;
}

// DMAC stubs. DMAC_Config records the channel and, for DMAC1, runs the transfer
// immediately or leaves it STUCK, depending on dma_mode. The other calls read and clear
// the channel registers the driver polls.
void DMAC_Init(void) {
    sdk_test_dmac = {};
}
// The parameter list is fixed by the SDK declaration.
void DMAC_Config(DMAC_ChannelNumTypeDef channel,
                 std::uint32_t          source, // NOLINT(bugprone-easily-swappable-parameters)
                 std::uint32_t          destination,
                 DMAC_AddrIncTypeDef,
                 DMAC_AddrIncTypeDef,
                 DMAC_WidthTypeDef source_width,
                 DMAC_WidthTypeDef,
                 DMAC_BurstTypeDef,
                 DMAC_BurstTypeDef,
                 std::uint32_t transfer_size,
                 DMAC_FlowControlTypeDef,
                 std::uint32_t,
                 std::uint32_t) {
    ++dma_config_count;
    DMAC_ChannelTypeDef& state = sdk_test_dmac.Channels[channel];
    state.SrcAddr = source;
    state.DstAddr = destination;
    state.Control = transfer_size;
    state.Configuration = 1U | (1U << DMAC_CHANNEL_ACTIVE_OFFSET);
    sdk_test_dmac.EnabledChannels |= channel_bit(channel);
    if (channel != DMAC_CHANNEL1) return;

    // Only the CRC transfer on DMAC1 is modelled. Its source address must come from
    // sdk_transport_test_address32, and the transfer completes or sticks per dma_mode.
    const auto source_address = dma_addresses.find(source);
    assert(source_address != dma_addresses.end());
    last_dma_source = const_cast<const std::uint8_t*>(reinterpret_cast<const volatile std::uint8_t*>(source_address->second));
    last_dma_width = source_width;
    last_dma_bytes = source_width == DMAC_WIDTH_32_BIT ? transfer_size * sizeof(std::uint32_t) : transfer_size;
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
// A halt request on DMAC1 with halt_clears_active set clears ACTIVE, and the stub
// counts it when the channel is still enabled. The check in main() depends on that count.
void DMAC_SetConfiguration(DMAC_ChannelNumTypeDef channel, std::uint32_t configuration) {
    const std::uint32_t active = sdk_test_dmac.Channels[channel].Configuration & (1U << DMAC_CHANNEL_ACTIVE_OFFSET);
    sdk_test_dmac.Channels[channel].Configuration = (configuration & ~(1U << DMAC_CHANNEL_ACTIVE_OFFSET)) | active;
    if (channel == DMAC_CHANNEL1 && halt_clears_active && (configuration & (1U << DMAC_CHANNEL_HALT_OFFSET)) != 0U) {
        set_channel_active(channel, false);
        if (DMAC_IsEnabledChannel(channel)) {
            ++halt_active_clear_with_enable_count;
        }
    }
}
std::uint32_t DMAC_GetConfiguration(DMAC_ChannelNumTypeDef channel) {
    return sdk_test_dmac.Channels[channel].Configuration;
}

// Interrupt, CSR and clock stubs. mcycle advances by a fixed 100000 cycles on each read.
void INT_EnableIRQ(std::uint32_t irq, std::uint32_t) {
    if (irq == UART1_IRQn) uart_rx_irq = true;
}
void INT_EnableIntGlobal(void) {
    interrupts_enabled = true;
    serve_uart_interrupt();
}
void INT_DisableIntGlobal(void) {
    interrupts_enabled = false;
}
std::uint32_t sdk_test_read_csr(std::uint32_t csr) {
    if (csr == mstatus) return interrupts_enabled ? MSTATUS_MIE : 0U;
    if (csr == mcycle) {
        fake_cycles += 100000U;
        return static_cast<std::uint32_t>(fake_cycles);
    }
    if (csr == mcycleh) {
        return static_cast<std::uint32_t>(fake_cycles >> 32U);
    }
    return 0U;
}
std::uint32_t UTIL_McycleToUs(std::uint64_t cycles) { // NOLINT(readability-identifier-naming): SDK name.
    return static_cast<std::uint32_t>(cycles / 100U);
}

// SPI1 stubs. SPI_SetPhaseCtrl records the byte count per phase, and SPI_SetPhaseData
// records the 32-bit word the driver loads into that phase. The transfer always reports
// done and error-free.
void SPI_Init(SPI_TypeDef*, std::uint32_t) {}
void SPI_SetPhaseCtrl(SPI_TypeDef*, SPI_PhaseNumberTypeDef phase, std::uint32_t, std::uint32_t, std::uint32_t bytes) {
    spi_phase_bytes[phase] = bytes;
}
void SPI_SetPhaseData(SPI_TypeDef* spi, SPI_PhaseNumberTypeDef phase, std::uint32_t value) {
    spi->PHASE_DATA[phase] = value;
}
void SPI_Start(SPI_TypeDef*, std::uint32_t, std::uint32_t, std::uint32_t) {}
bool SPI_IsDone(SPI_TypeDef*) {
    return true;
}
bool SPI_IsError(SPI_TypeDef*) {
    return false;
}
void SPI_Reset(SPI_TypeDef*) {}
void SPI_DisableDMA(SPI_TypeDef*) {}

// UART stubs. Receive works on uart_fifo; the TX FIFO always reports full.
void UART_Init(UART_TypeDef*, std::uint32_t, std::uint32_t, std::uint32_t, std::uint32_t, std::uint32_t) {}
bool UART_IsRxFifoEmpty(UART_TypeDef*) {
    return uart_fifo.empty();
}
std::uint8_t UART_ReceiveData(UART_TypeDef*) {
    const std::uint8_t byte = uart_fifo.front();
    uart_fifo.erase(uart_fifo.begin());
    if (!uart_during_read.empty()) {
        const std::uint8_t arriving = uart_during_read.front();
        uart_during_read.erase(uart_during_read.begin());
        uart_arrives(arriving);
    }
    return byte;
}
void UART_SetRxIntFifoLevel(UART_TypeDef*, std::uint32_t level) {
    assert(level == UART_INT_FIFO_1_4TH);
    uart_rx_level = UART_FIFO_BYTES / 4U;
}
void UART_EnableInt(UART_TypeDef*, std::uint32_t bits) {
    assert(bits == UART_INT_RX);
    uart_rx_int = true;
}
bool UART_IsTxFifoFull(UART_TypeDef*) {
    return true;
}

} // extern "C"

namespace {

// The control bytes that wait, in the order the driver hands them out.
std::vector<std::uint8_t> receive_all(ft::transport::internal::TransportBackend& backend) {
    std::vector<std::uint8_t> received;
    std::uint8_t              byte = 0U;
    while (backend.uart_receive(byte)) received.push_back(byte);
    return received;
}

void test_uart_receive(ft::transport::internal::TransportBackend& backend) {
    using ft::transport::CONTROL_ENCODED_MAX;
    using ft::transport::internal::UartRxRing;

    assert(receive_all(backend).empty());

    // Frames of every length arrive while the main loop does not poll at all, as during
    // a sensor register read. Nothing is lost, the last bytes that raise no interrupt
    // included.
    for (std::size_t length = 1U; length <= CONTROL_ENCODED_MAX + 2U; ++length) {
        std::vector<std::uint8_t> frame(length);
        for (std::size_t index = 0U; index < length; ++index) frame[index] = (std::uint8_t) (index * 7U + length);
        for (const std::uint8_t byte : frame) uart_arrives(byte);
        assert(receive_all(backend) == frame);
    }
    assert(uart_lost == 0U);

    // Arrivals mixed at random with polls, and some during the driver's own FIFO reads,
    // keep their order.
    // NOLINTNEXTLINE(bugprone-random-generator-seed): a fixed seed makes a failure repeatable.
    std::mt19937              random(1U);
    std::vector<std::uint8_t> sent;
    std::vector<std::uint8_t> received;
    const auto                next_byte = [&random, &sent]() {
        sent.push_back((std::uint8_t) random());
        return sent.back();
    };
    for (unsigned int step = 0U; step < 50000U; ++step) {
        const std::size_t waiting = sent.size() - received.size();
        if (random() % 2U == 0U && waiting < UartRxRing::CAPACITY / 2U) {
            uart_arrives(next_byte());
            continue;
        }
        if (uart_during_read.empty() && random() % 4U == 0U) uart_during_read.push_back(next_byte());
        std::uint8_t byte = 0U;
        if (backend.uart_receive(byte)) received.push_back(byte);
        // A byte that no read picked up arrives after it.
        while (!uart_during_read.empty()) {
            const std::uint8_t arriving = uart_during_read.front();
            uart_during_read.erase(uart_during_read.begin());
            uart_arrives(arriving);
        }
    }
    for (const std::uint8_t byte : receive_all(backend)) received.push_back(byte);
    assert(received == sent);
    assert(uart_lost == 0U);

    // A main loop that stays away too long loses the newest bytes, not the order, and
    // reception goes on afterwards.
    sent.clear();
    for (std::size_t index = 0U; index < UartRxRing::CAPACITY + 100U; ++index) uart_arrives(next_byte());
    received = receive_all(backend);
    assert(received.size() == UartRxRing::CAPACITY);
    assert(std::equal(received.begin(), received.end(), sent.begin()));
    uart_arrives(0x5AU);
    assert(receive_all(backend) == std::vector<std::uint8_t> { 0x5AU });

    // The driver leaves interrupts on.
    assert(interrupts_enabled);
}

} // namespace

// Qualifies the production CRC and SPI backend against the register stubs above. Each
// block drives one behavior of the driver and checks the CRC result, the DMA and CRC
// register activity, or the GPIO and SPI state it left behind.
int main() {
    using ft::transport::BackendPoll;
    using ft::transport::internal::sdk_transport_backend;
    using ft::transport::internal::TransportBackend;

    TransportBackend& backend = sdk_transport_backend();
    backend.initialize();

    std::array<std::uint8_t, ft::transport::TRANSPORT_METADATA_BYTES>                                        metadata {};
    alignas(4) std::array<std::uint8_t, ft::transport::TRANSPORT_CHUNK_BYTES>                                payload {};
    std::array<std::uint8_t, ft::transport::TRANSPORT_METADATA_BYTES + ft::transport::TRANSPORT_CHUNK_BYTES> wire_crc_input {};
    for (std::size_t index = 0U; index < metadata.size(); ++index) {
        metadata[index] = static_cast<std::uint8_t>(0x80U + index);
    }
    for (std::size_t index = 0U; index < payload.size(); ++index) {
        payload[index] = static_cast<std::uint8_t>(index * 11U + 3U);
    }
    std::copy(metadata.begin(), metadata.end(), wire_crc_input.begin());
    std::copy(payload.begin(), payload.end(), wire_crc_input.begin() + metadata.size());

    // A normal record CRC: the driver runs two DMA transfers (metadata byte-wide, then the
    // word-aligned payload in 32-bit words), and the result equals the reference CRC-32
    // over the metadata followed by the payload.
    std::uint32_t       record_crc = 0U;
    const std::uint32_t before_record = dma_config_count;
    backend.start_crc(metadata.data(), metadata.size(), payload.data(), payload.size());
    assert(backend.poll_crc(record_crc) == BackendPoll::PENDING);
    assert(backend.poll_crc(record_crc) == BackendPoll::DONE);
    assert(record_crc == crc32_ieee(wire_crc_input.data(), wire_crc_input.size()));
    assert(dma_config_count - before_record == 2U);
    assert(last_dma_width == DMAC_WIDTH_32_BIT);
    assert(sdk_test_dmac.Channels[DMAC_CHANNEL1].Control == payload.size() / sizeof(std::uint32_t));

    // A payload that is not word aligned falls back to byte-wide DMA with the same result.
    alignas(4) std::array<std::uint8_t, ft::transport::TRANSPORT_METADATA_BYTES + ft::transport::TRANSPORT_CHUNK_BYTES>
        unaligned {};
    std::copy(payload.begin(), payload.end(), unaligned.begin() + 1U);
    backend.start_crc(metadata.data(), metadata.size(), unaligned.data() + 1U, payload.size());
    assert(backend.poll_crc(record_crc) == BackendPoll::PENDING);
    assert(backend.poll_crc(record_crc) == BackendPoll::DONE);
    assert(record_crc == crc32_ieee(wire_crc_input.data(), wire_crc_input.size()));
    assert(last_dma_width == DMAC_WIDTH_8_BIT);

    // A stuck CRC DMA is halted by cancel_crc. The halt clears ACTIVE while the channel is
    // still enabled, and the cancel must leave the channel disabled with no source left.
    dma_mode = FakeDmaMode::STUCK;
    halt_clears_active = true;
    const std::uint32_t halt_active_clear_before = halt_active_clear_with_enable_count;
    backend.start_crc(metadata.data(), metadata.size(), payload.data(), payload.size());
    assert(DMAC_IsEnabledChannel(DMAC_CHANNEL1));
    assert((DMAC_GetConfiguration(DMAC_CHANNEL1) & (1U << DMAC_CHANNEL_ACTIVE_OFFSET)) != 0U);
    assert(backend.cancel_crc());
    assert(!DMAC_IsEnabledChannel(DMAC_CHANNEL1));
    assert(halt_active_clear_with_enable_count == halt_active_clear_before + 1U);
    assert((DMAC_GetConfiguration(DMAC_CHANNEL1) & (1U << DMAC_CHANNEL_ACTIVE_OFFSET)) == 0U);
    assert(last_dma_source == nullptr);
    halt_clears_active = false;

    // A STUCK DMA that is still ACTIVE cannot be cancelled: cancel_crc is refused until the
    // DMA reports idle. Only then does the cancel succeed.
    dma_mode = FakeDmaMode::STUCK;
    const std::uint32_t before_record_dma = dma_config_count;
    backend.start_crc(metadata.data(), metadata.size(), payload.data(), payload.size());
    assert(dma_config_count == before_record_dma + 1U);
    assert(backend.poll_crc(record_crc) == BackendPoll::PENDING);
    assert(!backend.cancel_crc());
    complete_stuck_dma();
    assert(backend.cancel_crc());

    // GPIO wiring must match the board: the chunk and capture-status pins are inputs,
    // AHB overflow is an input, and CAPTURE_CTRL and the camera mask are outputs. The
    // reads reflect the level register, and the outputs drive the pins only as the
    // backend sets them.
    using namespace ft::transport;
    assert(gpio_inputs[GPIO4] == (GPIO4_CHUNK_MASK | GPIO4_CAPTURE_STATUS));
    assert(gpio_inputs[GPIO9] == GPIO9_AHB_OVF);
    assert(gpio_outputs[GPIO9] == (GPIO9_CAPTURE_CTRL | GPIO9_CAMERA_MASK));
    assert((gpio_levels[GPIO9] & GPIO9_CAMERA_MASK) == 0U);
    backend.set_camera_mask(0x02U);
    assert((gpio_levels[GPIO9] & GPIO9_CAMERA_MASK) == 0x10U);
    backend.set_camera_mask(0x05U);
    assert((gpio_levels[GPIO9] & GPIO9_CAMERA_MASK) == 0x28U);
    backend.set_camera_mask(0U);
    assert((gpio_levels[GPIO9] & GPIO9_CAMERA_MASK) == 0U);
    assert(!backend.capture_status());
    gpio_levels[GPIO4] |= GPIO4_CAPTURE_STATUS;
    assert(backend.capture_status());
    gpio_levels[GPIO9] |= GPIO9_AHB_OVF;
    assert(backend.ahb_overflow());
    backend.set_capture_ctrl(true);
    assert((gpio_levels[GPIO9] & GPIO9_CAPTURE_CTRL) != 0U);
    backend.set_capture_ctrl(false);
    assert((gpio_levels[GPIO9] & GPIO9_CAPTURE_CTRL) == 0U);

    // SPI WRDMA: phase 0 is the command; phases 1 through 6 carry the address byte,
    // the 4 dummy bytes (8 quad clocks) and the header, four bytes per phase, with
    // the last three in phase 6; phase 7 carries the payload. Every byte must
    // appear once, in order, in the phase data words.
    std::array<std::uint8_t, TRANSPORT_HEADER_BYTES> header {};
    for (std::size_t index = 0U; index < header.size(); ++index) header[index] = (std::uint8_t) (index + 1U);
    std::array<std::uint8_t, SPI_WRDMA_PREAMBLE_BYTES + TRANSPORT_HEADER_BYTES> expected {};
    expected[0] = SPI_WRDMA_ADDRESS;
    for (std::size_t index = 0U; index < header.size(); ++index) expected[SPI_WRDMA_PREAMBLE_BYTES + index] = header[index];
    assert(backend.start_wrdma(header.data(), header.size(), payload.data(), payload.size()));
    assert(spi_phase_bytes[SPI_PHASE_0] == 1U);
    assert(sdk_test_spi1.PHASE_DATA[SPI_PHASE_0] == SPI_WRDMA_COMMAND);
    std::size_t transmitted = 0U;
    for (std::uint32_t phase = SPI_PHASE_1; phase <= SPI_PHASE_6; ++phase) {
        for (std::uint32_t byte = 0U; byte < spi_phase_bytes[phase]; ++byte) {
            assert(transmitted < expected.size());
            assert((std::uint8_t) (sdk_test_spi1.PHASE_DATA[phase] >> (byte * 8U)) == expected[transmitted]);
            ++transmitted;
        }
    }
    assert(transmitted == expected.size());
    assert(spi_phase_bytes[SPI_PHASE_6] == expected.size() % sizeof(std::uint32_t));
    assert(spi_phase_bytes[SPI_PHASE_7] == payload.size());
    // Once DMA channel 0 reports idle, poll_wrdma completes.
    set_channel_active(DMAC_CHANNEL0, false);
    assert(backend.poll_wrdma() == BackendPoll::DONE);

    // SPI WR_DONE: the single-line opcode, then the address and dummy bytes.
    assert(backend.start_wrdone());
    assert(spi_phase_bytes[SPI_PHASE_0] == 1U);
    assert(sdk_test_spi1.PHASE_DATA[SPI_PHASE_0] == SPI_WRDONE_COMMAND);
    assert(spi_phase_bytes[SPI_PHASE_1] == SPI_WRDONE_TRAILING_BYTES);
    assert(sdk_test_spi1.PHASE_DATA[SPI_PHASE_1] == 0U);
    assert(backend.poll_wrdone() == BackendPoll::DONE);

    test_uart_receive(backend);

    std::puts("SDK CRC qualification host register-stub tests passed");
    return 0;
}
