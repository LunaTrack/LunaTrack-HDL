#include "Ventropy_wrapper.h"
#include "codec_reference.hpp"
#include "sim_support.hpp"

#include <array>
#include <deque>
#include <exception>
#include <filesystem>
#include <iostream>
#include <string>
#include <vector>

namespace {

class EntropyBench {
public:
    explicit EntropyBench(const sim::Options& options) : simulation(options), random(options.seed) {
        simulation.model.clk = 0;
        simulation.model.nrst = 1;
        simulation.model.raw_mode = 1;
        simulation.model.raw_valid = 0;
        simulation.model.residual_valid = 0;
        simulation.eval();
        sim::require(simulation.model.sq_size == 7 && simulation.model.rice_k == 2,
                     "Entropy configuration differs from authoritative TB");
    }

    void run(const std::filesystem::path& fixture_dir) {
        auto& model = simulation.model;
        model.raw_mode = 1;
        reset();
        // All starting counts and lengths, ending and non-ending, for every
        // camera. The ending half is the original TB's complete directed grid.
        for (unsigned count = 0; count < 16; ++count) {
            for (unsigned length = 1; length <= 16; ++length) {
                for (bool end : {true, false}) {
                    if (count != 0) raw_burst(0xd79b, count, false, 11, count % 3);
                    raw_burst(0x963e, length, end, 11, length % 3);
                    if (!end) raw_burst(0x0001, 1, true, 11, count % 3);
                }
            }
        }
        drain();
        for (const auto& camera : raw_coverage) {
            for (const auto& count : camera) {
                for (const auto& length : count) {
                    sim::require(length[0] && length[1], "Entropy starting count/length/end coverage incomplete");
                }
            }
        }
        // Move reset through ingress, mailboxes, append stages, output and
        // frame-flush work. Each reset must discard unfinished reference work.
        for (unsigned phase = 0; phase < 13; ++phase) {
            raw_burst(0xcafe, 16, phase % 2 == 0, 4, phase % 3);
            idle(phase);
            reset();
            raw_burst(0x5a3c, 3 + phase, true, 11, phase % 3);
            drain();
        }
        reset();
        model.raw_mode = 0;
        const int min_q = -(1 << (model.sq_size - 1));
        const int max_q = (1 << (model.sq_size - 1)) - 1;
        for (int q = min_q; q <= max_q; ++q) {
            rice_burst({q, max_q - (q - min_q), q}, q % 13 == 0 || q == max_q, 11, (q - min_q) % 3);
        }
        drain();
        for (const auto& camera : residual_coverage) {
            for (bool seen : camera) sim::require(seen, "Rice residual domain coverage incomplete");
        }
        for (unsigned pixel = 0; pixel < 6000; ++pixel) {
            rice_burst({min_q, max_q, min_q}, pixel % 97 == 96 || pixel == 5999,
                       11 + (pixel % 7 >= 4), pixel % 3);
        }
        drain();
        for (unsigned pixel = 0; pixel < 3000; ++pixel) {
            const std::array<int, 3> values = {
                min_q + static_cast<int>(random.bounded(max_q - min_q + 1)),
                min_q + static_cast<int>(random.bounded(max_q - min_q + 1)),
                min_q + static_cast<int>(random.bounded(max_q - min_q + 1))
            };
            rice_burst(values, pixel % 29 == 28 || pixel == 2999, 11 + (pixel % 7 >= 4), pixel % 3);
        }
        drain();
        sim::require(rice_checked == 27384, "Rice did not complete the authoritative 27384 codewords");
        // Also reset the two-stage Rice path, not just the packer in raw mode.
        for (unsigned phase = 1; phase <= 2; ++phase) {
            for (unsigned i = 0; i < phase; ++i) {
                model.residual_q = static_cast<uint32_t>(min_q);
                model.residual_valid = 1;
                model.residual_frame_end = 1;
                model.residual_sel = i;
                tick();
            }
            reset();
            rice_burst({0, -1, max_q}, true, 11, phase % 3);
            drain();
        }
        if (!fixture_dir.empty()) run_fixtures(fixture_dir);
        else std::cout << "Entropy image fixtures skipped: no --fixture-dir supplied\n";
        std::cout << "PASS ENTROPY: " << rice_checked << " Rice codes, " << packed_checked
                  << " packed words; max pending " << max_pending
                  << "; count/length/end grid, all residuals, 11/12-clock stress, tags and reset\n";
    }

private:
    static constexpr unsigned cameras = 3, fixture_pixels = 50176, fixture_depth = 32768;
    sim::Simulation<Ventropy_wrapper> simulation;
    sim::Random random;
    std::array<codec::Codeword, 2> rice_pipeline{};
    std::array<codec::Bitpacker, cameras> packers{};
    std::array<std::deque<codec::PackedWord>, cameras> expected{};
    std::array<uint64_t, cameras> received{}, frames{};
    std::array<std::array<std::array<std::array<bool, 2>, 16>, 16>, cameras> raw_coverage{};
    std::array<std::array<bool, 128>, cameras> residual_coverage{};
    std::vector<uint32_t> fixture_words, fixture_counts;
    uint64_t cycles = 0, rice_checked = 0, packed_checked = 0;
    size_t max_pending = 0;
    bool fixture_mode = false;

