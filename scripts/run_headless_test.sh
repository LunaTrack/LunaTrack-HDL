#!/usr/bin/env bash

set -Eeuo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
if [[ -f "$script_dir/lib/script_common.sh" ]]; then
    workspace_dir=$(cd -- "$script_dir/.." && pwd)
else
    workspace_dir=$(cd -- "$script_dir/../../../.." && pwd)
fi
source "$workspace_dir/scripts/lib/script_common.sh"

output_arg=''
sv2v_arg=''
iverilog_arg=''
vvp_arg=''

usage() {
    cat <<'USAGE'
Usage: run_headless_test.sh [--output-dir DIR] [--sv2v-path PATH]
                            [--iverilog-path PATH] [--vvp-path PATH]

Run the portable headless host simulation in an isolated output directory.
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

output_dir=${output_arg:-$workspace_dir/logic/build/headless_test_sim}
mkdir -p "$output_dir"
output_dir=$(cd -- "$output_dir" && pwd)

sv2v_bin=$(script_resolve_program sv2v "${sv2v_arg:-${SV2V_BIN:-$workspace_dir/tools/sv2v.exe}}")
iverilog_bin=$(script_resolve_program iverilog "${iverilog_arg:-${IVERILOG_BIN:-iverilog}}")
vvp_bin=$(script_resolve_program vvp "${vvp_arg:-${VVP_BIN:-vvp}}")

rtl_dir="$workspace_dir/logic/rtl"
test_rtl_dir="$workspace_dir/logic/test/rtl"
sim_dir="$workspace_dir/logic/test/sim"
sim_model="$workspace_dir/logic/sim/alta_ram9k_icarus.sv"
sources=(
    "$rtl_dir/common.sv"
    "$rtl_dir/capture_lifecycle.sv"
    "$rtl_dir/ahb_mem32_pipeline.sv"
    "$test_rtl_dir/simple_config_slave.sv"
    "$test_rtl_dir/simple_test_producer.sv"
    "$test_rtl_dir/headless_main.sv"
    "$sim_dir/tb_headless_test.sv"
)
for source in "${sources[@]}" "$sim_model"; do
    script_require_file "$source"
done

flat_path="$output_dir/tb_headless_test.flat.v"
flat_body_path="$output_dir/tb_headless_test.body.v"
script_log 'sv2v headless host test'
if ! "$sv2v_bin" -D SIMPLE_PRODUCER_SIM_CHECKS \
    -D SIMPLE_CONFIG_SIM_CHECKS \
    --exclude=SeverityTask --top=TB_HEADLESS_TEST \
    "${sources[@]}" "$sim_model" > "$flat_body_path" \
    2> "$output_dir/tb_headless_test.sv2v.stderr.log"; then
    script_die 'sv2v failed; see tb_headless_test.sv2v.stderr.log'
fi
[[ -s "$flat_body_path" ]] || script_die 'sv2v produced no headless test RTL'
grep -Fq 'requires period_cycles >= 8' "$flat_body_path" || \
    script_die 'sv2v output omitted simple producer simulation checks'
# sv2v drops timescale directives. Restore the bench timebase so #3.125
# generates 160 MHz and sub-nanosecond checks run after nonblocking updates.
{
    printf '%s\n' '`timescale 1ns/1ps'
    cat "$flat_body_path"
} > "$flat_path"

vvp_path="$output_dir/tb_headless_test.vvp"
if ! "$iverilog_bin" -g2012 -DSIMPLE_PRODUCER_SIM_CHECKS \
    -DSIMPLE_CONFIG_SIM_CHECKS -s TB_HEADLESS_TEST \
    -o "$vvp_path" "$flat_path" \
    > "$output_dir/iverilog.stdout.log" \
    2> "$output_dir/iverilog.stderr.log"; then
    script_die 'iverilog failed; see iverilog.stderr.log'
fi
if ! "$vvp_bin" "$vvp_path" > "$output_dir/vvp.stdout.log" \
    2> "$output_dir/vvp.stderr.log"; then
    script_die 'vvp failed; see vvp.stderr.log'
fi
printf 'HEADLESS SIMULATION PASS: %s\n' "$output_dir"
