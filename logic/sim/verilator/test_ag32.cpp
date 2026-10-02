#include "Vag32_wrapper.h"
#include "sim_support.hpp"

#include <array>
#include <cstdint>
#include <exception>
#include <iostream>
#include <string>
#include <tuple>
#include <vector>

namespace {

constexpr uint32_t sram_base = 0x20000000U;
constexpr uint32_t sram_words = 128U * 1024U / 4U;
constexpr uint32_t ring_base = 0x20010000U;
constexpr uint32_t ring_halfwords = 10500U;
constexpr uint32_t words_per_camera = 2100U;
constexpr uint32_t slave_latency = 10U;

uint16_t payload(uint32_t cam, uint32_t index) {
    return static_cast<uint16_t>((index * 17U) ^ (cam * 0x5555U));
}

class Ag32Bench {
public:
    explicit Ag32Bench(const sim::Options& options) : simulation(options), expected_sram(sram_words),
                                                    touched_lanes(sram_words, 0) {}

    void run() {
        auto& model = simulation.model;
        model.clk = 0;
        model.nrst = 0;
        model.stop_request = 0;
        model.word_valid = 0;
        model.word_data = 0;
        model.word_sel = 0;
        model.word_frame_end = 0;
        model.debug_sram_address = 0;
        simulation.eval();
        // The SDK independently releases reset after #1000 ns. Tick through
        // that scheduled event with the writer held in reset, as in the old bench.
        uint32_t reset_timeout = 0;
        while (!model.sdk_resetn && reset_timeout < 1000) {
            simulation.tick();
            ++reset_timeout;
        }
        sim::require(model.sdk_resetn, "AG32 SDK reset timeout (delayed scheduler)");
        for (uint32_t index = 0; index < 4; ++index) simulation.tick();
        simulation.reset();
        for (uint32_t index = 0; index < sram_words; ++index) expected_sram[index] = read_sram(index);

        // Preserve the SDK latency test's 2100 halfwords per camera, odd frame
        // boundary at 996, and producer spacing without posedge stimulus races.
        for (uint32_t index = 0; index < words_per_camera; ++index) {
            for (uint32_t cam = 0; cam < 3; ++cam) send(cam, index, index == 996);
            idle(20);
        }
        drain();
        sim::require(received == std::array<uint32_t, 3>{2100, 2100, 2100}, "AG32 original word counts");
        sim::require(model.interrupts == 7 && model.frame_ends == 7, "AG32 original chunk/frame events");
        verify_all_sram();

        // Leave an isolated low-lane frame tail in a previously untouched SRAM
        // word. Its high lane must retain the SDK's initial random contents.
        for (uint32_t cam = 0; cam < 3; ++cam) send(cam, words_per_camera, true);
        drain();
        sim::require(received == std::array<uint32_t, 3>{2101, 2101, 2101}, "AG32 isolated tail counts");
        // The tail contains a frame end but does not complete a 700-halfword
        // chunk, so GPIO9 keeps the previous chunk snapshot until the next
        // chunk boundary.
        sim::require(model.interrupts == 7 && model.frame_ends == 7, "AG32 isolated tail events");
        verify_all_sram();
        sim::require(grouped_writes > 0 && low_halfwords == 6 && high_halfwords == 3,
                     "AG32 grouped and both halfword lane coverage");
        sim::require(latency_checks == grouped_writes + low_halfwords + high_halfwords,
                     "AG32 every completed write latency checked");
        sim::require(untouched_lane_checks == low_halfwords + high_halfwords,
                     "AG32 every halfword write preserved the opposite lane");
        uint32_t touched_words = 0;
        uint32_t touched_halfwords = 0;
        for (const auto mask : touched_lanes) {
            if (mask != 0) ++touched_words;
            touched_halfwords += (mask & 1U) != 0;
            touched_halfwords += (mask & 2U) != 0;
        }
        sim::require(touched_words == 3153 && touched_halfwords == 6303, "AG32 SRAM address/lane coverage");
        std::cout << "TB_AHB_PIPELINE_AG32 PASS: alta_rv32_top latency=" << slave_latency
                  << ", 32-bit grouped writes, SRAM lanes, chunks and frame events; "
                  << "checked " << touched_words << " touched SRAM words / " << touched_halfwords
                  << " halfwords and all " << sram_words << " SRAM words including untouched lanes\n";
    }

private:
    using BusFields = std::tuple<uint32_t, uint32_t, uint8_t, uint8_t, uint8_t, uint8_t, uint8_t>;