    void tick() {
        auto& model = simulation.model;
        codec::Codeword next_rice;
        simulation.tick([&] {
            const int q = static_cast<int32_t>(model.residual_q);
            next_rice = codec::rice(q, model.sq_size, model.rice_k,
                                    model.residual_frame_end, model.residual_sel, model.residual_valid);
            if (model.residual_valid) {
                sim::require(model.residual_sel < cameras && q >= -64 && q <= 63, "Invalid Rice stimulus");
                residual_coverage[model.residual_sel][q + 64] = true;
            }
            const codec::Codeword input = model.raw_mode ? codec::Codeword{
                model.raw_data, model.raw_length, model.raw_valid != 0,
                model.raw_frame_end != 0, model.raw_sel
            } : rice_pipeline.back();
            sim::require(model.pack_valid == input.valid, "Packer pre-edge valid/wiring mismatch");
            if (!input.valid) return;
            sim::require(input.sel < cameras && input.length >= 1 && input.length <= 16, "Invalid packer stimulus");
            sim::require(model.pack_data == input.data && model.pack_length == input.length &&
                         model.pack_sel == input.sel && model.pack_frame_end == input.frame_end,
                         "Packer pre-edge data/length/tag mismatch");
            const unsigned count = packers[input.sel].bit_count();
            if (model.raw_mode && !fixture_mode) raw_coverage[input.sel][count][input.length - 1][input.frame_end] = true;
            for (const auto& word : packers[input.sel].accept(input)) expected[input.sel].push_back(word);
        }, [&] {
            ++cycles;
            rice_pipeline[1] = rice_pipeline[0];
            rice_pipeline[0] = next_rice;
            const auto& rice = rice_pipeline.back();
            const std::string where = "ENTROPY cycle " + std::to_string(cycles);
            sim::require(model.rice_valid == rice.valid, where + ": Rice valid latency mismatch");
            if (rice.valid) {
                sim::require(model.rice_data == rice.data && model.rice_length == rice.length &&
                             model.rice_sel == rice.sel && model.rice_frame_end == rice.frame_end,
                             where + ": Rice codeword/length/tag mismatch");
                ++rice_checked;
            }
            if (model.packed_valid) {
                const unsigned cam = model.packed_sel;
                sim::require(cam < cameras, where + ": invalid packed camera ID");
                sim::require(!expected[cam].empty(), where + ": unexpected packed output");
                const auto& word = expected[cam].front();
                const std::string word_where = where + " camera " + std::to_string(cam) +
                                               " word " + std::to_string(received[cam]);
                sim::require(model.packed_data == word.data && model.packed_frame_end == word.frame_end,
                             word_where + ": packed data/frame-end mismatch");
                if (fixture_mode) {
                    sim::require(received[cam] < fixture_counts[cam], word_where + ": excess fixture output");
                    const uint32_t actual = (static_cast<uint32_t>(model.packed_frame_end) << 16) | model.packed_data;
                    sim::require(actual == fixture_words[cam * fixture_depth + received[cam]],
                                 word_where + ": stored image fixture mismatch");
                }
                expected[cam].pop_front();
                ++received[cam];
                frames[cam] += model.packed_frame_end;
                ++packed_checked;
            }
            for (const auto& queue : expected) max_pending = std::max(max_pending, queue.size());
        });
    }

    void idle(unsigned ticks) {
        auto& model = simulation.model;
        model.raw_valid = 0;
        model.residual_valid = 0;
        for (unsigned i = 0; i < ticks; ++i) {
            // Invalid payload changes must never create words or frame markers.
            model.raw_data = random.next();
            model.raw_length = 1 + random.bounded(16);
            model.raw_frame_end = random.bounded(2);
            model.raw_sel = random.bounded(cameras);
            model.residual_q = static_cast<uint32_t>(static_cast<int>(random.bounded(128)) - 64);
            model.residual_frame_end = random.bounded(2);
            model.residual_sel = random.bounded(cameras);
            tick();
        }
    }

