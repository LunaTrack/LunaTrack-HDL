#pragma once

#include <verilated.h>
#if VM_TRACE_FST
#include <verilated_fst_c.h>
#endif
#if VM_COVERAGE
#include <verilated_cov.h>
#endif
#include <algorithm>
#include <chrono>
#include <charconv>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <limits>
#include <memory>
#include <random>
#include <stdexcept>
#include <string>
#include <vector>

namespace sim {
inline void require(bool condition, const std::string& message) {
    if (!condition) throw std::runtime_error(message);
}

struct Options {
    uint32_t seed = 1;
    std::string fixture_dir;
    int main_clock_mhz = 0;
    double camera_clock_mhz = 0;
    int phase = 0;
    std::string trace_path;
    std::string coverage_path;
};

template<class Integer> inline Integer parse_integer(const std::string& value) {
    Integer result{};
    const auto parsed = std::from_chars(value.data(), value.data() + value.size(), result);
    require(parsed.ec == std::errc{} && parsed.ptr == value.data() + value.size(),
            "invalid integer: " + value);
    return result;
}

inline Options parse_options(int argc, char** argv) {
    Options options;
    for (int i = 1; i < argc; ++i) {
        const std::string arg = argv[i];
        require(i + 1 < argc, "missing value for " + arg);
        const std::string value = argv[++i];
        if (arg == "--seed") options.seed = parse_integer<uint32_t>(value);
        else if (arg == "--fixture-dir") options.fixture_dir = value;
        else if (arg == "--main-clock-mhz") options.main_clock_mhz = parse_integer<int>(value);
        else if (arg == "--camera-clock-mhz") options.camera_clock_mhz = std::stod(value);
        else if (arg == "--phase") options.phase = parse_integer<int>(value);
        else if (arg == "--trace") options.trace_path = value;
        else if (arg == "--coverage") options.coverage_path = value;
        else throw std::runtime_error("unknown option " + arg);
    }
    require(options.main_clock_mhz > 0, "clock must be positive");
    require(options.seed != 0, "seed zero requests nondeterministic Verilator initialization; use a nonzero seed");
    require(options.phase >= 0 && options.phase <= 2, "phase must be 0..2");
    return options;
}

inline std::vector<uint32_t> load_hex(const std::string& path, size_t count = 0) {
    std::ifstream file(path);
    require(file.good(), "missing fixture: " + path);
    std::vector<uint32_t> values;
    std::string token;
    while (file >> token) {
        require(std::all_of(token.begin(), token.end(), [](char c) {
            return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
        }), "invalid hex in " + path);
        size_t used = 0;
        const auto value = std::stoull(token, &used, 16);
        require(used == token.size() && value <= UINT32_MAX, "invalid hex in " + path);
        values.push_back(static_cast<uint32_t>(value));
        require(count == 0 || values.size() <= count, "fixture too long: " + path);
    }
    require(file.eof(), "fixture read failed: " + path);
    require(count == 0 || values.size() == count, "fixture length: " + path + " got " + std::to_string(values.size()));
    return values;
}

class Random {
    std::mt19937 engine;
public:
    explicit Random(uint32_t seed) : engine(seed) {}
    uint32_t next() { return engine(); }
    uint32_t bounded(uint32_t bound) {
        require(bound != 0, "zero RNG bound");
        const uint32_t threshold = -bound % bound;
        uint32_t value;
        do { value = next(); } while (value < threshold);
        return value % bound;
    }
};

template<class Model> class Simulation {
    Options options;
#if VM_TRACE_FST
    std::unique_ptr<VerilatedFstC> trace;
    bool trace_dirty = false;
#endif
public:
    VerilatedContext context;
    Model model;
    explicit Simulation(const Options& opts) : options(opts), context(), model(initialize_context(opts), "TOP") {
#if !VM_TRACE_FST
        require(opts.trace_path.empty(), "FST requires a trace build");
#endif
#if !VM_COVERAGE
        require(opts.coverage_path.empty(), "coverage requires a coverage build");
#endif
#if VM_TRACE_FST
        if (!opts.trace_path.empty()) {
            trace = std::make_unique<VerilatedFstC>();
            model.trace(trace.get(), 99);
            trace->open(opts.trace_path.c_str());
            require(trace->isOpen(), "cannot open FST: " + opts.trace_path);
        }
#endif
    }
    VerilatedContext* initialize_context(const Options& opts) {
        context.randSeed(opts.seed);
        context.randReset(2);
        context.traceEverOn(!opts.trace_path.empty());
        context.timeunit(-12);
        context.timeprecision(-12);
        return &context;
    }
    ~Simulation() {
        model.final();
#if VM_TRACE_FST
        flush_trace();
        if (trace) trace->close();
#endif
#if VM_COVERAGE
        if (!options.coverage_path.empty()) context.coveragep()->write(options.coverage_path.c_str());
#endif
    }
    void eval() {
        model.eval();
        require(!context.gotFinish(), "RTL requested finish/stop");
#if VM_TRACE_FST
        trace_dirty = true;
#endif
    }
    void flush_trace() {
#if VM_TRACE_FST
        if (trace && trace_dirty) trace->dump(context.time());
        trace_dirty = false;
#endif
    }
    void advance_to(uint64_t time) {
        require(time >= context.time(), "simulation time moved backwards");
        if constexpr (requires(Model& m) { m.eventsPending(); m.nextTimeSlot(); }) {
            while (model.eventsPending() && model.nextTimeSlot() <= time) {
                const auto next = model.nextTimeSlot();
                require(next >= context.time(), "stale model event");
                if (next != context.time()) flush_trace();
                context.time(next);
                eval();
                require(!model.eventsPending() || model.nextTimeSlot() > next,
                        "timing event did not advance at " + std::to_string(next));
            }
        }
        if (time != context.time()) flush_trace();
        context.time(time);
    }
    template<class Pre, class Post> void tick(Pre pre, Post post) {
        eval();
        advance_to(context.time() + 500000 / options.main_clock_mhz);
        pre();
        model.clk = 1;
        eval();
        post();
        advance_to(context.time() + 500000 / options.main_clock_mhz);
        model.clk = 0;
        eval();
    }
    void tick() { tick([] {}, [] {}); }
    void reset() {
        model.clk = 0;
        model.nrst = 0;
        eval();
        for (int i = 0; i < 5; ++i) tick();
        model.nrst = 1;
        eval();
    }
};
}
