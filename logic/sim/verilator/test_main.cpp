#include "Vmain_wrapper.h"
#include "sim_support.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <exception>
#include <filesystem>
#include <iostream>
#include <limits>
#include <string>
#include <vector>

namespace {

constexpr int camera_count = 3;
constexpr int frame_width = 224;
constexpr int frame_pixels = frame_width * frame_width;
constexpr int ring_halfwords = 10500;
constexpr int chunk_halfwords = 700;
constexpr uint32_t sram_base = 0x20010000;
constexpr uint64_t camera_half_period_ps = 35714;
constexpr uint64_t interrupt_delay_ps = 100;
constexpr uint64_t no_event = std::numeric_limits<uint64_t>::max();

struct CameraFixture {
    std::vector<uint32_t> image;
    std::vector<uint32_t> residual;
    std::vector<uint32_t> words;
};

// Each transition resumes send_camera at a camera falling edge. The first
// pixel is driven immediately after the sixth VSYNC falling edge, as in SV.
class CameraDriver {
public:
    void start() { state = State::Startup; remaining = 12; }
    bool done() const { return state == State::Done; }

    void falling_edge(Vmain_wrapper& model, int cam, const CameraFixture& fixture) {
        if (state == State::Idle || state == State::Done) return;
        const uint8_t mask = (uint8_t) (1U << cam);
        if (state == State::Startup) {
            if (--remaining != 0) return;
            model.vs |= mask;
            state = State::Vsync;
            remaining = 6;
        } else if (state == State::Vsync) {
            if (--remaining != 0) return;
            model.vs &= (uint8_t) ~mask;
            row = col = 0;
            drive_pixel(model, cam, fixture);
            state = State::Pixels;
        } else if (state == State::Pixels) {
            if (++col < frame_width) {
                drive_pixel(model, cam, fixture);
            } else {
                model.hs &= (uint8_t) ~mask;
                state = State::Blank;
                remaining = 4;
            }
        } else if (state == State::Blank) {
            if (--remaining != 0) return;
            if (++row < frame_width) {
                col = 0;
                drive_pixel(model, cam, fixture);
                state = State::Pixels;
            } else if (++frame < 2) {
                model.vs |= mask;
                state = State::Vsync;
                remaining = 6;
            } else {
                state = State::Done;
            }
        }
    }

private:
    enum class State { Idle, Startup, Vsync, Pixels, Blank, Done };
    State state = State::Idle;
    int remaining = 0;
    int frame = 0;
    int row = 0;
    int col = 0;

    void drive_pixel(Vmain_wrapper& model, int cam, const CameraFixture& fixture) {
        model.hs |= (uint8_t) (1U << cam);
        model.camera_data[cam] = (uint8_t) fixture.image[row * frame_width + col];
    }
};

struct CameraMonitor {
    int received = 0;
    int residues = 0;
    std::array<int, 2> read_cycle{};
    std::array<int, 2> read_cdc_cycle{};
    std::array<uint8_t, 2> read_x{};
    int read_head = 0;
    int read_tail = 0;
    int read_count = 0;
    int last_read_cycle = -1;
    int cdc_cycle = 0;
    bool read_active = false;
    bool live_active = false;
    bool cdc_seen = false;
    bool context_pending = false;
};

class MainBench {
public:
    explicit MainBench(const sim::Options& options)
        : options(options), simulation(options), random(options.seed) {
        sim::require(options.phase >= 0 && options.phase <= 2, "MAIN phase must be 0, 1 or 2");
        sim::require(options.main_clock_mhz >= 160, "MAIN requires SYSCLK >= 160 MHz");
        system_half_period_ps = (uint64_t) std::llround(500000.0 / options.main_clock_mhz);
        sim::require(system_half_period_ps > interrupt_delay_ps, "MAIN post-edge check overlaps SYSCLK");
        next_system_edge = system_half_period_ps;
        constexpr uint64_t phases[3][3] = {
            {0, 13200, 26100}, {0, 0, 0}, {0, 70200, 70000}
        };
        for (int cam = 0; cam < camera_count; ++cam) {
            // Old pc starts low, and its first toggle follows phase + halfperiod.
            next_camera_edge[cam] = phases[options.phase][cam] + camera_half_period_ps;
        }
        load_fixtures();
        auto& model = simulation.model;
        model.clk = model.nrst = model.stabilized = model.pc = model.hs = 0;
        model.vs = 7;
        model.ready = 1;
        for (int cam = 0; cam < camera_count; ++cam) model.camera_data[cam] = 0;
        simulation.eval();
    }

