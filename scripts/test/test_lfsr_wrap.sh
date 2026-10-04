#!/usr/bin/env bash

set -Eeuo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
workspace_dir=$(cd -- "$script_dir/../.." && pwd)
source "$workspace_dir/scripts/lib/script_common.sh"

output_arg=''
sv2v_arg=''
iverilog_arg=''
vvp_arg=''

usage() {
    cat <<'USAGE'
Usage: test_lfsr_wrap.sh [--output-dir DIR] [--sv2v-path PATH]
                         [--iverilog-path PATH] [--vvp-path PATH]

Run focused producer counter-wrap, fractional cadence and burst-boundary regressions.
USAGE
}

while (($# > 0)); do
    case "$1" in
        --output-dir|-OutputDir)
            (($# >= 2)) || { usage >&2; exit 2; }
            output_arg=$2
            shift 2
            ;;
        --sv2v-path|-Sv2vPath)
            (($# >= 2)) || { usage >&2; exit 2; }
            sv2v_arg=$2
            shift 2
            ;;
        --iverilog-path|-IcarusPath)
            (($# >= 2)) || { usage >&2; exit 2; }
            iverilog_arg=$2
            shift 2
            ;;
        --vvp-path|-VvpPath)
            (($# >= 2)) || { usage >&2; exit 2; }
            vvp_arg=$2
            shift 2
            ;;
        --help|-h)
            usage
            exit 0
            ;;
        *)
            printf 'ERROR: unknown argument: %s\n' "$1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

output_dir=${output_arg:-$workspace_dir/logic/build/lfsr_wrap_sim}
mkdir -p "$output_dir"
output_dir=$(cd -- "$output_dir" && pwd)

sv2v_bin=$(script_resolve_program sv2v "${sv2v_arg:-${SV2V_BIN:-$workspace_dir/tools/sv2v.exe}}")
iverilog_bin=$(script_resolve_program iverilog "${iverilog_arg:-${IVERILOG_BIN:-iverilog}}")
vvp_bin=$(script_resolve_program vvp "${vvp_arg:-${VVP_BIN:-vvp}}")

rtl_dir="$workspace_dir/logic/rtl"
test_rtl_dir="$workspace_dir/logic/test/rtl"
sim_dir="$workspace_dir/logic/test/sim"
sources=(
    "$rtl_dir/common.sv"
    "$test_rtl_dir/lfsr_test_producer.sv"
)
for source in "${sources[@]}"; do
    script_require_file "$source"
done

run_bench() {
    local top=$1
    local bench_file=$2
    local pass_marker=$3
    local flat_path="$output_dir/$top.flat.v"
    local flat_body_path="$output_dir/$top.body.v"
    local vvp_path="$output_dir/$top.vvp"
    local bench_sources=("${sources[@]}" "$sim_dir/$bench_file")

    script_require_file "$sim_dir/$bench_file"
    script_log "sv2v $top"
    if ! "$sv2v_bin" --exclude=SeverityTask --top="$top" \
        "${bench_sources[@]}" > "$flat_body_path" \
        2> "$output_dir/$top.sv2v.stderr.log"; then
        script_die "sv2v failed; see $top.sv2v.stderr.log"
    fi
    [[ -s "$flat_body_path" ]] || script_die "sv2v produced no $top RTL"
    # sv2v strips the source timescale; preserve fractional settle delays.
    {
        printf '%s\n' '`timescale 1ns/1ps'
        cat "$flat_body_path"
    } > "$flat_path"

    if ! "$iverilog_bin" -g2012 -s "$top" -o "$vvp_path" "$flat_path" \
        > "$output_dir/$top.iverilog.stdout.log" \
        2> "$output_dir/$top.iverilog.stderr.log"; then
        script_die "iverilog failed; see $top.iverilog.stderr.log"
    fi
    if ! "$vvp_bin" "$vvp_path" > "$output_dir/$top.vvp.stdout.log" \
        2> "$output_dir/$top.vvp.stderr.log"; then
        script_die "vvp failed; see $top.vvp.stderr.log"
    fi
    grep -Fq "$pass_marker" "$output_dir/$top.vvp.stdout.log" || \
        script_die "$top did not report PASS; see $top.vvp.stdout.log"
    cat "$output_dir/$top.vvp.stdout.log"
}

run_bench TB_LFSR_COUNTER_WRAP tb_lfsr_counter_wrap.sv 'LFSR COUNTER WRAP PASS:'
run_bench TB_LFSR_TIMING_CONTROLS tb_lfsr_timing_controls.sv 'LFSR TIMING CONTROLS PASS:'
printf 'LFSR FOCUSED SIMULATIONS PASS: %s\n' "$output_dir"
