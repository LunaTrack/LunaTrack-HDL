#!/usr/bin/env bash
set -Eeuo pipefail

source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/sim_common.sh"
sim_parse_output_dir "$@"
out_dir="$SIM_OUTPUT_DIR/bench_observer"
mkdir -p "$out_dir"
cxx_bin=$(sim_resolve_program g++ "${CXX_BIN:-g++}")
"$cxx_bin" -std=c++17 -Wall -Wextra -Wpedantic -DFT_BENCH_NATIVE_TEST \
    -I "$SIM_WORKSPACE_DIR/src/include" \
    "$SIM_WORKSPACE_DIR/tests/test_bench_observer.cpp" \
    "$SIM_WORKSPACE_DIR/src/bench/bench_observer.cpp" \
    "$SIM_WORKSPACE_DIR/src/transport/protocol/protocol_codec.cpp" \
    -o "$out_dir/test_bench_observer.exe"
"$out_dir/test_bench_observer.exe"