    void run() {
        // Bounded independently of AHB drain, so a hung producer cannot pass.
        constexpr uint64_t timeout_ps = 20000000000ULL;
        while (drain_edges < 5000) {
            uint64_t time_ps = std::min(next_system_edge, next_interrupt_check);
            for (uint64_t edge : next_camera_edge) time_ps = std::min(time_ps, edge);
            sim::require(time_ps <= timeout_ps, "MAIN simulation timed out");
            simulation.advance_to(time_ps);
            auto& model = simulation.model;

            if (time_ps == next_interrupt_check) {
                monitor_interrupts();
                next_interrupt_check = no_event;
            }
            const bool system_edge = time_ps == next_system_edge;
            const bool system_rising = system_edge && !model.clk;
            const bool system_falling = system_edge && model.clk;
            const bool already_released = model.nrst;
            const bool already_draining = draining;
            const bool reset_wait_complete = reset_camera_edges == 4;
            std::array<bool, camera_count> camera_falling{};

            // All six monitors use the settled PRE-edge probes. No clock is
            // toggled until their ownership/accounting work has completed.
            if (system_rising && model.nrst) {
                monitor_pre_edge();
                next_interrupt_check = time_ps + interrupt_delay_ps;
            }

            // Batch every coincident clock before evaluating any sequential RTL.
            if (system_edge) {
                model.clk ^= 1;
                next_system_edge += system_half_period_ps;
            }
            for (int cam = 0; cam < camera_count; ++cam) {
                if (time_ps != next_camera_edge[cam]) continue;
                const uint8_t mask = (uint8_t) (1U << cam);
                camera_falling[cam] = (model.pc & mask) != 0;
                model.pc ^= mask;
                next_camera_edge[cam] += camera_half_period_ps;
            }
            simulation.eval();

            // Resume negedge stimulus only after the whole clock batch settles.
            // Drivers created by reset release must wait for their NEXT edge.
            if (system_falling) {
                ++cycles;
                model.ready = cycles >= 15000 && cycles < 15064 ? 0 : (random.bounded(4) != 0);
                if (!already_released && reset_wait_complete) {
                    model.nrst = model.stabilized = 1;
                    for (auto& driver : drivers) driver.start();
                }
                if (already_draining) ++drain_edges;
            }
            if (!already_released && camera_falling[0] && reset_camera_edges < 4) {
                ++reset_camera_edges;
            }
            if (already_released) {
                for (int cam = 0; cam < camera_count; ++cam) {
                    if (camera_falling[cam]) drivers[cam].falling_edge(model, cam, fixtures[cam]);
                }
            }
            if (std::all_of(drivers.begin(), drivers.end(), [](const CameraDriver& driver) {
                return driver.done();
            })) draining = true;
            simulation.eval();
        }
        check_final();
        report();
    }

private:
    sim::Options options;
    sim::Simulation<Vmain_wrapper> simulation;
    sim::Random random;
    std::array<CameraFixture, camera_count> fixtures;
    std::array<CameraDriver, camera_count> drivers;
    std::array<CameraMonitor, camera_count> cameras;
    std::array<uint64_t, camera_count> next_camera_edge{};
    uint64_t system_half_period_ps = 0;
    uint64_t next_system_edge = 0;
    uint64_t next_interrupt_check = no_event;
    int reset_camera_edges = 0;
    bool draining = false;
    int drain_edges = 0;
    int cycles = 0;
    int produced = 0;
    int completed = 0;
    int max_occupancy = 0;
    int max_lbuf_latency = 0;
    int min_read_spacing = 1000000;
    int max_live_latency = 0;
    int max_cdc_writeback = 0;
    int min_cdc_spacing = 1000000;
    bool pending = false;
    bool hold_previous = false;
    uint32_t saved_addr = 0;
    uint32_t saved_data = 0;
    uint8_t saved_trans = 0;
    uint8_t saved_size = 0;
    uint8_t saved_burst = 0;
    uint8_t saved_write = 0;
    uint8_t saved_sel = 0;
    uint8_t saved_ready = 0;
    int data_cam = 0;
    int data_index = 0;
    uint32_t off = 0;
    int data_size = 0;

