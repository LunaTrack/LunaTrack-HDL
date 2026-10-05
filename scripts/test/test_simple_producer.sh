#!/usr/bin/env bash

set -Eeuo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
workspace_dir=$(cd -- "$script_dir/../.." && pwd)
source "$workspace_dir/scripts/lib/script_common.sh"

output_arg=''
sv2v_arg=''
iverilog_arg=''
vvp_arg=''
verilator_arg=''
simulator='verilator'

usage() {
    cat <<'USAGE'
Usage: test_simple_producer.sh [--simulator verilator|icarus] [--output-dir DIR]
                               [--sv2v-path PATH] [--iverilog-path PATH]
                               [--vvp-path PATH] [--verilator-path PATH]

Run the independent fixed-period producer simulation. Verilator is the
default; choose Icarus for four-state runs or when Verilator is not available.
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

output_dir=${output_arg:-$workspace_dir/logic/build/headless_simple_producer_unit}
mkdir -p "$output_dir"
output_dir=$(cd -- "$output_dir" && pwd)

rtl_dir="$workspace_dir/logic/rtl"
test_rtl_dir="$workspace_dir/logic/test/rtl"
sim_dir="$workspace_dir/logic/test/sim"
sources=(
    "$rtl_dir/common.sv"
    "$test_rtl_dir/simple_test_producer.sv"
    "$sim_dir/tb_simple_test_producer.sv"
)
for source in "${sources[@]}"; do
    script_require_file "$source"
done

top=TB_SIMPLE_TEST_PRODUCER
if [[ "$simulator" == verilator ]]; then
    verilator_bin=$(script_resolve_program verilator "${verilator_arg:-verilator}")
    python3_bin=$(script_resolve_program 'Python 3' "${PYTHON_BIN:-python3}")
    makeflags="PYTHON3=\"$python3_bin\""
    obj_dir="$output_dir/verilator_obj"
    script_log "Verilator $top"
    if ! "$verilator_bin" --binary --timing --assert --timescale 1ns/1ps \
        --top-module "$top" --Mdir "$obj_dir" -j 4 \
        -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -MAKEFLAGS "$makeflags" \
        -DSIMPLE_PRODUCER_SIM_CHECKS "${sources[@]}" \
        > "$output_dir/$top.verilator.build.stdout.log" \
        2> "$output_dir/$top.verilator.build.stderr.log"; then
        script_die "Verilator failed; see $top.verilator.build.stdout.log and $top.verilator.build.stderr.log"
    fi
    verilator_exe="$obj_dir/V$top"
    [[ -f "$verilator_exe" ]] || verilator_exe="$verilator_exe.exe"
    script_require_file "$verilator_exe"
    if ! "$verilator_exe" > "$output_dir/$top.verilator.stdout.log" \
        2> "$output_dir/$top.verilator.stderr.log"; then
        script_die "Verilator simulation failed; see $top.verilator.stdout.log and $top.verilator.stderr.log"
    fi
    grep -Fq 'SIMPLE PRODUCER PASS:' "$output_dir/$top.verilator.stdout.log" || \
        script_die "$top did not report PASS; see $top.verilator.stdout.log"
    cat "$output_dir/$top.verilator.stdout.log"
else
    sv2v_bin=$(script_resolve_program sv2v "${sv2v_arg:-${SV2V_BIN:-$workspace_dir/tools/sv2v.exe}}")
    iverilog_bin=$(script_resolve_program iverilog "${iverilog_arg:-${IVERILOG_BIN:-iverilog}}")
    vvp_bin=$(script_resolve_program vvp "${vvp_arg:-${VVP_BIN:-vvp}}")

    flat_body_path="$output_dir/$top.body.v"
    flat_path="$output_dir/$top.flat.v"
    vvp_path="$output_dir/$top.vvp"

    script_log "sv2v $top"
    if ! "$sv2v_bin" -D SIMPLE_PRODUCER_SIM_CHECKS \
        --exclude=SeverityTask --top="$top" \
        "${sources[@]}" > "$flat_body_path" \
        2> "$output_dir/$top.sv2v.stderr.log"; then
        script_die "sv2v failed; see $top.sv2v.stderr.log"
    fi
    [[ -s "$flat_body_path" ]] || script_die "sv2v produced no $top RTL"
    grep -Fq 'requires period_cycles >= 8' "$flat_body_path" || \
        script_die 'sv2v output omitted the producer interval guard'

    # sv2v drops timescale directives; restore fractional delays and the 160 MHz
    # edge spacing used by the bench's timebase guard.
    {
        printf '%s\n' '`timescale 1ns/1ps'
        cat "$flat_body_path"
    } > "$flat_path"

    if ! "$iverilog_bin" -g2012 -DSIMPLE_PRODUCER_SIM_CHECKS -s "$top" \
        -o "$vvp_path" "$flat_path" \
        > "$output_dir/$top.iverilog.stdout.log" \
        2> "$output_dir/$top.iverilog.stderr.log"; then
        script_die "iverilog failed; see $top.iverilog.stderr.log"
    fi
    if ! "$vvp_bin" "$vvp_path" \
        > "$output_dir/$top.vvp.stdout.log" \
        2> "$output_dir/$top.vvp.stderr.log"; then
        script_die "vvp failed; see $top.vvp.stdout.log"
    fi
    grep -Fq 'SIMPLE PRODUCER PASS:' "$output_dir/$top.vvp.stdout.log" || \
        script_die "$top did not report PASS; see $top.vvp.stdout.log"
    cat "$output_dir/$top.vvp.stdout.log"
fi
