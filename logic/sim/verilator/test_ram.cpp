#include "Vram_wrapper.h"
#include "sim_support.hpp"
#include <array>
#include <cstdint>
#include <iostream>
#include <string>

namespace {
constexpr uint64_t mask36 = (uint64_t{1} << 36) - 1;
uint32_t initial_word(unsigned i) {
    return ((i * 197) ^ (i << 9) ^ 0x2a155) & 0x3ffff;
}
struct Port {
    unsigned address = 0, request = 0;
    bool pending = false;
    uint64_t read = 0, out = 0;
};
// Independent scalar reference: snapshot reads before any same-edge writes.
// Physical lanes and INIT are calculated rather than copied from SV storage.
struct Reference {
    std::array<uint64_t, 512> memory{};
    std::array<Port, 2> port{};
    bool packed, wide;
    Reference(bool packed_mode, bool wide_mode) : packed(packed_mode), wide(wide_mode) {
        for (unsigned i = 0; i < (wide ? 256u : 512u); ++i)
            memory[i] = wide ? initial_word(2 * i) | (uint64_t{initial_word(2 * i + 1)} << 18)
                             : initial_word(i);
    }
    void edge(const Vram_wrapper& m, bool rise_a, bool rise_b) {
        auto previous = port;
        const bool rise[] = {rise_a, rise_b};
        for (unsigned k = 0; k < 2; ++k) {
            if (!rise[k]) continue;
            const bool enabled = k ? m.enb : m.ena;
            const bool reset = !wide && (k ? m.reset_b : m.reset_a);
            if (reset) { port[k] = {}; continue; }
            if (!enabled) continue;
            auto& p = port[k];
            const auto& old = previous[k];
            const bool stalled = k ? m.stall_b : m.stall_a;
            const bool read = k ? m.reb : m.rea;
            unsigned address = k ? m.addr_b : m.addr_a;
            if (wide) address &= 255;
            if (packed) address = (address & 255) + k * 256;
            if (!stalled) p.address = address;
            if (wide && k == 0) continue; // FIFO write port has no read pipeline.
            if (!wide && read && !stalled) p.request = address;
            p.out = old.read;
            if (old.pending) {
                const unsigned current = wide && stalled ? old.address : address;
                p.read = memory[read ? current : (wide ? old.address : old.request)];
            }
            p.pending = read;
        }
        for (unsigned k = 0; k < 2; ++k) {
            if (!rise[k] || !(k ? m.enb : m.ena) ||
                (!wide && (k ? m.reset_b : m.reset_a))) continue;
            const bool write = wide ? k == 0 && m.wea && m.nrst : (k ? m.web : m.wea);
            if (!write) continue;
            unsigned address = k ? m.addr_b : m.addr_a;
            if (wide) address &= 255;
            if (packed) address = (address & 255) + k * 256;
            if (k ? m.stall_b : m.stall_a) address = previous[k].address;
            const uint64_t value = k ? m.data_b : m.data_a;
            const unsigned enables = k ? m.mask_b : m.mask_a;
            for (unsigned lane = 0; lane < (wide ? 4u : 2u); ++lane) {
                const uint64_t bits = uint64_t{511} << (9 * lane);
                if (enables & (1u << lane)) memory[address] = (memory[address] & ~bits) | (value & bits);
            }
        }
    }
    void async_reset(const Vram_wrapper& m) {
        if (!wide) {
            if (m.reset_a) port[0] = {};
            if (m.reset_b) port[1] = {};
        }
    }
};
} // namespace