    void check(bool condition, const std::string& message) const {
        // Construct context only on failure: these monitors run millions of times.
        if (condition) return;
        sim::require(false, message + " at SYSCLK cycle " + std::to_string(cycles));
    }

    void check(bool condition, const char* message) const {
        if (condition) return;
        check(false, std::string(message));
    }

    void load_fixtures() {
        std::filesystem::path directory(options.fixture_dir);
        if (directory.empty()) directory = "logic/build/sim/pipeline3";
        const auto counts = sim::load_hex((directory / "counts.hex").string(), camera_count);
        for (int cam = 0; cam < camera_count; ++cam) {
            sim::require(counts[cam] > 0 && counts[cam] <= 16384, "MAIN invalid golden word count");
            const std::string suffix = std::to_string(cam) + ".hex";
            auto& fixture = fixtures[cam];
            fixture.image = sim::load_hex((directory / ("image" + suffix)).string(), frame_pixels);
            fixture.residual = sim::load_hex((directory / ("res" + suffix)).string(), frame_pixels);
            fixture.words = sim::load_hex((directory / ("words" + suffix)).string(), counts[cam]);
        }
    }

    void monitor_pre_edge() {
        // This order mirrors the old posedge block exactly, including retire
        // before reacquire when old and new work share a single edge.
        monitor_med_context();
        monitor_live_slots();
        monitor_linebuffer();
        monitor_residuals();
        monitor_ahb();
        // The sixth monitor runs at posedge + 100 ps, after NBA/delayed events.
    }

    void monitor_med_context() {
        const auto& model = simulation.model;
        if (model.med_sample) {
            check(model.med_sel < camera_count, "MED camera tag");
            auto& camera = cameras[model.med_sel];
            if (camera.context_pending) {
                check(
                    model.context_commit && model.commit_sel == model.med_sel && model.med_a == model.x_recon,
                    "MED sampled stale previous-pixel context"
                );
            }
            camera.context_pending = true;
        }
        if (model.context_commit && !(model.med_sample && model.med_sel == model.commit_sel)) {
            check(model.commit_sel < camera_count, "MED commit camera tag");
            cameras[model.commit_sel].context_pending = false;
        }
    }

    void monitor_live_slots() {
        const auto& model = simulation.model;
        // Quantization on this edge consumes the OLD live slot. Retire it
        // before checking for a CDC capture that will replace the slot in NBA.
        if (model.live_use) {
            check(model.live_sel < camera_count, "live camera tag");
            auto& camera = cameras[model.live_sel];
            check(camera.live_active, "DPCM consumed an unowned live pixel");
            const int latency = cycles - camera.cdc_cycle;
            check(latency <= 11, "CDC-to-last-live-use exceeded 11 clocks");
            max_live_latency = std::max(max_live_latency, latency);
            camera.live_active = false;
        }
        for (int cam = 0; cam < camera_count; ++cam) {
            if ((model.cdc_load & (1U << cam)) == 0) continue;
            auto& camera = cameras[cam];
            check(!camera.live_active, "CDC overwrote a pixel still in use");
            if (camera.cdc_seen) {
                const int spacing = cycles - camera.cdc_cycle;
                check(spacing >= 11, "Camera violated 11-clock CDC spacing");
                min_cdc_spacing = std::min(min_cdc_spacing, spacing);
            }
            camera.cdc_seen = true;
            camera.cdc_cycle = cycles;
            camera.live_active = true;
        }
    }

