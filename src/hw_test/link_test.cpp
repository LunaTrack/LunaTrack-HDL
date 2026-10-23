#include "hw_test/link_test.hpp"

#include <spi.h>

#include <array>
#include <cstdio>

#include "transport/internal/transport_backend.hpp"
#include "transport/protocol/protocol_codec.hpp"
#include "transport/transport_types.hpp"

namespace ft::hw_test {

namespace {

using transport::BackendPoll;
using transport::TRANSPORT_CHUNK_BYTES;
using transport::TRANSPORT_CRC_OFFSET;
using transport::TRANSPORT_HEADER_BYTES;
using transport::TRANSPORT_METADATA_BYTES;
using transport::TRANSPORT_RECORD_BYTES;
using transport::internal::TransportBackend;
using transport::protocol::ProtocolCodec;

// Stream 2 is the DVP2 camera stream, so the records look like that camera's.
constexpr std::uint8_t LINK_STREAM = 2U;

// The production worker allows 1 ms per CRC, WRDMA and WR_DONE stage. READY gets
// longer: a C5 that is still starting may hold it low for a while.
constexpr std::uint32_t STAGE_TIMEOUT_US = 1000U;
constexpr std::uint32_t READY_TIMEOUT_US = 100000U;

// Automatic bursts: 1000 records (about a quarter of a second), then a pause in
// which the console and the control channel get the loop to themselves.
constexpr std::uint32_t AUTO_BURST_RECORDS = 1000U;
constexpr std::uint32_t AUTO_PAUSE_US = 50000U;

// Custom record close: up to 16 zero bytes after the opcode (phases 1-4). An
// ESP32 slave command with the 0xA0 prefix takes its address and dummy on four lines.
constexpr std::uint8_t MAX_WRDONE_TRAILING_BYTES = 16U;
constexpr std::uint8_t QIO_COMMAND_PREFIX = 0xA0U;

constexpr std::uint32_t MAX_MISMATCH_REPORTS = 3U;
constexpr std::uint64_t MICROSECONDS_PER_SECOND = 1000000U;
constexpr std::uint32_t BITS_PER_BYTE = 8U;
constexpr std::uint32_t PERCENT = 100U;

// The payload DMA reads 32-bit words, so the buffer is word aligned.
alignas(4) std::uint8_t payload[TRANSPORT_CHUNK_BYTES];

// CRC-32/ISO-HDLC, the record CRC, as an independent software reference for CRC0.
constexpr std::uint32_t CRC32_POLYNOMIAL = 0xEDB88320U;
constexpr std::uint32_t CRC32_INITIAL = 0xFFFFFFFFU;

constexpr std::array<std::uint32_t, 256> make_crc32_table() {
    std::array<std::uint32_t, 256> table {};

    for (std::uint32_t index = 0U; index < table.size(); index++) {
        std::uint32_t value = index;

        for (int bit = 0; bit < 8; bit++) value = (value & 1U) != 0U ? (value >> 1U) ^ CRC32_POLYNOMIAL : value >> 1U;

        table[index] = value;
    }

    return table;
}

constexpr std::array<std::uint32_t, 256> CRC32_TABLE = make_crc32_table();

std::uint32_t crc32_update(std::uint32_t crc, const std::uint8_t* data, std::size_t bytes) {
    for (std::size_t index = 0U; index < bytes; index++) crc = CRC32_TABLE[(crc ^ data[index]) & 0xFFU] ^ (crc >> 8U);

    return crc;
}

// The record stages, in order, with the time each one took summed over a run.
enum Stage : std::uint8_t { FILL, CRC, VERIFY, READY, WRDMA, WRDONE, STAGE_COUNT };

constexpr const char* STAGE_NAMES[STAGE_COUNT] = { "fill", "CRC0", "check", "READY", "WRDMA", "WR_DONE" };

enum class Outcome : std::uint8_t { DONE, ERROR, TIMEOUT };

const char* to_string(Outcome outcome) {
    return outcome == Outcome::ERROR ? "ERROR" : "TIMEOUT";
}

// Polls a backend stage until it leaves PENDING or timeout_us passes.
template <typename Poll> Outcome wait_for(const TransportBackend& backend, std::uint32_t timeout_us, Poll poll) {
    const std::uint32_t start = backend.now_us();

    while (true) {
        const BackendPoll result = poll();

        if (result == BackendPoll::DONE) return Outcome::DONE;
        if (result == BackendPoll::ERROR) return Outcome::ERROR;
        if (backend.now_us() - start >= timeout_us) return Outcome::TIMEOUT;
    }
}

} // namespace

void LinkTest::start() {
    std::printf("\n===== stage 5: AG32 to C5 link =====\n");

    // Configures SPI1 (20 MHz QIO), UART1 (921600), CRC0, DMA and the GPIO lines,
    // and enables interrupts. The service stays STOPPED.
    this->service.initialize();
    this->report();
}

void LinkTest::poll() {
    this->service.poll();

    if (!this->auto_enabled) return;

    TransportBackend&   backend = transport::internal::sdk_transport_backend();
    const std::uint32_t now = backend.now_us();

    if ((std::int32_t) (now - this->next_auto_us) < 0) return;

    if (backend.c5_ready()) this->send_records(AUTO_BURST_RECORDS, true);

    this->next_auto_us = backend.now_us() + AUTO_PAUSE_US;
}

void LinkTest::report() const {
    const transport::TransportStatus& status = this->service.status();

    std::printf("link: C5 READY=%u, automatic bursts %s, control CRC errors %u, format errors %u\n",
                transport::internal::sdk_transport_backend().c5_ready() ? 1U : 0U,
                this->auto_enabled ? "on" : "off",
                (unsigned) status.control_crc_errors,
                (unsigned) status.control_format_errors);
}

void LinkTest::set_wrdone(std::uint8_t opcode, std::uint8_t trailing_bytes) {
    // Phases 1-7 carry at most four bytes each.
    if (trailing_bytes > MAX_WRDONE_TRAILING_BYTES) trailing_bytes = MAX_WRDONE_TRAILING_BYTES;

    this->wrdone_opcode = opcode;
    this->wrdone_trailing = trailing_bytes;

    std::printf("link: records close with 0x%02X + %u zero bytes on %s (%s)\n",
                (unsigned) opcode,
                (unsigned) trailing_bytes,
                (opcode & QIO_COMMAND_PREFIX) == QIO_COMMAND_PREFIX ? "four lines" : "one line",
                this->uses_production_wrdone() ? "production WR_DONE" : "hw-test transaction");
}

bool LinkTest::uses_production_wrdone() const {
    return this->wrdone_opcode == transport::SPI_WRDONE_COMMAND && this->wrdone_trailing == transport::SPI_WRDONE_TRAILING_BYTES;
}

bool LinkTest::send_custom_wrdone() const {
    const TransportBackend& backend = transport::internal::sdk_transport_backend();
    const bool              quad = (this->wrdone_opcode & QIO_COMMAND_PREFIX) == QIO_COMMAND_PREFIX;

    SPI_SetPhaseCtrl(SPI1, SPI_PHASE_0, SPI_PHASE_ACTION_TX, SPI_PHASE_MODE_SINGLE, 1U);
    SPI_SetPhaseData(SPI1, SPI_PHASE_0, this->wrdone_opcode);

    // Zero bytes after the opcode, four per phase.
    std::uint32_t phases = 1U;

    for (std::uint32_t remaining = this->wrdone_trailing; remaining > 0U; phases++) {
        const std::uint32_t bytes = remaining < sizeof(std::uint32_t) ? remaining : sizeof(std::uint32_t);

        SPI_SetPhaseCtrl(SPI1,
                         (SPI_PhaseNumberTypeDef) phases,
                         SPI_PHASE_ACTION_TX,
                         quad ? SPI_PHASE_MODE_QUAD : SPI_PHASE_MODE_SINGLE,
                         bytes);
        SPI_SetPhaseData(SPI1, (SPI_PhaseNumberTypeDef) phases, 0U);
        remaining -= bytes;
    }

    // The phase count field holds the number of phases minus one.
    SPI_Start(SPI1, (SPI_PhaseCntTypeDef) ((phases - 1U) << SPI_CTRL_PHASE_CNT_OFFSET), SPI_CTRL_DMA_OFF, SPI_INTERRUPT_OFF);

    const std::uint32_t start = backend.now_us();

    while (!SPI_IsDone(SPI1)) {
        if (backend.now_us() - start >= STAGE_TIMEOUT_US) {
            SPI_Reset(SPI1);
            return false;
        }
    }

    return !SPI_IsError(SPI1);
}

void LinkTest::toggle_auto() {
    this->auto_enabled = !this->auto_enabled;
    std::printf("link: automatic bursts %s\n", this->auto_enabled ? "on" : "off");
}

void LinkTest::send_records(std::uint32_t count, bool quiet) {
    TransportBackend& backend = transport::internal::sdk_transport_backend();

    // A new epoch per run restarts the C5's sequence check. The epoch is never 0.
    this->epoch = (std::uint16_t) (this->epoch + 1U);
    if (this->epoch == 0U) this->epoch = 1U;

    std::array<std::uint8_t, TRANSPORT_HEADER_BYTES> header {};
    std::uint32_t                                    stage_us[STAGE_COUNT] = {};
    std::uint32_t                                    sent = 0U;
    std::uint32_t                                    crc_mismatches = 0U;
    std::uint32_t                                    ready_waits = 0U;
    const char*                                      failure = nullptr;
    Outcome                                          failure_outcome = Outcome::DONE;

    if (!quiet) {
        std::printf("link: sending %u records, epoch %u, stream %u\n",
                    (unsigned) count,
                    (unsigned) this->epoch,
                    (unsigned) LINK_STREAM);
    }

    const std::uint32_t run_start = backend.now_us();

    for (std::uint32_t sequence = 0U; sequence < count; sequence++) {
        // Keep answering control requests between records.
        this->service.poll();

        std::uint32_t mark = backend.now_us();

        // Advances the stage clock and charges the elapsed time to stage.
        auto charge = [&](Stage stage) {
            const std::uint32_t now = backend.now_us();

            stage_us[stage] += now - mark;
            mark = now;
        };

        for (std::size_t index = 0U; index < TRANSPORT_CHUNK_BYTES; index++) payload[index] = (std::uint8_t) (index + sequence);

        transport::TransportHeader fields;

        fields.stream_id = LINK_STREAM;
        fields.capture_epoch = this->epoch;
        fields.sequence = sequence;
        fields.payload_bytes = (std::uint16_t) TRANSPORT_CHUNK_BYTES;
        ProtocolCodec::build_metadata(header, fields);
        charge(FILL);

        // CRC0 over the 14 metadata bytes, then the payload, as the record sender does.
        std::uint32_t crc0 = 0U;

        backend.start_crc(header.data(), TRANSPORT_METADATA_BYTES, payload, TRANSPORT_CHUNK_BYTES);

        const Outcome crc_outcome = wait_for(backend, STAGE_TIMEOUT_US, [&] { return backend.poll_crc(crc0); });

        if (crc_outcome != Outcome::DONE) {
            backend.cancel_crc();
            failure = "CRC0";
            failure_outcome = crc_outcome;
            break;
        }

        // The software check below is hw-test only, so it is charged apart from CRC0.
        charge(CRC);

        const std::uint32_t software
            = crc32_update(crc32_update(CRC32_INITIAL, header.data(), TRANSPORT_METADATA_BYTES), payload, TRANSPORT_CHUNK_BYTES)
              ^ CRC32_INITIAL;

        if (crc0 != software) {
            if (crc_mismatches < MAX_MISMATCH_REPORTS) {
                std::printf("link: sequence %u CRC0 0x%08X, software 0x%08X\n",
                            (unsigned) sequence,
                            (unsigned) crc0,
                            (unsigned) software);
            }

            crc_mismatches++;
        }

        // CRC0's value goes on the wire, so the C5's CRC check covers CRC0 as well.
        ProtocolCodec::write_le32(header.data() + TRANSPORT_CRC_OFFSET, crc0);
        charge(VERIFY);

        // WAIT_READY: the C5 has posted a receive buffer.
        if (!backend.c5_ready()) {
            ready_waits++;

            const std::uint32_t wait_start = backend.now_us();

            while (!backend.c5_ready() && backend.now_us() - wait_start < READY_TIMEOUT_US) {
            }

            if (!backend.c5_ready()) {
                failure = "READY";
                failure_outcome = Outcome::TIMEOUT;
                break;
            }
        }

        charge(READY);

        if (!backend.start_wrdma(header.data(), header.size(), payload, TRANSPORT_CHUNK_BYTES)) {
            failure = "WRDMA start";
            failure_outcome = Outcome::ERROR;
            break;
        }

        const Outcome wrdma_outcome = wait_for(backend, STAGE_TIMEOUT_US, [&] { return backend.poll_wrdma(); });

        if (wrdma_outcome != Outcome::DONE) {
            backend.cancel_wrdma();
            failure = "WRDMA";
            failure_outcome = wrdma_outcome;
            break;
        }

        charge(WRDMA);

        if (!this->uses_production_wrdone()) {
            if (!this->send_custom_wrdone()) {
                failure = "custom WR_DONE";
                failure_outcome = Outcome::TIMEOUT;
                break;
            }
        } else {
            if (!backend.start_wrdone()) {
                failure = "WR_DONE start";
                failure_outcome = Outcome::ERROR;
                break;
            }

            const Outcome wrdone_outcome = wait_for(backend, STAGE_TIMEOUT_US, [&] { return backend.poll_wrdone(); });

            if (wrdone_outcome != Outcome::DONE) {
                backend.cancel_wrdone();
                failure = "WR_DONE";
                failure_outcome = wrdone_outcome;
                break;
            }
        }

        charge(WRDONE);
        sent++;
    }

    const std::uint32_t elapsed = backend.now_us() - run_start;

    if (failure != nullptr) {
        std::printf("link: epoch %u stopped at record %u: %s %s\n",
                    (unsigned) this->epoch,
                    (unsigned) sent,
                    failure,
                    to_string(failure_outcome));
    }

    if (quiet) return;

    const std::uint64_t bits = (std::uint64_t) sent * TRANSPORT_RECORD_BYTES * BITS_PER_BYTE;
    const std::uint32_t mbps_x100 = elapsed > 0U ? (std::uint32_t) (bits * PERCENT / elapsed) : 0U;

    std::printf("link: %u records in %u us, %u records/s, %u.%02u Mbps; CRC0 mismatches %u, READY waits %u\n",
                (unsigned) sent,
                (unsigned) elapsed,
                elapsed > 0U ? (unsigned) ((std::uint64_t) sent * MICROSECONDS_PER_SECOND / elapsed) : 0U,
                (unsigned) (mbps_x100 / PERCENT),
                (unsigned) (mbps_x100 % PERCENT),
                (unsigned) crc_mismatches,
                (unsigned) ready_waits);

    if (sent > 0U) {
        std::printf("link: average us per record:");
        for (std::uint8_t stage = 0U; stage < STAGE_COUNT; stage++) {
            std::printf(" %s %u", STAGE_NAMES[stage], (unsigned) (stage_us[stage] / sent));
        }
        std::printf("\n");
    }
}

} // namespace ft::hw_test