int main(int argc, char** argv) {
    try {
        const auto options = sim::parse_options(argc, argv);
        sim::Random rng(options.seed);
        auto random = [&]() { return uint64_t{rng.next()} | (uint64_t{rng.next()} << 32); };
        sim::Simulation<Vram_wrapper> simulation(options);
        auto& model = simulation.model;
        Reference quant(false, false), packed(true, false), fifo(false, true);
        unsigned checked = 0;
        auto check = [&] {
            auto equal = [&](uint64_t actual, uint64_t expected, const char* port) {
                sim::require(actual == expected, std::string(port) + " at sample " +
                    std::to_string(checked) + ": got " + std::to_string(actual) +
                    " expected " + std::to_string(expected));
            };
            equal(model.quant_a, quant.port[0].out, "quant A");
            equal(model.quant_b, quant.port[1].read, "quant B (unregistered)");
            equal(model.packed_a, packed.port[0].out, "packed A");
            equal(model.packed_b, packed.port[1].out, "packed B");
            equal(model.fifo_a, fifo.port[1].out, "FIFO A alias");
            equal(model.fifo_b, fifo.port[1].out, "FIFO B");
            sim::require(!model.reference_bad, "vendor-derived comparison mismatch");
            ++checked;
        };
        model.clk = model.clk_b = 0;
        model.nrst = 0;
        model.ena = model.enb = 1;
        model.reset_a = model.reset_b = 0;
        model.rea = model.reb = model.wea = model.web = 0;
        model.stall_a = model.stall_b = 0;
        model.addr_a = model.addr_b = 0;
        model.mask_a = model.mask_b = 0;
        model.data_a = model.data_b = 0;
        simulation.eval();
        check();
        sim::require(model.quant_a == 0 && model.quant_b == 0 &&
            model.packed_a == 0 && model.packed_b == 0 &&
            model.fifo_a == 0 && model.fifo_b == 0,
            "RAM startup pipelines must begin at zero before any request");
        auto edge = [&](bool a, bool b) {
            model.clk = model.clk_b = 0;
            simulation.eval();
            simulation.advance_to(simulation.context.time() + 3125);
            quant.async_reset(model); packed.async_reset(model);
            quant.edge(model, a, b); packed.edge(model, a, b); fifo.edge(model, a, b);
            model.clk = a; model.clk_b = b;
            simulation.eval();
            check();
            simulation.advance_to(simulation.context.time() + 3125);
            model.clk = model.clk_b = 0;
            simulation.eval();
            check();
        };
        // System reset gates FIFO writes, not its read pipeline or payload.
        // Upper lanes avoid writing either extended narrow test instance.
        // Change the address after a one-shot to assert E/E+1/E+2 explicitly.
        model.addr_a = model.addr_b = 17;
        model.mask_a = 12; model.data_a = 0; model.wea = 1;
        model.reb = 1;
        edge(true, true); // E: request while system reset is asserted.
        sim::require(model.fifo_b == 0 && model.quant_b == 0,
            "request edge must not expose the requested word");
        model.reb = 0; model.addr_b = 99;
        edge(true, true); // E+1: saved address read; B is unregistered.
        sim::require(model.fifo_b == 0 && model.quant_b == initial_word(17),
            "E+1 must use the saved one-shot address, with only unregistered B visible");
        edge(true, true); // E+2: FIFO and packed B output registers.
        const uint64_t startup_fifo = initial_word(34) | (uint64_t{initial_word(35)} << 18);
        sim::require(model.fifo_a == startup_fifo && model.fifo_b == startup_fifo &&
            model.packed_b == initial_word(273),
            "E+2 must expose INIT, retain payload during nrst=0 and suppress FIFO writes");
        model.wea = 0; model.mask_a = 0; model.nrst = 1;
        edge(true, true);
        sim::require(model.fifo_b == startup_fifo,
            "system reset release must not discard the RAM payload");
        // Exhaust every initialized physical word, including packed bit-8
        // replacement and FIFO low/high lane order, with consecutive reads.
        model.rea = model.reb = 1;
        for (unsigned i = 0; i < 516; ++i) {
            model.addr_a = i & 511;
            model.addr_b = (511 - (i & 511));
            edge(true, true);
        }
        auto directed_same_address_fifo_read_write = [&] {
            // Drain previous requests, then queue an isolated FIFO B read.
            // E+1 reads the old word while A writes the same physical address
            // on the tied rising edge. E+2 outputs old / reads new; E+3
            // outputs new. Masks select complete 9-bit lanes 0 and 2.
            model.rea = model.reb = model.wea = model.web = 0;
            edge(true, true);
            edge(true, true);
            constexpr unsigned address = 73;
            const uint64_t old_word = fifo.memory[address];
            const uint64_t write_word = old_word ^ mask36;
            const uint64_t selected_lanes = uint64_t{511} | (uint64_t{511} << 18);
            const uint64_t new_word = (old_word & ~selected_lanes) | (write_word & selected_lanes);
            model.addr_a = model.addr_b = address;
            model.mask_a = 5; model.data_a = write_word;
            model.reb = 1;
            edge(true, true); // E: read request, no write yet.
            model.wea = 1;
            edge(true, true); // E+1: pending read and simultaneous masked write.
            model.wea = 0;
            edge(true, true); // E+2: old read-before-write word is visible.
            sim::require(model.fifo_a == old_word && model.fifo_b == old_word,
                "directed_same_address_fifo_read_write: E+2 must return the old word");
            model.reb = 0;
            edge(true, true); // E+3: next read returns the partially updated word.
            sim::require(model.fifo_a == new_word && model.fifo_b == new_word &&
                ((model.fifo_b ^ old_word) & ~selected_lanes) == 0,
                "directed_same_address_fifo_read_write: E+3 must preserve disabled 9-bit lanes");
            // edge() compared every intermediate sample against the independent
            // scalar snapshot-before-write reference, not only these endpoints.
        };
        directed_same_address_fifo_read_write();
        // Directed masks include zero, each 9-bit lane, and all lanes. Read
        // back every location after writes so a broken write cannot hide.
        model.rea = model.reb = 0;
        model.wea = 1;
        for (unsigned i = 0; i < 512; ++i) {
            model.addr_a = i; model.mask_a = i & 15;
            model.data_a = random() & mask36;
            edge(true, false);
        }
        model.wea = 0; model.rea = model.reb = 1;
        for (unsigned i = 0; i < 516; ++i) {
            model.addr_a = model.addr_b = i & 511;
            edge(true, true);
        }
        // One-shot requests, clock holds, write-address stalls, resets between
        // edges and port clocks at different cadences. No simultaneous writes
        // to a shared address: that vendor collision contract is undefined.
        for (unsigned i = 0; i < 12000; ++i) {
            model.ena = (random() & 3) != 0; model.enb = (random() & 3) != 0;
            model.addr_a = random() & 511; model.addr_b = random() & 511;
            model.rea = random() & 1; model.reb = random() & 1;
            model.wea = (random() & 7) == 0;
            model.web = !model.wea && (random() & 7) == 0;
            model.stall_a = (random() & 3) == 0; model.stall_b = (random() & 3) == 0;
            model.mask_a = random() & 15; model.mask_b = random() & 15;
            model.data_a = random() & mask36; model.data_b = random() & mask36;
            model.reset_a = i % 257 == 0; model.reset_b = i % 263 == 0;
            model.nrst = i % 269 != 0;
            quant.async_reset(model); packed.async_reset(model);
            simulation.eval();
            check(); // asynchronous reset must be visible before a clock.
            edge(i % 3 != 0, i % 5 != 0);
        }
        std::cout << "PASS RAM: " << checked << " samples, seed " << options.seed
                  << "; INIT, latency, masks, same-address FIFO read/write, packed halves, enables, stalls, clocks and reset\n";
        return 0;
    } catch (const std::exception& error) {
        std::cerr << "FAIL RAM: " << error.what() << '\n';
        return 1;
    }
}