    sim::Simulation<Vag32_wrapper> simulation;
    std::vector<uint32_t> expected_sram;
    std::vector<uint8_t> touched_lanes;
    std::array<std::vector<bool>, 3> input_frames;
    std::array<uint32_t, 3> sent{};
    std::array<uint32_t, 3> issued{};
    std::array<uint32_t, 3> received{};
    std::array<bool, 3> expected_frame_phases{};
    uint64_t cycles = 0;
    uint32_t data_cam = 0;
    uint32_t data_index = 0;
    uint32_t data_size = 0;
    uint32_t data_address = 0;
    uint32_t stalled_cycles = 0;
    uint32_t grouped_writes = 0;
    uint32_t low_halfwords = 0;
    uint32_t high_halfwords = 0;
    uint32_t latency_checks = 0;
    uint32_t untouched_lane_checks = 0;
    uint32_t completed_sram_index = 0;
    uint8_t expected_frame_ends = 0;
    bool pending = false;
    bool hold_previous = false;
    bool completed = false;
    BusFields saved_fields{};

    uint32_t read_sram(uint32_t index) {
        sim::require(index < sram_words, "AG32 SRAM debug address bounds");
        simulation.model.debug_sram_address = index;
        simulation.eval();
        return simulation.model.debug_sram_data;
    }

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
        ++cycles;
        completed = false;
        simulation.tick([this] { before_rising(); }, [this] { after_rising(); });
        // The SDK uses #1 ns SRAM writes. Check after the falling evaluation so
        // the shared scheduler has delivered all delayed events for this cycle.
        if (completed) {
            sim::require(read_sram(completed_sram_index) == expected_sram[completed_sram_index],
                         "AG32 SRAM write/opposite-lane mismatch" + location());
        }
    }

    void send(uint32_t cam, uint32_t index, bool frame_end) {
        auto& model = simulation.model;
        sim::require(index == sent[cam], "AG32 stimulus order");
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
        if (hold_previous) sim::require(bus_fields() == saved_fields, "AG32 AHB fields changed through stall");
        hold_previous = !model.hreadyout && model.hsel;
        saved_fields = bus_fields();
        sim::require(!model.hresp && model.hready == model.hreadyout, "AG32 response/HREADY feedback");
        if (model.word_valid) {
            sim::require(model.word_sel < 3, "AG32 producer camera tag");
            input_frames[model.word_sel].push_back(model.word_frame_end != 0);
            ++sent[model.word_sel];
        }
        if (!model.hreadyout) {
            sim::require(pending, "AG32 SDK stalled without accepted address");
            ++stalled_cycles;
            return;
        }
        if (pending) complete();
        pending = (model.htrans & 2U) != 0;
        if (pending) accept_address();
    }

    void accept_address() {
        const auto& model = simulation.model;
        sim::require(model.haddr >= ring_base && model.haddr < ring_base + 3 * ring_halfwords * 2,
                     "AG32 address outside camera rings");
        sim::require((model.haddr & 1U) == 0, "AG32 halfword address alignment");
        const uint32_t address_index = (model.haddr - ring_base) / 2;
        data_cam = address_index / ring_halfwords;
        data_index = received[data_cam];
        data_address = model.haddr;
        sim::require(address_index == data_cam * ring_halfwords + data_index % ring_halfwords,
                     "AG32 address sequence" + location());
        sim::require((model.hsize == 1 || model.hsize == 2) && model.htrans == 2 &&
                     model.hburst == 0 && model.hwrite && model.hsel, "AG32 controls" + location());
        data_size = model.hsize == 2 ? 2 : 1;
        sim::require(data_size != 2 || (data_address & 3U) == 0, "AG32 word address alignment");
        ++issued[data_cam];
        stalled_cycles = 0;
    }