    void monitor_linebuffer() {
        const auto& model = simulation.model;
        // Retire the physical write first; a same-edge read can then own the
        // freed queue entry, but never collide at the same physical address.
        if (model.line_write_en) {
            const int cam = model.line_write_addr >> 8;
            check(cam < camera_count, "linebuf write tag");
            auto& camera = cameras[cam];
            check(
                camera.read_active && camera.read_x[camera.read_head] == (model.line_write_addr & 255),
                "linebuf writeback did not match read"
            );
            const int latency = cycles - camera.read_cycle[camera.read_head];
            check(latency <= 11, "linebuf read-to-writeback exceeded 11 clocks");
            max_lbuf_latency = std::max(max_lbuf_latency, latency);
            max_cdc_writeback = std::max(max_cdc_writeback, cycles - camera.read_cdc_cycle[camera.read_head]);
            camera.read_head = 1 - camera.read_head;
            --camera.read_count;
            camera.read_active = camera.read_count != 0;
        }
        if (model.line_read_en) {
            const int cam = model.line_read_addr >> 8;
            check(cam < camera_count, "linebuf read tag");
            auto& camera = cameras[cam];
            check(
                !model.line_write_en || model.line_read_addr != model.line_write_addr,
                "linebuf same-address read/write collision"
            );
            check(camera.read_count < 2, "linebuf too many outstanding reads");
            check(
                !camera.read_active || camera.read_x[camera.read_head] != (model.line_read_addr & 255),
                "linebuf re-read before matching writeback"
            );
            if (camera.last_read_cycle >= 0) {
                min_read_spacing = std::min(min_read_spacing, cycles - camera.last_read_cycle);
            }
            camera.last_read_cycle = cycles;
            camera.read_active = true;
            camera.read_cycle[camera.read_tail] = cycles;
            camera.read_cdc_cycle[camera.read_tail] = camera.cdc_cycle;
            camera.read_x[camera.read_tail] = (uint8_t) model.line_read_addr;
            camera.read_tail = 1 - camera.read_tail;
            ++camera.read_count;
        }
    }

    void monitor_residuals() {
        const auto& model = simulation.model;
        if (!model.residual_valid) return;
        check(model.residual_sel < camera_count, "residual camera tag");
        auto& camera = cameras[model.residual_sel];
        const int index = camera.residues % frame_pixels;
        if (model.residual_q != fixtures[model.residual_sel].residual[index]) {
            check(false, "residual cam=" + std::to_string(model.residual_sel) +
                " idx=" + std::to_string(camera.residues) +
                " actual=" + std::to_string(model.residual_q) +
                " expected=" + std::to_string(fixtures[model.residual_sel].residual[index]));
        }
        check((bool) model.residual_frame_end == (index == frame_pixels - 1), "residual frame marker");
        ++camera.residues;
    }

    uint32_t golden_word(int cam, int index) const {
        const auto& words = fixtures[cam].words;
        return words[index % words.size()];
    }

