#include "Vahb_wrapper.h"
#include "sim_support.hpp"

#include <algorithm>
#include <array>
#include <cstdint>
#include <exception>
#include <iostream>
#include <string>
#include <tuple>
#include <vector>

namespace {

constexpr uint32_t ring_base = 0x20010000U;
constexpr uint32_t ring_halfwords = 10500U;
constexpr uint32_t words_per_camera = 11000U;

uint16_t payload(uint32_t cam, uint32_t index) {
    return static_cast<uint16_t>((index * 17U) ^ (cam * 0x5555U));
}

class AhbBench {
public:
    explicit AhbBench(const sim::Options& options) : simulation(options), random(options.seed) {}

    void run() {
        auto& model = simulation.model;
        model.word_valid = 0;
        model.stop_request = 0;
        model.hreadyout = 1;
        simulation.reset();
        sim::require(model.reset_clean, "AHB initial reset ownership");

        // Preserve the back-to-back same-camera reservation case.
        for (uint32_t cam = 0; cam < 3; ++cam) {
            for (uint32_t index = 0; index < 16; ++index) send(cam, index, false);
        }
        idle(1);
        for (uint32_t index = 16; index < words_per_camera; ++index) {
            if (index == 699 || index == 996) boundary_stall_until = cycles + 30;
            for (uint32_t cam = 0; cam < 3; ++cam) send(cam, index, (index + 1) % 997 == 0);
            idle(1);
            idle(index % 7 == 6 ? 8 : 7);
        }
        idle(3000);
        require_drained(words_per_camera, words_per_camera, words_per_camera);
        sim::require(grouped_writes > 0 && low_halfwords > 0 && high_halfwords > 0,
                     "AHB grouped and both halfword lane coverage");
        sim::require(wraps == 3, "AHB ring wrap coverage for every camera");
        sim::require(long_stall_cycles == 800, "AHB 800-cycle stall coverage");
        sim::require(boundary_stall_cycles > 0, "AHB chunk/frame boundary stalls exercised");
        std::cout << "TB_AHB_PIPELINE PASS: 11000 words/camera, grouped 32-bit writes, "
                  << "ring wraps, stalls, max occupancy=" << max_occupancy << '\n';

        // Queue frame-ending words while the bus is held, then request STOP.
        // The accepted FIFO entries must drain before writer reset is allowed.
        forced_ready = 0;
        model.stop_request = 0;
        for (uint32_t cam = 0; cam < 3; ++cam) send(cam, words_per_camera, true);
        idle(10);
        sim::require(model.hsel && !model.hreadyout, "AHB reset has an in-flight stalled transfer");
        model.word_valid = 0;
        model.stop_request = 1;
        idle(10);
        sim::require(!model.drain_done, "AHB drain completed through a stalled transfer");
        forced_ready = 1;
        idle(300);
        sim::require(model.drain_done && !model.hsel && received == sent,
                     "AHB STOP did not drain accepted ownership");

        // An orphan halfword is deliberately excluded from the drain count
        // and is discarded by the following writer reset. It must not pair
        // with the next epoch's first halfword.
        model.stop_request = 0;
        simulation.reset();
        sim::require(model.reset_clean && model.wr_ptr == 0 && model.rd_ptr == 0 &&
                     !model.enqueue_valid, "AHB reset did not discard queued ownership/events");
        pending = false;
        hold_previous = false;
        sent.fill(0);
        received.fill(0);
        for (auto& boundaries : frame_boundaries) boundaries.clear();
        boundary_stall_until = 0;
        model.stop_request = 0;
        check_cadence = true;
        last_completion_cycle = cycles;
        send(0, 0, false);
        model.word_valid = 0;
        model.stop_request = 1;
        idle(10);
        sim::require(model.drain_done && model.wr_ptr == 0,
                     "AHB STOP did not discard orphan halfword");
        model.stop_request = 0;
        simulation.reset();
        sim::require(model.reset_clean, "AHB orphan reset ownership");
        last_completion_cycle = cycles;
        sent.fill(0);
        received.fill(0);
        for (auto& boundaries : frame_boundaries) boundaries.clear();
        pending = false;
        hold_previous = false;
        for (uint32_t index = 0; index < 32; ++index) send(0, index, false);
        idle(10);
        forced_ready = 1;
        idle(200);
        require_drained(32, 0, 0);
        sim::require(cadence_checks == 15, "AHB all backlog completion intervals checked");
        std::cout << "TB_AHB_PIPELINE RESET PASS: stalled grouped writes discard and fresh ring restart\n"
                  << "TB_AHB_PIPELINE CADENCE PASS: grouped payload cadence remains within "
                  << "three/four clocks after stalled backlog release\n";

        // Four singles consume remaining 4, 3, 2 and 1 in the first chunk;
        // the next chunk ends with an ordinary pair and a frame boundary.
        // Stall the actual terminal data phases, including the STOP drain.
        model.stop_request = 0;
        simulation.reset();
        sim::require(model.reset_clean, "AHB boundary epoch reset ownership");
        sent.fill(0);
        received.fill(0);
        for (auto& boundaries : frame_boundaries) boundaries.clear();
        pending = false;
        hold_previous = false;
        check_cadence = false;
        directed_boundaries = true;
        forced_ready = -1;
        for (uint32_t index = 0; index < 1400; ++index) {
            for (uint32_t cam = 0; cam < 3; ++cam)
                send(cam, index, index == 696 || index == 698 || index == 1399);
            if (index != 1399) idle(9);
        }
        model.word_valid = 0;
        model.stop_request = 1;
        idle(500);
        require_drained(1400, 1400, 1400);
        sim::require(model.drain_done && single_chunk_ends == 3 && pair_chunk_ends == 3 &&
                     terminal_stalls == 6 && stopped_terminal_stalls > 0,
                     "AHB single/pair terminal stall and STOP coverage");
        simulation.reset();
        sim::require(model.reset_clean, "AHB terminal predicates reset after STOP");
        std::cout << "TB_AHB_PIPELINE BOUNDARY PASS: all cameras, remaining 4/3/2/1, "
                  << "three single and three paired chunk terminals, six data stalls, STOP/reset\n";
    }

private:
    using BusFields = std::tuple<uint32_t, uint32_t, uint8_t, uint8_t, uint8_t, uint8_t, uint8_t>;

