#!/usr/bin/env bash
set -Eeuo pipefail

source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/sim_common.sh"
sim_parse_output_dir "$@"
out_dir="$SIM_OUTPUT_DIR/bench_rate"
mkdir -p "$out_dir"
cxx_bin=$(sim_resolve_program g++ "${CXX_BIN:-g++}")
"$cxx_bin" -std=c++17 -Wall -Wextra -Wpedantic \
    -I "$SIM_WORKSPACE_DIR/src/include" \
    "$SIM_WORKSPACE_DIR/tests/test_bench_rate.cpp" \
    -o "$out_dir/test_bench_rate.exe"
"$out_dir/test_bench_rate.exe"