    void monitor_ahb() {
        const auto& model = simulation.model;
        if (model.packed_valid) ++produced;
        check(model.hready == model.ready, "MAIN HREADY feedback");
        if (hold_previous) {
            check(
                model.haddr == saved_addr && model.hwdata == saved_data &&
                model.htrans == saved_trans && model.hsize == saved_size &&
                model.hburst == saved_burst && model.hwrite == saved_write && model.hsel == saved_sel,
                "MAIN stall hold"
            );
            // HREADY is HREADYOUT feedback: retain its stalled snapshot while
            // ready remains low, then require high on the release edge.
            check(model.hready == (model.ready ? 1U : saved_ready), "MAIN stalled HREADY feedback");
        }
        hold_previous = !model.ready && model.hsel;
        saved_addr = model.haddr;
        saved_data = model.hwdata;
        saved_trans = model.htrans;
        saved_size = model.hsize;
        saved_burst = model.hburst;
        saved_write = model.hwrite;
        saved_sel = model.hsel;
        saved_ready = model.hready;
        if (model.ready) {
            // Complete the OLD data phase before accepting a new address.
            if (pending) {
                auto& camera = cameras[data_cam];
                check(data_index == camera.received % ring_halfwords, "packed address sequence");
                if (data_size == 2) {
                    const uint32_t expected = golden_word(data_cam, camera.received) |
                        (golden_word(data_cam, camera.received + 1) << 16);
                    check(model.hwdata == expected, "32-bit packed output cam=" +
                        std::to_string(data_cam) + " idx=" + std::to_string(camera.received));
                    camera.received += 2;
                    completed += 2;
                } else {
                    const uint32_t actual = (model.hwdata >> ((off & 1U) * 16)) & 65535U;
                    check(actual == golden_word(data_cam, camera.received),
                        std::string((off & 1U) ? "high halfword output" : "low halfword output") +
                        " cam=" + std::to_string(data_cam) + " idx=" + std::to_string(camera.received));
                    ++camera.received;
                    ++completed;
                }
            }
            pending = (model.htrans & 2U) != 0;
            if (pending) {
                off = (model.haddr - sram_base) >> 1;
                data_cam = (int) (off / ring_halfwords);
                data_index = (int) (off - data_cam * ring_halfwords);
                check(data_cam < camera_count, "MAIN address sequence camera");
                check(data_index == cameras[data_cam].received % ring_halfwords, "MAIN address sequence");
                check(
                    (model.hsize == 1 || model.hsize == 2) && model.hburst == 0 && model.hwrite && model.hsel,
                    "MAIN AHB controls"
                );
                check(model.hsize != 2 || (off & 1U) == 0, "MAIN unaligned 32-bit address");
                data_size = model.hsize == 2 ? 2 : 1;
            }
        }
        max_occupancy = std::max(max_occupancy, produced - completed);
    }

    void monitor_interrupts() {
        const auto& model = simulation.model;
        for (int cam = 0; cam < camera_count; ++cam) {
            check(
                ((model.ints >> cam) & 1U) == (uint32_t) ((cameras[cam].received / chunk_halfwords) % 2),
                "MAIN chunk interrupt"
            );
            check(
                ((model.frames >> cam) & 1U) ==
                    (((cameras[cam].received / chunk_halfwords) * chunk_halfwords) /
                     fixtures[cam].words.size()) % 2,
                "MAIN frame interrupt"
            );
        }
    }

    void check_final() {
        for (int cam = 0; cam < camera_count; ++cam) {
            const auto& camera = cameras[cam];
            check(
                camera.received == (int) (2 * fixtures[cam].words.size()) && camera.residues == 2 * frame_pixels,
                "MAIN missing data camera=" + std::to_string(cam) +
                " words=" + std::to_string(camera.received) + " residuals=" + std::to_string(camera.residues)
            );
        }
        check(!pending && produced == completed, "MAIN did not drain");
        for (const auto& camera : cameras) {
            check(!camera.read_active, "MAIN linebuf did not drain");
        }
        for (const auto& camera : cameras) {
            check(!camera.live_active && !camera.context_pending, "MAIN pixel contexts did not drain");
        }
    }

    void report() const {
        std::cout << "TB_MAIN_PIPELINE PASS: aligned=" << options.phase
                  << " SYSCLK=" << options.main_clock_mhz << "/PCLK=14 MHz, 2 frames/camera, words="
                  << cameras[0].received << '/' << cameras[1].received << '/' << cameras[2].received
                  << ", max occupancy=" << max_occupancy << '\n'
                  << "Linebuf physical read-to-writeback: max " << max_lbuf_latency << " clocks (limit 11)\n"
                  << "Linebuf minimum same-camera read spacing: " << min_read_spacing << " clocks\n"
                  << "CDC: min spacing " << min_cdc_spacing << ", max last-live-use " << max_live_latency
                  << ", max physical writeback " << max_cdc_writeback << " clocks\n";
    }
};

} // namespace

int main(int argc, char** argv) {
    try {
        MainBench bench(sim::parse_options(argc, argv));
        bench.run();
        return 0;
    } catch (const std::exception& error) {
        std::cerr << "TB_MAIN_PIPELINE FAIL: " << error.what() << '\n';
        return 1;
    }
}
