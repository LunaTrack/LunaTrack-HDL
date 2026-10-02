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
pio_arg=''
sv2v_arg=''

usage() {
    cat <<'USAGE'
Usage: prepare_headless_logic.sh [--output-dir DIR] [--pio-path PATH]
                                [--sv2v-path PATH]

Prepare the production wrapper, then flatten the isolated headless wrapper.
USAGE
}

while (($# > 0)); do
    case "$1" in
        --output-dir|-OutputDir)
            (($# >= 2)) || { usage >&2; exit 2; }
            output_arg=$2
            shift 2
            ;;
        --pio-path|-PioPath)
            (($# >= 2)) || { usage >&2; exit 2; }
            pio_arg=$2
            shift 2
            ;;
        --sv2v-path|-Sv2vPath)
            (($# >= 2)) || { usage >&2; exit 2; }
            sv2v_arg=$2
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

output_dir=${output_arg:-$workspace_dir/logic/build/headless_test}
mkdir -p "$output_dir/build" "$output_dir/alta_logs"
output_dir=$(cd -- "$output_dir" && pwd)

prepare_args=()
[[ -n "$pio_arg" ]] && prepare_args+=(--pio-path "$pio_arg")
script_log 'production logic preparation'
"$workspace_dir/scripts/prepare_logic.sh" "${prepare_args[@]}"

logic_dir="$workspace_dir/logic"
test_rtl_dir="$logic_dir/test/rtl"
test_wrapper="$logic_dir/test/facial_v2.v"
for file in board.v board.proj board.sdc board.vex board.asf board.pre.asf board.post.asf board.pre_map.asf board.post_map.asf; do
    script_require_file "$logic_dir/$file"
    cp -f "$logic_dir/$file" "$output_dir/$file"
done
script_require_file "$test_wrapper"
cp -f "$test_wrapper" "$output_dir/facial_v2.v"

sv2v_bin=$(script_resolve_program sv2v "${sv2v_arg:-${SV2V_BIN:-$workspace_dir/tools/sv2v.exe}}")
rtl_dir="$workspace_dir/logic/rtl"
sources=(
    "$rtl_dir/common.sv"
    "$rtl_dir/capture_lifecycle.sv"
    "$rtl_dir/ahb_mem32_pipeline.sv"
    "$test_rtl_dir/xclk_period_monitor.sv"
    "$test_rtl_dir/mem_ahb_diagnostic_slave.sv"
    "$test_rtl_dir/lfsr_test_producer.sv"
    "$test_rtl_dir/headless_main.sv"
    "$test_wrapper"
)
for source in "${sources[@]}"; do
    script_require_file "$source"
done

script_log 'sv2v isolated headless wrapper'
if ! "$sv2v_bin" --top=facial_v2 "${sources[@]}" \
    > "$output_dir/build/gen.v" \
    2> "$output_dir/alta_logs/sv2v.stderr.log"; then
    script_die 'sv2v failed for headless logic; see alta_logs/sv2v.stderr.log'
fi
[[ -s "$output_dir/build/gen.v" ]] || script_die 'headless sv2v produced no RTL'

printf 'HEADLESS RTL PREPARED: %s\n' "$output_dir"