    sim::Simulation<Vahb_wrapper> simulation;
    sim::Random random;
    std::array<uint32_t, 3> sent{};
    std::array<uint32_t, 3> received{};
    std::array<std::vector<uint32_t>, 3> frame_boundaries{};
    std::array<uint32_t, 3> stalled_terminal_index{UINT32_MAX, UINT32_MAX, UINT32_MAX};
    uint64_t cycles = 0;
    uint64_t boundary_stall_until = 0;
    uint64_t last_completion_cycle = 0;
    uint32_t max_occupancy = 0;
    uint32_t grouped_writes = 0;
    uint32_t low_halfwords = 0;
    uint32_t high_halfwords = 0;
    uint32_t wraps = 0;
    uint32_t long_stall_cycles = 0;
    uint32_t boundary_stall_cycles = 0;
    uint32_t cadence_checks = 0;
    uint32_t single_chunk_ends = 0;
    uint32_t pair_chunk_ends = 0;
    uint32_t terminal_stalls = 0;
    uint32_t stopped_terminal_stalls = 0;
    uint32_t data_cam = 0;
    uint32_t data_index = 0;
    uint32_t address_index = 0;
    uint32_t data_size = 0;
    int forced_ready = -1;
    bool pending = false;
    bool hold_previous = false;
    bool check_cadence = false;
    bool directed_boundaries = false;
    BusFields saved_fields{};

    BusFields bus_fields() const {
        const auto& model = simulation.model;
        return {model.haddr, model.hwdata, model.htrans, model.hsize,
                model.hburst, model.hwrite, model.hsel};
    }

    std::string location() const {
        return " camera=" + std::to_string(data_cam) + " index=" + std::to_string(data_index) +
               " cycle=" + std::to_string(cycles);
    }

    void step() {
        auto& model = simulation.model;
        ++cycles;
        if (directed_boundaries && pending && (data_index + data_size) % 700 == 0 &&
            stalled_terminal_index[data_cam] != data_index) {
            stalled_terminal_index[data_cam] = data_index;
            boundary_stall_until = cycles + 20;
            ++terminal_stalls;
            if (model.stop_request) ++stopped_terminal_stalls;
        }
        if (forced_ready >= 0) {
            model.hreadyout = forced_ready != 0;
        } else if (cycles < boundary_stall_until || (cycles >= 1800 && cycles < 2600)) {
            model.hreadyout = 0;
            if (cycles >= 1800 && cycles < 2600) ++long_stall_cycles;
            if (cycles < boundary_stall_until) ++boundary_stall_cycles;
        } else {
            model.hreadyout = random.bounded(4) != 0;
        }
        simulation.eval();
        // Sample accepted bus phases before the rising evaluation; compare
        // completion-time events after the RTL's nonblocking updates settle.
        simulation.tick([this] { before_rising(); }, [this] { after_rising(); });
    }

    void send(uint32_t cam, uint32_t index, bool frame_end) {
        auto& model = simulation.model;
        model.word_valid = 1;
        model.word_sel = cam;
        model.word_data = payload(cam, index);
        model.word_frame_end = frame_end;
        step();
    }

