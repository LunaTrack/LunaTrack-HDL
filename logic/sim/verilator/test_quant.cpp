#include "Vquant_wrapper.h"
#include "codec_reference.hpp"
#include "sim_support.hpp"

#include <exception>
#include <iostream>
#include <string>
#include <vector>

namespace {

class QuantBench {
public:
    explicit QuantBench(const sim::Options& options) : simulation(options) {
        simulation.model.clk = 0;
        simulation.model.nrst = 1;
        simulation.model.valid_in = 0;
        simulation.eval();
        const auto& model = simulation.model;
        sim::require(model.latency > 0, "Quantizer latency must be positive");
        sim::require(model.sq_size > 1 && model.sq_size < 16, "Unsupported quantizer residual width");
        pipeline.resize(model.latency);
    }

    void run() {
        reset();
        for (unsigned phase = 1; phase <= pipeline.size(); ++phase) {
            for (unsigned i = 0; i < phase; ++i) send(i % 2 ? 255 : 0, i % 2 ? 251 : 4);
            reset();
        }
        const uint64_t exhaustive_start = checked;
        for (unsigned pixel = 0; pixel < 256; ++pixel) {
            for (unsigned predictor = 0; predictor < 256; ++predictor) {
                if ((pixel + predictor) % 31 == 0) send(255 - pixel, 255 - predictor, false);
                send(pixel, predictor);
            }
        }
        drain();
        sim::require(checked - exhaustive_start == 65536, "Quantizer did not check all 65536 pairs");
        sim::require(simulation.model.near_value == 0 || (clipped_low && clipped_high), "Quantizer clipping coverage incomplete");
        for (bool seen : corrections) sim::require(seen, "Quantizer correction coverage incomplete");
        std::cout << "PASS QUANT: 65536 X/predictor pairs; NEAR=" << simulation.model.near_value
                  << ", " << pipeline.size() << " stages, signed residuals, error bound, tags, bubbles and reset\n";
    }

private:
    struct Expected {
        bool valid = false;
        codec::Quantized value{};
        unsigned pixel = 0, sel = 0;
    };
    sim::Simulation<Vquant_wrapper> simulation;
    std::vector<Expected> pipeline;
    std::vector<bool> corrections;
    uint64_t checked = 0, sent = 0;
    bool clipped_low = false, clipped_high = false;

    void send(unsigned pixel, unsigned predictor, bool valid = true) {
        auto& model = simulation.model;
        model.x = pixel;
        model.predictor = predictor;
        model.valid_in = valid;
        model.sel_in = (pixel + predictor + sent++) % 3;
        Expected input;
        simulation.tick([&] {
            input = {valid, codec::quantize(model.x, model.predictor), pixel, model.sel_in};
            if (!valid) return;
            const int offset = codec::quant_offset(std::abs(input.value.q));
            const int decoded = static_cast<int>(predictor) + (input.value.q < 0 ? -offset : offset);
            clipped_low = clipped_low || decoded < 0;
            clipped_high = clipped_high || decoded > 255;
            const int correction = static_cast<int>(pixel) - decoded;
            if (corrections.empty()) corrections.resize(2 * model.near_value + 1);
            sim::require(std::abs(correction) <= static_cast<int>(model.near_value), "Quantizer reference correction out of range");
            corrections[correction + static_cast<int>(model.near_value)] = true;
        }, [&] {
            for (unsigned i = pipeline.size() - 1; i > 0; --i) pipeline[i] = pipeline[i - 1];
            pipeline[0] = input;
            const auto& expected = pipeline.back();
            const std::string where = "QUANT after input " + std::to_string(sent);
            sim::require(model.valid_out == expected.valid, where + ": valid latency mismatch");
            if (!expected.valid) return;
            sim::require(static_cast<int32_t>(model.quantized) == expected.value.q, where + ": signed residual mismatch");
            sim::require(model.reconstructed == expected.value.reconstructed && model.sel_out == expected.sel,
                         where + ": reconstruction/tag mismatch");
            const int error = std::abs(static_cast<int>(model.reconstructed) - static_cast<int>(expected.pixel));
            sim::require(error <= static_cast<int>(model.near_value), where + ": NEAR error bound exceeded");
            // The fine bins near zero carry a tighter bound than NEAR.
            const int magnitude = std::abs(expected.value.q);
            sim::require(magnitude > 2 || error <= (magnitude <= 1 ? 1 : 2), where + ": fine-bin error bound exceeded");
            ++checked;
        });
    }

    void drain() {
        for (unsigned i = 0; i < pipeline.size() + 2; ++i) send(i % 2 ? 255 : 0, i % 2 ? 0 : 255, false);
        for (const auto& expected : pipeline) sim::require(!expected.valid, "Quantizer drain incomplete");
    }

    void reset() {
        auto& model = simulation.model;
        model.nrst = 0;
        model.valid_in = 0;
        simulation.eval();
        sim::require(model.valid_out == 0, "Quantizer asynchronous reset did not clear valid");
        std::fill(pipeline.begin(), pipeline.end(), Expected{});
        simulation.reset();
        sim::require(model.valid_out == 0, "Quantizer reset release produced valid");
        drain();
    }
};

} // namespace

int main(int argc, char** argv) {
    try {
        QuantBench bench(sim::parse_options(argc, argv));
        bench.run();
        return 0;
    } catch (const std::exception& error) {
        std::cerr << "FAIL QUANT: " << error.what() << '\n';
        return 1;
    }
}
