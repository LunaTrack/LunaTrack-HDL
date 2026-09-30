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
        --pio-path|-PioPath)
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

map_path="$workspace_dir/logic/af_map.tcl"
script_require_file "$map_path"
"$python_bin" - "$map_path" <<'PY'
import re
import sys
from pathlib import Path

path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")
anchor = re.compile(r"(?m)^    flatten -separator \|\r?\n(?=\r?\n#map_ffram:)")
replacement = (
    "    flatten -separator |\n"
    "    # RAM wrappers introduce processes after the earlier proc pass. Lower them\n"
    "    # before memory_map, otherwise the remaining context arrays are skipped.\n"
    "    yosys proc\n"
)
if anchor.search(text):
    text = anchor.sub(replacement, text, count=1)
elif not re.search(r"(?s)flatten -separator \|\s*(?:#[^\r\n]*\s*)*yosys proc\s*#map_ffram:", text):
    raise SystemExit("generated af_map.tcl has an unexpected RAM-wrapper mapping sequence")
path.write_text(text, encoding="utf-8", newline="")
PY

printf 'PREPARE LOGIC PASS\n'
