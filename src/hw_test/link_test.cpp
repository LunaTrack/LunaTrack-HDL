#include "hw_test/link_test.hpp"

#include <board.h>
#include <spi.h>
#include <system.h>
#include <util.h>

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

// The payload DMAs read 32-bit words, so the payload is stored as words and
// handed to the backend as bytes.
constexpr std::uint32_t PAYLOAD_WORDS = TRANSPORT_CHUNK_BYTES / sizeof(std::uint32_t);

std::uint32_t       payload_words[PAYLOAD_WORDS];
const std::uint8_t* payload = reinterpret_cast<const std::uint8_t*>(payload_words);

// Bytewise addition of two words with no carry between bytes, so each byte wraps
// modulo 256 on its own.
constexpr std::uint32_t BYTE_LOW_BITS = 0x7F7F7F7FU;
constexpr std::uint32_t BYTE_HIGH_BITS = 0x80808080U;
constexpr std::uint32_t EVERY_BYTE_ONE = 0x01010101U;

constexpr std::uint32_t add_bytes(std::uint32_t a, std::uint32_t b) {
    return ((a & BYTE_LOW_BITS) + (b & BYTE_LOW_BITS)) ^ ((a ^ b) & BYTE_HIGH_BITS);
}

// Payload byte i is (i + sequence) mod 256. Word k holds bytes 4k..4k+3 (little
// endian), and each word's bytes are 4 more than the previous word's.
constexpr std::uint32_t FIRST_WORD_BYTES = 0x03020100U;
constexpr std::uint32_t NEXT_WORD_STEP = 0x04040404U;

void fill_payload(std::uint32_t sequence) {
    std::uint32_t word = add_bytes(FIRST_WORD_BYTES, (sequence & 0xFFU) * EVERY_BYTE_ONE);

    for (std::uint32_t& target : payload_words) {
        target = word;
        word = add_bytes(word, NEXT_WORD_STEP);
    }
}

// SPI1 SCLK is SYSCLK divided by the 8-bit SCLK_DIV field, where 0 means 256.
// Production uses 6 (26.7 MHz). Dividers below 2 are out of the SDK's range, and
// odd dividers are refused: on the board, 5 gave the same WRDMA wire time as 4
// (stage 5 bring-up), so SCLK appears to run at SYSCLK / (divider rounded down
// to even) and the reported clock would be wrong.
constexpr std::uint32_t MIN_SPI_DIVIDER = 2U;
constexpr std::uint32_t MAX_SPI_DIVIDER = 256U;
constexpr std::uint32_t SCLK_DIV_FIELD_RANGE = 256U;
constexpr std::uint32_t HZ_PER_KHZ = 1000U;

std::uint32_t spi_clock_hz() {
    // NOLINTNEXTLINE(performance-no-int-to-ptr): SPI1 is a fixed peripheral address.
    const std::uint32_t field = (SPI1->CTRL & SPI_CTRL_SCLK_DIV_MASK) >> SPI_CTRL_SCLK_DIV_OFFSET;

    return SYS_GetSysClkFreq() / (field == 0U ? SCLK_DIV_FIELD_RANGE : field);
}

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
// WRDMA is split into the backend's register setup, the transaction on the wire
// (until SPI1 reports done) and the DMA halt that releases the payload.
enum Stage : std::uint8_t { POLL, FILL, CRC, VERIFY, READY, WRDMA_SETUP, WRDMA_WIRE, WRDMA_HALT, WRDONE, STAGE_COUNT };

constexpr const char* STAGE_NAMES[STAGE_COUNT]
    = { "poll", "fill", "CRC0", "check", "READY", "WRDMA setup", "wire", "halt", "WR_DONE" };

// Stages that the record sender also runs; the rest are hw-test only.
constexpr bool PRODUCTION_STAGE[STAGE_COUNT] = { true, false, true, false, true, true, true, true, true };

// SPI1 clocks per WRDMA: the single-line command (8), then the address, 4 dummy
// bytes, the 18-byte header and the payload at two clocks per quad byte.
constexpr std::uint32_t WRDMA_CLOCKS
    = 8U + (transport::SPI_WRDMA_PREAMBLE_BYTES + TRANSPORT_HEADER_BYTES + TRANSPORT_CHUNK_BYTES) * 2U;

constexpr std::uint32_t TENTHS = 10U;

// Stage timing reads the 32-bit mcycle CSR directly: backend.now_us() converts
// through a 64-bit division that costs microseconds and would distort the stages.
// mcycle wraps every 26.8 s at 160 MHz, far longer than any stage.
std::uint32_t cycles() {
    return (std::uint32_t) read_csr(mcycle);
}

std::uint32_t cycles_per_us() {
    return SYS_GetSysClkFreq() / (std::uint32_t) MICROSECONDS_PER_SECOND;
}

