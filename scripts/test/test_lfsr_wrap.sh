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

Run the focused 16-bit producer counter-wrap regression.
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
    "$sim_dir/tb_lfsr_counter_wrap.sv"
)
for source in "${sources[@]}"; do
    script_require_file "$source"
done

flat_path="$output_dir/tb_lfsr_counter_wrap.flat.v"
script_log 'sv2v LFSR counter-wrap test'
if ! "$sv2v_bin" --exclude=SeverityTask --top=TB_LFSR_COUNTER_WRAP \
    "${sources[@]}" > "$flat_path" \
    2> "$output_dir/tb_lfsr_counter_wrap.sv2v.stderr.log"; then
    script_die 'sv2v failed; see tb_lfsr_counter_wrap.sv2v.stderr.log'
fi
[[ -s "$flat_path" ]] || script_die 'sv2v produced no counter-wrap test RTL'

vvp_path="$output_dir/tb_lfsr_counter_wrap.vvp"
if ! "$iverilog_bin" -g2012 -s TB_LFSR_COUNTER_WRAP -o "$vvp_path" "$flat_path" \
    > "$output_dir/iverilog.stdout.log" \
    2> "$output_dir/iverilog.stderr.log"; then
    script_die 'iverilog failed; see iverilog.stderr.log'
fi
if ! "$vvp_bin" "$vvp_path" > "$output_dir/vvp.stdout.log" \
    2> "$output_dir/vvp.stderr.log"; then
    script_die 'vvp failed; see vvp.stderr.log'
fi
grep -Fq 'LFSR COUNTER WRAP PASS:' "$output_dir/vvp.stdout.log" || \
    script_die 'counter-wrap test did not report PASS; see vvp.stdout.log'
cat "$output_dir/vvp.stdout.log"
printf 'LFSR WRAP SIMULATION PASS: %s\n' "$output_dir"
