#include "transport/internal/spi_chunk_sender.hpp"

#include <board.h>

#include "transport/protocol/protocol_codec.hpp"

namespace ft::transport::internal {
namespace {

constexpr auto k_spi_dma_channel = DMAC_CHANNEL0;

}  // namespace

bool SpiChunkSender::send(
    std::uint8_t stream,
    const std::uint8_t* payload,
    TransportState& state
) {
    TransportHeader fields;
    fields.stream_id = stream;
    fields.capture_epoch = state.status.capture_epoch;
    fields.sequence = state.status.next_sequence[stream];
    fields.payload_bytes = k_transport_chunk_bytes;
    fields.frame_id = state.frame_id[stream];
    fields.frame_flags =
        (state.frame_end_pending[stream] ? k_chunk_flag_frame_end : 0U) |
        (state.capture_start_pending[stream] ? k_chunk_flag_capture_start : 0U);

    std::array<std::uint8_t, k_transport_header_bytes> header{};
    protocol::ProtocolCodec::build_header(header, fields, payload);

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
                header.data() + (phase - SPI_PHASE_2) * 4U
            )
        );
    }
    SPI_SetPhaseCtrl(
        SPI1,
        SPI_PHASE_7,
        SPI_PHASE_ACTION_TX,
        SPI_PHASE_MODE_QUAD,
        k_transport_chunk_bytes
    );

    DMAC_Config(
        k_spi_dma_channel,
        (std::uint32_t) payload,
        (std::uint32_t) &SPI1->PHASE_DATA[SPI_PHASE_7],
        DMAC_ADDR_INCR_ON,
        DMAC_ADDR_INCR_OFF,
        DMAC_WIDTH_32_BIT,
        DMAC_WIDTH_32_BIT,
        DMAC_BURST_1,
        DMAC_BURST_1,
        0U,
        DMAC_MEM_TO_PERIPHERAL_PERIPHERAL_CTRL,
        0U,
        SPI_TX_DMA_REQ(SPI1)
    );
    SPI_Start(SPI1, SPI_CTRL_PHASE_CNT8, SPI_CTRL_DMA_ON, SPI_INTERRUPT_OFF);
    SPI_WaitForDone(SPI1);
    const bool transfer_error = SPI_IsError(SPI1);
    DMAC_HaltChannel(k_spi_dma_channel);

    SPI_FLASH_SingleCmd(SPI1, k_spi_wrdone_command);
    if (transfer_error || SPI_IsError(SPI1)) {
        ++state.status.spi_errors;
        return false;
    }

    ++state.status.next_sequence[stream];
    ++state.status.records_sent;
    if (state.frame_end_pending[stream]) {
        ++state.frame_id[stream];
        state.frame_end_pending[stream] = false;
    }
    state.capture_start_pending[stream] = false;
    return true;
}

}  // namespace ft::transport::internal
