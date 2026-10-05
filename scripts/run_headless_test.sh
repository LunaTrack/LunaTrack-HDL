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
verilator_arg=''
simulator='verilator'

usage() {
    cat <<'USAGE'
Usage: run_headless_test.sh [--simulator verilator|icarus] [--output-dir DIR]
                            [--sv2v-path PATH] [--iverilog-path PATH]
                            [--vvp-path PATH] [--verilator-path PATH]

Run the headless host simulation. Verilator is the default; choose Icarus for
four-state runs or when Verilator is not available.
USAGE
}

while (($# > 0)); do
    case "$1" in
        --simulator|-Simulator)
            (($# >= 2)) || { usage >&2; exit 2; }
            simulator=$2
            shift 2
            ;;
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
        --verilator-path|-VerilatorPath)
            (($# >= 2)) || { usage >&2; exit 2; }
            verilator_arg=$2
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

case "$simulator" in
    verilator|icarus) ;;
    *) printf 'ERROR: unsupported simulator: %s\n' "$simulator" >&2; usage >&2; exit 2 ;;
esac

output_dir=${output_arg:-$workspace_dir/logic/build/headless_test_sim}
mkdir -p "$output_dir"
output_dir=$(cd -- "$output_dir" && pwd)

rtl_dir="$workspace_dir/logic/rtl"
test_rtl_dir="$workspace_dir/logic/test/rtl"
sim_dir="$workspace_dir/logic/test/sim"
sim_model="$workspace_dir/logic/sim/alta_ram9k_icarus.sv"
verilator_ram_model="$workspace_dir/logic/sim/verilator/alta_ram9k_verilator.sv"
sources=(
    "$rtl_dir/common.sv"
    "$rtl_dir/capture_lifecycle.sv"
    "$rtl_dir/ahb_mem32_pipeline.sv"
    "$test_rtl_dir/simple_config_slave.sv"
    "$test_rtl_dir/simple_test_producer.sv"
    "$test_rtl_dir/headless_main.sv"
    "$sim_dir/tb_headless_test.sv"
)
for source in "${sources[@]}"; do
    script_require_file "$source"
done

if [[ "$simulator" == verilator ]]; then
    script_require_file "$verilator_ram_model"
    verilator_bin=$(script_resolve_program verilator "${verilator_arg:-verilator}")
    python3_bin=$(script_resolve_program 'Python 3' "${PYTHON_BIN:-python3}")
    makeflags="PYTHON3=\"$python3_bin\""
    obj_dir="$output_dir/verilator_obj"
    script_log 'Verilator headless host test'
    if ! "$verilator_bin" --binary --timing --assert --timescale 1ns/1ps \
        --top-module TB_HEADLESS_TEST --Mdir "$obj_dir" -j 4 \
        -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -MAKEFLAGS "$makeflags" \
        -DSIMPLE_PRODUCER_SIM_CHECKS -DSIMPLE_CONFIG_SIM_CHECKS \
        "${sources[@]}" "$verilator_ram_model" \
        > "$output_dir/verilator.build.stdout.log" \
        2> "$output_dir/verilator.build.stderr.log"; then
        script_die 'Verilator failed; see verilator.build.stdout.log and verilator.build.stderr.log'
    fi
    verilator_exe="$obj_dir/VTB_HEADLESS_TEST"
    [[ -f "$verilator_exe" ]] || verilator_exe="$verilator_exe.exe"
    script_require_file "$verilator_exe"
    if ! "$verilator_exe" > "$output_dir/verilator.stdout.log" \
        2> "$output_dir/verilator.stderr.log"; then
        script_die 'Verilator simulation failed; see verilator.stdout.log and verilator.stderr.log'
    fi
    grep -Fq 'TB_HEADLESS_TEST PASS:' "$output_dir/verilator.stdout.log" || \
        script_die 'Verilator simulation did not report PASS; see verilator.stdout.log'
    cat "$output_dir/verilator.stdout.log"
else
    script_require_file "$sim_model"
    sv2v_bin=$(script_resolve_program sv2v "${sv2v_arg:-${SV2V_BIN:-$workspace_dir/tools/sv2v.exe}}")
    iverilog_bin=$(script_resolve_program iverilog "${iverilog_arg:-${IVERILOG_BIN:-iverilog}}")
    vvp_bin=$(script_resolve_program vvp "${vvp_arg:-${VVP_BIN:-vvp}}")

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
    grep -Fq 'TB_HEADLESS_TEST PASS:' "$output_dir/vvp.stdout.log" || \
        script_die 'Icarus simulation did not report PASS; see vvp.stdout.log'
    cat "$output_dir/vvp.stdout.log"
fi
printf 'HEADLESS SIMULATION PASS: %s\n' "$output_dir"