    void complete() {
        const auto& model = simulation.model;
        sim::require(stalled_cycles == slave_latency,
                     "AG32 SDK latency=" + std::to_string(stalled_cycles) + location());
        ++latency_checks;
        sim::require(data_index == received[data_cam] && data_index + data_size <= sent[data_cam],
                     "AG32 address/data/input order" + location());
        uint32_t expected_data = payload(data_cam, data_index);
        uint32_t mask = 0xFFFFFFFFU;
        const auto lane = (data_address & 2U) != 0;
        if (data_size == 2) {
            expected_data |= static_cast<uint32_t>(payload(data_cam, data_index + 1)) << 16;
            ++grouped_writes;
        } else {
            mask = lane ? 0xFFFF0000U : 0x0000FFFFU;
            if (lane) {
                expected_data <<= 16;
                ++high_halfwords;
            } else {
                ++low_halfwords;
            }
            ++untouched_lane_checks;
        }
        // The RTL places zero in the unselected bus lane, while SRAM must keep
        // its previous value there. Check both contracts independently.
        sim::require(model.hwdata == expected_data, "AG32 payload/lane mismatch" + location());
        completed_sram_index = (data_address - sram_base) / 4;
        expected_sram[completed_sram_index] = (expected_sram[completed_sram_index] & ~mask) |
                                              (expected_data & mask);
        touched_lanes[completed_sram_index] |= data_size == 2 ? 3U : (lane ? 2U : 1U);
        for (uint32_t index = data_index; index < data_index + data_size; ++index) {
            if (input_frames[data_cam][index]) expected_frame_phases[data_cam] =
                !expected_frame_phases[data_cam];
        }
        received[data_cam] += data_size;
        if (received[data_cam] % 700 == 0)
            expected_frame_ends = static_cast<uint8_t>(
                (expected_frame_ends & ~(1U << data_cam)) |
                (expected_frame_phases[data_cam] ? (1U << data_cam) : 0));
        completed = true;
    }

    void after_rising() {
        const auto& model = simulation.model;
        for (uint32_t cam = 0; cam < 3; ++cam) {
            sim::require(((model.interrupts >> cam) & 1U) == (received[cam] / 700) % 2,
                         "AG32 chunk toggle before/after completion camera=" + std::to_string(cam));
        }
        sim::require(model.frame_ends == expected_frame_ends, "AG32 frame toggle before/after completion");
    }

    void drain() {
        simulation.model.word_valid = 0;
        uint32_t timeout = 0;
        while ((received != sent || pending || simulation.model.hsel) && timeout < 20000) {
            step();
            ++timeout;
        }
        sim::require(received == sent && !pending && !simulation.model.hsel,
                     "AG32 drain timeout issued=" + std::to_string(issued[0]) + "/" +
                     std::to_string(issued[1]) + "/" + std::to_string(issued[2]));
        idle(4);
    }

    void verify_all_sram() {
        for (uint32_t index = 0; index < sram_words; ++index) {
            sim::require(read_sram(index) == expected_sram[index],
                         "AG32 SRAM changed unexpectedly word=" + std::to_string(index) +
                         " touched_lanes=" + std::to_string(touched_lanes[index]));
        }
    }
};

}

int main(int argc, char** argv) {
    try {
        Ag32Bench bench(sim::parse_options(argc, argv));
        bench.run();
        return 0;
    } catch (const std::exception& error) {
        std::cerr << "TB_AHB_PIPELINE_AG32 FAIL: " << error.what() << '\n';
        return 1;
    }
}