    void idle(uint32_t count) {
        simulation.model.word_valid = 0;
        for (uint32_t index = 0; index < count; ++index) step();
    }

    void before_rising() {
        const auto& model = simulation.model;
        if (hold_previous) sim::require(bus_fields() == saved_fields, "AHB fields changed through stall");
        hold_previous = !model.hreadyout && model.hsel;
        saved_fields = bus_fields();
        sim::require(model.hready == model.hreadyout, "AHB HREADY feedback");
        if (model.word_valid) {
            sim::require(model.word_sel < 3, "AHB producer camera tag");
            ++sent[model.word_sel];
            if (model.word_frame_end) frame_boundaries[model.word_sel].push_back(sent[model.word_sel]);
        }
        if (model.hreadyout) {
            if (pending) complete();
            pending = (model.htrans & 2U) != 0;
            if (pending) accept_address();
        }
        uint32_t occupancy = 0;
        for (uint32_t cam = 0; cam < 3; ++cam) {
            sim::require(received[cam] <= sent[cam], "AHB completion exceeded accepted input");
            occupancy += sent[cam] - received[cam];
        }
        max_occupancy = std::max(max_occupancy, occupancy);
    }

    void accept_address() {
        const auto& model = simulation.model;
        sim::require(model.haddr >= ring_base && model.haddr < ring_base + 3 * ring_halfwords * 2,
                     "AHB address outside camera rings");
        sim::require((model.haddr & 1U) == 0, "AHB halfword address alignment");
        address_index = (model.haddr - ring_base) / 2;
        data_cam = address_index / ring_halfwords;
        data_index = received[data_cam];
        sim::require(address_index == data_cam * ring_halfwords + data_index % ring_halfwords,
                     "AHB ring wrap address" + location());
        sim::require((model.hsize == 1 || model.hsize == 2) && model.hburst == 0 &&
                     model.htrans == 2 && model.hwrite && model.hsel, "AHB controls" + location());
        data_size = model.hsize == 2 ? 2 : 1;
        sim::require(data_size != 2 || (model.haddr & 3U) == 0, "AHB word address alignment");
        if (data_index == ring_halfwords) ++wraps;
    }

    void complete() {
        const auto& model = simulation.model;
        sim::require(data_index == received[data_cam], "AHB address/data sequence" + location());
        if (check_cadence && received[0] >= 2) {
            const auto interval = cycles - last_completion_cycle;
            sim::require(interval >= 3 && interval <= 4,
                         "AHB unstalled cadence=" + std::to_string(interval));
            ++cadence_checks;
        }
        last_completion_cycle = cycles;
        uint32_t expected = payload(data_cam, data_index);
        if (data_size == 2) {
            expected |= static_cast<uint32_t>(payload(data_cam, data_index + 1)) << 16;
            ++grouped_writes;
        } else if ((address_index & 1U) != 0) {
            expected <<= 16;
            ++high_halfwords;
        } else {
            ++low_halfwords;
        }
        sim::require(model.hwdata == expected, "AHB payload/lane mismatch" + location());
        received[data_cam] += data_size;
        if (directed_boundaries && received[data_cam] % 700 == 0) {
            if (data_size == 1) ++single_chunk_ends;
            else ++pair_chunk_ends;
        }
    }

    void after_rising() {
        const auto& model = simulation.model;
        for (uint32_t cam = 0; cam < 3; ++cam) {
            sim::require(((model.interrupts >> cam) & 1U) == (received[cam] / 700) % 2,
                         "AHB chunk toggle camera=" + std::to_string(cam));
            // Frame GPIO is a snapshot taken only when the chunk completes.
            // A frame boundary in the following chunk must not be visible to
            // the ISR sampling the current chunk.
            const auto visible_words = (received[cam] / 700) * 700;
            const auto& boundaries = frame_boundaries[cam];
            const auto expected_frames =
                (std::upper_bound(boundaries.begin(), boundaries.end(), visible_words) -
                 boundaries.begin()) % 2;
            sim::require(((model.frame_ends >> cam) & 1U) == expected_frames,
                         "AHB frame toggle camera=" + std::to_string(cam));
        }
    }

    void require_drained(uint32_t cam0, uint32_t cam1, uint32_t cam2) const {
        sim::require(received == std::array<uint32_t, 3>{cam0, cam1, cam2} && received == sent &&
                     !pending && !simulation.model.hsel, "AHB did not drain all camera words");
    }
};

}

int main(int argc, char** argv) {
    try {
        AhbBench bench(sim::parse_options(argc, argv));
        bench.run();
        return 0;
    } catch (const std::exception& error) {
        std::cerr << "TB_AHB_PIPELINE FAIL: " << error.what() << '\n';
        return 1;
    }
}
