#!/usr/bin/env bash

set -Eeuo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
workspace_dir=$(cd -- "$script_dir/.." && pwd)
source "$script_dir/lib/script_common.sh"

pio_arg=''

usage() {
    cat <<'USAGE'
Usage: prepare_logic.sh [--pio-path PATH]

Run PlatformIO Prepare LOGIC, then apply the project-owned cleanup for the
vendor-generated optional bus_clock interface and af_map.tcl process lowering.
USAGE
}

while (($# > 0)); do
    case "$1" in
        --pio-path)
            (($# >= 2)) || { usage >&2; exit 2; }
            pio_arg=$2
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

pio_bin=$(script_resolve_external_tool "$pio_arg" PLATFORMIO_PIO 'PlatformIO pio' pio.exe pio)
python_bin=$(script_resolve_program python "${PYTHON_BIN:-python}")

script_log 'PlatformIO Prepare LOGIC'
"$pio_bin" run -e debug -t prelogic --project-dir "$workspace_dir"

for generated in "$workspace_dir/logic/board.v" "$workspace_dir/logic/facial_v2.v"; do
    script_require_file "$generated"
    temp_path=$(mktemp "${generated}.XXXXXX")
    if ! grep -Ev 'bus_clock|bus_clk' "$generated" > "$temp_path"; then
        : > "$temp_path"
    fi
    mv -f "$temp_path" "$generated"
done

# PlatformIO refreshes the generated facial_v2 template and leaves the wrapper
# file in place. prepare_logic_wrapper.py rebuilds facial_v2.v from that
# regenerated template (minus bus_clock lines) and installs the project-owned
# MAIN body from logic/facial_v2_body.vh.
"$python_bin" "$script_dir/lib/prepare_logic_wrapper.py" \
    "$workspace_dir/logic/facial_v2.v"

map_path="$workspace_dir/logic/af_map.tcl"
script_require_file "$map_path"
"$python_bin" "$script_dir/lib/prepare_logic_map.py" "$map_path"

printf 'PREPARE LOGIC PASS\n'