enum class Outcome : std::uint8_t { DONE, ERROR, TIMEOUT };

const char* to_string(Outcome outcome) {
    return outcome == Outcome::ERROR ? "ERROR" : "TIMEOUT";
}

// Polls a backend stage until it leaves PENDING or timeout_us passes.
template <typename Poll> Outcome wait_for(std::uint32_t timeout_us, Poll poll) {
    const std::uint32_t start = cycles();
    const std::uint32_t timeout = timeout_us * cycles_per_us();

    while (true) {
        const BackendPoll result = poll();

        if (result == BackendPoll::DONE) return Outcome::DONE;
        if (result == BackendPoll::ERROR) return Outcome::ERROR;
        if (cycles() - start >= timeout) return Outcome::TIMEOUT;
    }
}

// Prints cycles as microseconds with one decimal.
void print_us(std::uint64_t total_cycles, std::uint32_t per_us) {
    const std::uint64_t tenths = total_cycles * TENTHS / per_us;

    std::printf("%u.%u", (unsigned) (tenths / TENTHS), (unsigned) (tenths % TENTHS));
}

} // namespace

void LinkTest::start() {
    std::printf("\n===== stage 5: AG32 to C5 link =====\n");

    // Configures SPI1 (26.7 MHz QIO), UART1 (921600), CRC0, DMA and the GPIO lines,
    // and enables interrupts. The service stays STOPPED.
    this->service.initialize();
    this->report();
}

