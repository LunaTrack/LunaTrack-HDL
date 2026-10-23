#include "Vmed_wrapper.h"
#include "codec_reference.hpp"
#include "sim_support.hpp"

#include <array>
#include <exception>
#include <iostream>
#include <string>

namespace {

class MedBench {
public:
    explicit MedBench(const sim::Options& options) : simulation(options), random(options.seed) {
        simulation.model.clk = 0;
        simulation.model.nrst = 1;
        simulation.model.valid_in = 0;
        simulation.eval();
        latency = simulation.model.latency;
        sim::require(latency > 0, "MED latency must be positive");
        pipeline.resize(latency);
    }

    void run() {
        reset();
        // Verilator is two-state. Vary all unused neighbors to prove border
        // independence; X-contamination coverage remains in the Icarus TB.
        send(0, 255, 85, true, true);
        for (unsigned value = 0; value < 256; ++value) {
            send(value, random.next(), random.next(), false, true);
            send(random.next(), value, random.next(), true, false);
            send(random.next(), random.next(), random.next(), true, true);
        }
        // Reset at each pipeline position, including a live output valid.
        for (unsigned phase = 1; phase <= latency; ++phase) {
            for (unsigned i = 0; i < phase; ++i) send(11 + i, 99, 45, false, false);
            reset();
            send(random.next(), random.next(), random.next(), true, true);
            drain();
        }
        const uint64_t directed_start = checked;
        for (unsigned a = 0; a < 256; ++a) {
            for (unsigned b = 0; b < 256; ++b) {
                const unsigned lo = std::min(a, b);
                const unsigned hi = std::max(a, b);
                for (unsigned c : {0U, 255U, a, b, (a + b) / 2, lo == 0 ? 0 : lo - 1, hi == 255 ? 255 : hi + 1}) {
                    send(a, b, c, false, false);
                }
            }
        }
        drain();
        sim::require(checked - directed_start == 256U * 256U * 7U, "MED directed coverage incomplete");
        for (unsigned i = 0; i < 50000; ++i) {
            const bool valid = random.bounded(4) != 0;
            const unsigned a = random.next(), b = random.next(), c = random.next();
            const bool xeq0 = random.bounded(2), yeq0 = random.bounded(2);
            send(a, b, c, xeq0, yeq0, valid);
        }
        drain();
        std::cout << "PASS MED: " << checked << " predictions; exhaustive A/B boundary vectors, "
                  << latency << "-clock latency, tags, bubbles, borders and reset\n";
    }

private:
    unsigned latency = 0;
    struct Expected {
        bool valid = false;
        uint8_t data = 0;
        unsigned sel = 0;
    };
    sim::Simulation<Vmed_wrapper> simulation;
    sim::Random random;
    std::vector<Expected> pipeline;
    uint64_t sent = 0, checked = 0;

    void send(unsigned a, unsigned b, unsigned c, bool xeq0, bool yeq0, bool valid = true) {
        auto& model = simulation.model;
        model.a = static_cast<uint8_t>(a);
        model.b = static_cast<uint8_t>(b);
        model.c = static_cast<uint8_t>(c);
        model.xeq0 = xeq0;
        model.yeq0 = yeq0;
        model.valid_in = valid;
        model.sel_in = sent++ % 3;
        Expected input;
        simulation.tick([&] {
            input = {valid, codec::med(model.a, model.b, model.c, xeq0, yeq0), model.sel_in};
        }, [&] {
            for (unsigned i = latency - 1; i > 0; --i) pipeline[i] = pipeline[i - 1];
            pipeline[0] = input;
            const auto& expected = pipeline.back();
            const std::string where = "MED after input " + std::to_string(sent);
            sim::require(model.valid_out == expected.valid, where + ": valid latency mismatch");
            if (!expected.valid) return;
            sim::require(model.x_hat == expected.data && model.sel_out == expected.sel, where + ": prediction/tag mismatch");
            ++checked;
        });
    }

    void drain() {
        for (unsigned i = 0; i < latency + 1; ++i) send(random.next(), random.next(), random.next(), false, false, false);
        for (const auto& expected : pipeline) sim::require(!expected.valid, "MED drain incomplete");
    }

    void reset() {
        auto& model = simulation.model;
        model.nrst = 0;
        model.valid_in = 0;
        simulation.eval();
        sim::require(model.valid_out == 0, "MED asynchronous reset did not clear valid");
        std::fill(pipeline.begin(), pipeline.end(), Expected{});
        simulation.reset();
        sim::require(model.valid_out == 0, "MED reset release produced valid");
        drain();
    }
};

} // namespace

int main(int argc, char** argv) {
    try {
        MedBench bench(sim::parse_options(argc, argv));
        bench.run();
        return 0;
    } catch (const std::exception& error) {
        std::cerr << "FAIL MED: " << error.what() << '\n';
        return 1;
    }
}
