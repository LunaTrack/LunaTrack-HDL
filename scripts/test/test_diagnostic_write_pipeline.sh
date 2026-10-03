#!/usr/bin/env bash

set -Eeuo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
workspace_dir=$(cd -- "$script_dir/../.." && pwd)
source "$workspace_dir/scripts/lib/script_common.sh"

output_arg=''
iverilog_arg=''
vvp_arg=''

usage() {
    cat <<'USAGE'
Usage: test_diagnostic_write_pipeline.sh [--output-dir DIR]
                                        [--iverilog-path PATH] [--vvp-path PATH]

Run the focused headless diagnostic buffered-write pipeline simulation.
USAGE
}

while (($# > 0)); do
    case "$1" in
        --output-dir|-OutputDir)
            (($# >= 2)) || { usage >&2; exit 2; }
            output_arg=$2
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

output_dir=${output_arg:-$workspace_dir/logic/build/diagnostic_write_pipeline_sim}
mkdir -p "$output_dir"
output_dir=$(cd -- "$output_dir" && pwd)

iverilog_bin=$(script_resolve_program iverilog "${iverilog_arg:-${IVERILOG_BIN:-iverilog}}")
vvp_bin=$(script_resolve_program vvp "${vvp_arg:-${VVP_BIN:-vvp}}")
rtl_file="$workspace_dir/logic/test/rtl/mem_ahb_diagnostic_slave.sv"
bench_file="$workspace_dir/logic/test/sim/tb_diagnostic_write_pipeline.sv"
script_require_file "$rtl_file"
script_require_file "$bench_file"

vvp_path="$output_dir/tb_diagnostic_write_pipeline.vvp"
if ! "$iverilog_bin" -g2012 -s TB_DIAGNOSTIC_WRITE_PIPELINE -o "$vvp_path" \
    "$rtl_file" "$bench_file" > "$output_dir/iverilog.stdout.log" \
    2> "$output_dir/iverilog.stderr.log"; then
    script_die 'iverilog failed; see iverilog.stderr.log'
fi
if ! "$vvp_bin" "$vvp_path" > "$output_dir/vvp.stdout.log" \
    2> "$output_dir/vvp.stderr.log"; then
    script_die 'vvp failed; see vvp.stderr.log'
fi
grep -Fq 'DIAGNOSTIC WRITE PIPELINE PASS:' "$output_dir/vvp.stdout.log" || \
    script_die 'diagnostic write pipeline bench did not report PASS'
cat "$output_dir/vvp.stdout.log"
