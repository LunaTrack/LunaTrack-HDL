#include "Vdpcm_restart_wrapper.h"
#include "sim_support.hpp"

#include <cstdint>
#include <exception>
#include <iostream>

namespace {

class DpcmRestartBench {
public:
    explicit DpcmRestartBench(const sim::Options& options) : simulation(options) {}

    void run() {
        auto& model = simulation.model;
        model.clk = 0;
        model.nrst = 0;
        model.data0 = 0;
        model.x0 = 0;
        model.yeq0_0 = 0;
        model.frame_end0 = 0;
        model.req0 = 0;
        simulation.eval();
        for (int index = 0; index < 4; ++index) simulation.tick();
        model.nrst = 1;
        simulation.eval();

        const int first_row_residual = send_frame_prefix(0x10, 0x20);
        require(first_row_residual == 3, "fresh first epoch row predictor");

        // Capture-local reset must preserve the physical row RAM, while
        // clearing request ownership and all DPCM validity/context control.
        model.req0 = 0;
        model.nrst = 0;
        simulation.eval();
        require(!model.residual_valid && !model.line_write_en,
                "DPCM validity/write gate during reset");
        simulation.tick();
        model.nrst = 1;
        simulation.eval();

        const int second_row_residual = send_frame_prefix(0xf0, 0x20);
        // Fresh second-epoch row zero reconstructs to 0xef after the
        // near-lossless quantizer, so x=0 on row one produces -41. If the
        // old row buffer leaked, the result would be +3 from the previous
        // 0x10 row.
        if (second_row_residual != -41) {
            throw std::runtime_error(
                "DPCM restart predictor residual=" + std::to_string(second_row_residual));
        }
        std::cout << "TB_DPCM_RESTART PASS: row RAM retained, validity/context reset, "
                     "fresh predictor after restart\n";
    }

private:
    sim::Simulation<Vdpcm_restart_wrapper> simulation;

    int send_frame_prefix(uint8_t row0, uint8_t row1) {
        for (int x = 0; x < 224; ++x) send(row0, x, true);
        const auto before = residuals;
        send(row1, 0, false);
        require(residuals == before + 1, "DPCM residual did not retire once");
        return last_residual;
    }

    void send(uint8_t data, int x, bool first_row) {
        auto& model = simulation.model;
        model.data0 = data;
        model.x0 = static_cast<uint8_t>(x);
        model.yeq0_0 = first_row;
        model.frame_end0 = false;
        model.req0 ^= 1;
        const auto before = residuals;
        for (int cycle = 0; cycle < 20; ++cycle) {
            simulation.tick();
            if (model.residual_valid) {
                require(model.residual_sel == 0, "DPCM camera tag");
                last_residual = sign_extend(model.residual_q);
                ++residuals;
            }
        }
        require(residuals == before + 1, "DPCM input was lost or duplicated");
    }

    static int sign_extend(uint8_t value) {
        value &= 0x7f;
        return value & 0x40 ? static_cast<int>(value) - 0x80 : value;
    }

    static void require(bool condition, const char* message) {
        sim::require(condition, message);
    }

    int residuals = 0;
    int last_residual = 0;
};

}

int main(int argc, char** argv) {
    try {
        DpcmRestartBench bench(sim::parse_options(argc, argv));
        bench.run();
        return 0;
    } catch (const std::exception& error) {
        std::cerr << "TB_DPCM_RESTART FAIL: " << error.what() << '\n';
        return 1;
    }
}