    void drain() {
        idle(19);
        for (unsigned cam = 0; cam < cameras; ++cam) {
            sim::require(expected[cam].empty(), "Lost packed output for camera " + std::to_string(cam));
        }
        for (const auto& word : rice_pipeline) sim::require(!word.valid, "Rice drain incomplete");
    }

    void reset() {
        auto& model = simulation.model;
        model.nrst = 0;
        model.raw_valid = 0;
        model.residual_valid = 0;
        simulation.eval();
        sim::require(!model.rice_valid && !model.packed_valid, "Entropy asynchronous reset did not clear valid");
        rice_pipeline = {};
        packers = {};
        for (auto& queue : expected) queue.clear();
        received = {};
        frames = {};
        fixture_mode = false;
        simulation.reset();
        sim::require(!model.rice_valid && !model.packed_valid, "Entropy reset release produced valid");
        drain();
    }

    void raw_burst(uint16_t data, unsigned length, bool end, unsigned period, unsigned rotation) {
        sim::require(period >= 4, "Invalid raw burst period");
        auto& model = simulation.model;
        for (unsigned n = 0; n < cameras; ++n) {
            const unsigned cam = (n + rotation) % cameras;
            model.raw_data = data ^ static_cast<uint16_t>(cam * 0x1357);
            model.raw_length = length;
            model.raw_frame_end = end;
            model.raw_sel = cam;
            model.raw_valid = 1;
            tick();
        }
        idle(period - cameras);
    }

    void rice_burst(const std::array<int, cameras>& values, bool end, unsigned period, unsigned rotation) {
        sim::require(period >= 4, "Invalid Rice burst period");
        auto& model = simulation.model;
        for (unsigned n = 0; n < cameras; ++n) {
            const unsigned cam = (n + rotation) % cameras;
            model.residual_q = static_cast<uint32_t>(values[cam]);
            model.residual_frame_end = end;
            model.residual_sel = cam;
            model.residual_valid = 1;
            tick();
        }
        idle(period - cameras);
    }

    void run_fixtures(const std::filesystem::path& directory) {
        // Files are generated by export_entropy_fixtures.py from the existing
        // stored image oracle, rather than regenerated by this C++ reference.
        const auto codes = sim::load_hex((directory / "codes.hex").string(), cameras * fixture_pixels);
        const auto words = sim::load_hex((directory / "packed.hex").string(), cameras * fixture_depth);
        const auto counts = sim::load_hex((directory / "counts.hex").string(), cameras);
        fixture_words.assign(words.begin(), words.end());
        fixture_counts.assign(counts.begin(), counts.end());
        for (auto count : fixture_counts) sim::require(count > 0 && count <= fixture_depth, "Invalid image fixture count");
        reset();
        auto& model = simulation.model;
        model.raw_mode = 1;
        fixture_mode = true;
        for (unsigned pixel = 0; pixel < fixture_pixels; ++pixel) {
            for (unsigned cam = 0; cam < cameras; ++cam) {
                const uint32_t code = codes[pixel * cameras + cam];
                sim::require(code < (1U << 22), "Image code fixture exceeds 22 bits");
                model.raw_data = code >> 6;
                model.raw_length = (code >> 1) & 31;
                model.raw_frame_end = code & 1;
                model.raw_sel = cam;
                model.raw_valid = 1;
                tick();
            }
            idle(8 + (pixel % 7 >= 4));
        }
        drain();
        for (unsigned cam = 0; cam < cameras; ++cam) {
            sim::require(received[cam] == fixture_counts[cam] && frames[cam] == 1,
                         "Image fixture count/frame mismatch for camera " + std::to_string(cam));
            sim::require(packers[cam].bit_count() == 0, "Image frame left an unflushed context");
        }
        std::cout << "IMAGE STREAM PASS: " << received[0] << " / " << received[1] << " / " << received[2]
                  << " words match stored fixtures exactly\n";
    }
};

} // namespace

int main(int argc, char** argv) {
    try {
        const auto options = sim::parse_options(argc, argv);
        EntropyBench bench(options);
        bench.run(options.fixture_dir);
        return 0;
    } catch (const std::exception& error) {
        std::cerr << "FAIL ENTROPY: " << error.what() << '\n';
        return 1;
    }
}
