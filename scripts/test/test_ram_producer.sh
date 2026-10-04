#!/usr/bin/env bash

set -Eeuo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
workspace_dir=$(cd -- "$script_dir/../.." && pwd)
source "$workspace_dir/scripts/lib/script_common.sh"

output_arg=''
sv2v_arg=''
iverilog_arg=''
vvp_arg=''
skip_full255=0

usage() {
    cat <<'USAGE'
Usage: test_ram_producer.sh [--output-dir DIR] [--sv2v-path PATH]
                            [--iverilog-path PATH] [--vvp-path PATH]
                            [--skip-full255]

Run the independent RAM-backed headless producer reference simulation.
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
        --skip-full255)
            skip_full255=1
            shift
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

output_dir=${output_arg:-$workspace_dir/logic/build/headless_ram_producer_unit}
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
    "$test_rtl_dir/ram_test_producer.sv"
    "$sim_dir/tb_ram_test_producer.sv"
)
ram_model="$workspace_dir/logic/sim/alta_ram9k_icarus.sv"
for source in "${sources[@]}" "$ram_model"; do
    script_require_file "$source"
done

top=TB_RAM_TEST_PRODUCER
flat_body_path="$output_dir/$top.body.v"
flat_path="$output_dir/$top.flat.v"
vvp_path="$output_dir/$top.vvp"

script_log "sv2v $top"
if ! "$sv2v_bin" -D RAM_PRODUCER_SIM_CHECKS \
    --exclude=SeverityTask --top="$top" \
    "${sources[@]}" > "$flat_body_path" \
    2> "$output_dir/$top.sv2v.stderr.log"; then
    script_die "sv2v failed; see $top.sv2v.stderr.log"
fi
[[ -s "$flat_body_path" ]] || script_die "sv2v produced no $top RTL"
for monitor in \
    'requires cadence_reload_short >= 7' \
    'cadence_due/countdown invariant failed' \
    'tick collided with an owned RAM token'; do
    grep -Fq "$monitor" "$flat_body_path" || \
        script_die "sv2v output omitted simulation monitor: $monitor"
done

# sv2v strips the source timescale, so restore fractional delays explicitly.
{
    printf '%s\n' '`timescale 1ns/1ps'
    cat "$flat_body_path"
} > "$flat_path"

if ! "$iverilog_bin" -g2012 -DRAM_PRODUCER_SIM_CHECKS -s "$top" \
    -o "$vvp_path" "$flat_path" "$ram_model" \
    > "$output_dir/$top.iverilog.stdout.log" \
    2> "$output_dir/$top.iverilog.stderr.log"; then
    script_die "iverilog failed; see $top.iverilog.stderr.log"
fi
vvp_args=()
if ((skip_full255)); then
    vvp_args+=(+SKIP_FULL255)
fi
if ! "$vvp_bin" "$vvp_path" "${vvp_args[@]}" \
    > "$output_dir/$top.vvp.stdout.log" \
    2> "$output_dir/$top.vvp.stderr.log"; then
    script_die "vvp failed; see $top.vvp.stderr.log"
fi
grep -Fq 'RAM PRODUCER REFERENCE PASS:' "$output_dir/$top.vvp.stdout.log" || \
    script_die "$top did not report PASS; see $top.vvp.stdout.log"
cat "$output_dir/$top.vvp.stdout.log"

run_expected_failure() {
    local variant=$1
    local define_name=$2
    local plusarg=$3
    local expected_diagnostic=$4
    local body_path="$output_dir/$top.$variant.body.v"
    local flat_path="$output_dir/$top.$variant.flat.v"
    local vvp_path="$output_dir/$top.$variant.vvp"
    local log_path="$output_dir/$top.$variant.expected_failure.log"

    script_log "sv2v $top negative=$variant"
    if ! "$sv2v_bin" -D RAM_PRODUCER_SIM_CHECKS -D "$define_name" \
        --exclude=SeverityTask --top="$top" \
        "${sources[@]}" > "$body_path" \
        2> "$output_dir/$top.$variant.sv2v.stderr.log"; then
        script_die "sv2v failed for negative control $variant"
    fi
    [[ -s "$body_path" ]] || script_die "sv2v produced no RTL for negative control $variant"
    for monitor in \
        'requires cadence_reload_short >= 7' \
        'cadence_due/countdown invariant failed' \
        'tick collided with an owned RAM token'; do
        grep -Fq "$monitor" "$body_path" || \
            script_die "sv2v output omitted simulation monitor for negative control $variant: $monitor"
    done

    {
        printf '%s\n' '`timescale 1ns/1ps'
        cat "$body_path"
    } > "$flat_path"

    if ! "$iverilog_bin" -g2012 -DRAM_PRODUCER_SIM_CHECKS -D"$define_name" \
        -s "$top" -o "$vvp_path" "$flat_path" "$ram_model" \
        > "$output_dir/$top.$variant.iverilog.stdout.log" \
        2> "$output_dir/$top.$variant.iverilog.stderr.log"; then
        script_die "iverilog failed for negative control $variant"
    fi
    if "$vvp_bin" "$vvp_path" "+$plusarg" > "$log_path" 2>&1; then
        script_die "negative control $variant unexpectedly passed"
    fi
    grep -Fq "$expected_diagnostic" "$log_path" || \
        script_die "negative control $variant failed without expected diagnostic '$expected_diagnostic'; see $log_path"
    printf 'RAM PRODUCER NEGATIVE CONTROL PASS: %s\n' "$variant"
}

run_expected_failure \
    output_latency RAM_PRODUCER_NEG_LATENCY NEG_LATENCY \
    'public producer output differs from the independent four-edge reference'
run_expected_failure \
    invalid_slot_bypass RAM_PRODUCER_NEG_BYPASS_INVALID NEG_BYPASS_INVALID \
    'E3 did not capture the owned RAM record and local flags'
run_expected_failure \
    unsupported_cadence RAM_PRODUCER_NEG_UNSUPPORTED_CADENCE NEG_UNSUPPORTED_CADENCE \
    'RAM_TEST_PRODUCER requires cadence_reload_short >= 7'