void LinkTest::poll() {
    this->service.poll();

    // Stage 7: while the service captures, SPI1 carries its camera records only.
    if (!this->auto_enabled || this->capturing()) return;

    TransportBackend&   backend = transport::internal::sdk_transport_backend();
    const std::uint32_t now = backend.now_us();

    if ((std::int32_t) (now - this->next_auto_us) < 0) return;

    // The C5 checks every record's CRC, so the bursts skip the software check and
    // run at the production rate.
    if (backend.c5_ready()) this->send_records(AUTO_BURST_RECORDS, true, false);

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

bool LinkTest::capturing() const {
    return this->service.status().capture_state != transport::CaptureState::STOPPED;
}

void LinkTest::report_capture() {
    static constexpr const char* STATE_NAMES[] = { "STOPPED", "STARTING", "RUNNING", "STOPPING", "FAULT" };

    const transport::TransportStatus& status = this->service.status();

    if (!this->capturing() && !this->reported_capture) return;

    // One last line after the capture ends shows its final counters.
    this->reported_capture = this->capturing();

    const std::uint32_t records = status.records_sent - this->previous_records;

    this->previous_records = status.records_sent;

    // Kept short: the logger blocks the main loop while it prints, about 9 ms
    // for this line, and the chunk queues must not fill meanwhile.
    std::printf("capture: %s epoch %u | %u rec/s sent %u | seq %u/%u/%u pend %u/%u/%u | ovr src %u q %u | err crc %u "
                "dma %u spi %u\n",
                STATE_NAMES[(unsigned) status.capture_state],
                (unsigned) status.capture_epoch,
                (unsigned) records,
                (unsigned) status.records_sent,
                (unsigned) status.next_sequence[0],
                (unsigned) status.next_sequence[1],
                (unsigned) status.next_sequence[2],
                (unsigned) status.pending_chunks[0],
                (unsigned) status.pending_chunks[1],
                (unsigned) status.pending_chunks[2],
                (unsigned) status.source_overruns,
                (unsigned) status.queue_overruns,
                (unsigned) status.crc_errors,
                (unsigned) status.dma_errors,
                (unsigned) status.spi_errors);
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

void LinkTest::set_spi_divider(std::uint32_t divider) {
    if (divider < MIN_SPI_DIVIDER || divider > MAX_SPI_DIVIDER || divider % 2U != 0U) {
        std::printf("link: SPI divider must be even, %u..%u\n", (unsigned) MIN_SPI_DIVIDER, (unsigned) MAX_SPI_DIVIDER);
        return;
    }

    // SPI_Start() keeps SCLK_DIV, so the new divider holds for every later
    // transaction. Field value 0 means 256.
    // NOLINTNEXTLINE(performance-no-int-to-ptr): SPI1 is a fixed peripheral address.
    MODIFY_REG(SPI1->CTRL, SPI_CTRL_SCLK_DIV_MASK, (divider % SCLK_DIV_FIELD_RANGE) << SPI_CTRL_SCLK_DIV_OFFSET);

    std::printf("link: SPI1 SCLK = SYSCLK / %u = %u kHz\n", (unsigned) divider, (unsigned) (spi_clock_hz() / HZ_PER_KHZ));
}

void LinkTest::toggle_auto() {
    this->auto_enabled = !this->auto_enabled;
    std::printf("link: automatic bursts %s\n", this->auto_enabled ? "on" : "off");
}

void LinkTest::send_records(std::uint32_t count, bool quiet, bool verify) {
    if (this->capturing()) {
        std::printf("link: the transport service is capturing (stage 7); stop it from the PC first\n");
        return;
    }

    TransportBackend& backend = transport::internal::sdk_transport_backend();

    // A new epoch per run restarts the C5's sequence check. The epoch is never 0.
    this->epoch = (std::uint16_t) (this->epoch + 1U);
    if (this->epoch == 0U) this->epoch = 1U;

    std::array<std::uint8_t, TRANSPORT_HEADER_BYTES> header {};
    std::uint64_t                                    stage_cycles[STAGE_COUNT] = {};
    const std::uint32_t                              per_us = cycles_per_us();
    std::uint32_t                                    sent = 0U;
    std::uint32_t                                    crc_mismatches = 0U;
    std::uint32_t                                    ready_waits = 0U;
    const char*                                      failure = nullptr;
    Outcome                                          failure_outcome = Outcome::DONE;

    if (!quiet) {
        std::printf("link: sending %u records, epoch %u, stream %u, SPI %u kHz, software CRC check %s\n",
                    (unsigned) count,
                    (unsigned) this->epoch,
                    (unsigned) LINK_STREAM,
                    (unsigned) (spi_clock_hz() / HZ_PER_KHZ),
                    verify ? "on" : "off");
    }

    const std::uint32_t run_start = backend.now_us();

    for (std::uint32_t sequence = 0U; sequence < count; sequence++) {
        std::uint32_t mark = cycles();

        // Advances the stage clock and charges the elapsed time to stage.
        auto charge = [&](Stage stage) {
            const std::uint32_t now = cycles();

            stage_cycles[stage] += now - mark;
            mark = now;
        };

        // Keep answering control requests between records, as the worker loop does.
        this->service.poll();
        charge(POLL);

        fill_payload(sequence);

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

        const Outcome crc_outcome = wait_for(STAGE_TIMEOUT_US, [&] { return backend.poll_crc(crc0); });

        if (crc_outcome != Outcome::DONE) {
            backend.cancel_crc();
            failure = "CRC0";
            failure_outcome = crc_outcome;
            break;
        }

        // The software check below is hw-test only, so it is charged apart from CRC0.
        charge(CRC);

        const std::uint32_t software = verify ? crc32_update(crc32_update(CRC32_INITIAL, header.data(), TRANSPORT_METADATA_BYTES),
                                                             payload,
                                                             TRANSPORT_CHUNK_BYTES)
                                                    ^ CRC32_INITIAL
                                              : crc0;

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

        charge(WRDMA_SETUP);

        // NOLINTNEXTLINE(performance-no-int-to-ptr): SPI1 is a fixed peripheral address.
        Outcome wrdma_outcome
            = wait_for(STAGE_TIMEOUT_US, [] { return SPI_IsDone(SPI1) ? BackendPoll::DONE : BackendPoll::PENDING; });

        charge(WRDMA_WIRE);

        if (wrdma_outcome == Outcome::DONE) wrdma_outcome = wait_for(STAGE_TIMEOUT_US, [&] { return backend.poll_wrdma(); });

        if (wrdma_outcome != Outcome::DONE) {
            backend.cancel_wrdma();
            failure = "WRDMA";
            failure_outcome = wrdma_outcome;
            break;
        }

        charge(WRDMA_HALT);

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

            const Outcome wrdone_outcome = wait_for(STAGE_TIMEOUT_US, [&] { return backend.poll_wrdone(); });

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

    if (sent == 0U) return;

    std::uint64_t production_cycles = 0U;

    std::printf("link: average us per record:");
    for (std::uint8_t stage = 0U; stage < STAGE_COUNT; stage++) {
        std::printf(" %s ", STAGE_NAMES[stage]);
        print_us(stage_cycles[stage] / sent, per_us);
        if (PRODUCTION_STAGE[stage]) production_cycles += stage_cycles[stage];
    }
    std::printf("\n");

    // The record sender's own stages alone, without the test's fill and software check.
    const std::uint64_t production_us = production_cycles / per_us;

    std::printf("link: production stages ");
    print_us(production_cycles / sent, per_us);
    std::printf(" us per record, %u.%02u Mbps; wire time at %u kHz should be about ",
                production_us > 0U ? (unsigned) (bits / production_us) : 0U,
                production_us > 0U ? (unsigned) (bits * PERCENT / production_us % PERCENT) : 0U,
                (unsigned) (spi_clock_hz() / HZ_PER_KHZ));
    print_us((std::uint64_t) WRDMA_CLOCKS * SYS_GetSysClkFreq() / spi_clock_hz(), per_us);
    std::printf(" us\n");
}

} // namespace ft::hw_test
