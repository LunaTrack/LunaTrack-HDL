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
yosys_arg=''

usage() {
    cat <<'USAGE'
Usage: map_headless_logic.sh [--output-dir DIR] [--pio-path PATH]
                            [--sv2v-path PATH] [--yosys-path PATH]

Prepare and map the isolated headless wrapper. No fit is run here.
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
        --yosys-path|-YosysPath)
            (($# >= 2)) || { usage >&2; exit 2; }
            yosys_arg=$2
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
prepare_args=(--output-dir "$output_dir")
[[ -n "$pio_arg" ]] && prepare_args+=(--pio-path "$pio_arg")
[[ -n "$sv2v_arg" ]] && prepare_args+=(--sv2v-path "$sv2v_arg")
# Rebuild the flattened source every time; an existing gen.v is not evidence
# that it belongs to the current RTL or internal GPIO mapping.
"$script_dir/prepare_headless_logic.sh" "${prepare_args[@]}"

output_dir=$(cd -- "$output_dir" && pwd)
yosys_bin=$(script_resolve_external_tool "$yosys_arg" YOSYS_PATH 'Yosys' yosys.exe yosys)
python_bin=$(script_resolve_program python "${PYTHON_BIN:-python}")
sv2v_bin=$(script_resolve_program sv2v "${sv2v_arg:-${SV2V_BIN:-$workspace_dir/tools/sv2v.exe}}")
logic_dir="$workspace_dir/logic"
af_map_path=$(script_windows_path "$logic_dir/af_map.tcl")
af_map_path=${af_map_path//\\//}

cat > "$output_dir/build/map_current.tcl" <<EOF
set argv [list "@set RETIMING 100" "board.v" "build/gen.v"]
source {$af_map_path}
EOF

pushd "$output_dir" >/dev/null
trap 'popd >/dev/null' EXIT
script_log 'AGM/Yosys isolated headless mapping'
if ! "$yosys_bin" -TQd -v 1 -L alta_logs/map.log -p 'tcl build/map_current.tcl' \
    > alta_logs/yosys.stdout.log 2> alta_logs/yosys.stderr.log; then
    script_die 'headless mapping failed; see alta_logs/map.log'
fi
if grep -Eq 'multiple conflicting drivers|Driver-driver conflict' alta_logs/map.log; then
    script_die 'headless mapping found conflicting drivers; see alta_logs/map.log'
fi
if grep -Eq '^[[:space:]]+[0-9]+[[:space:]]+\$mem' alta_logs/map.log; then
    script_die 'mapping left unresolved memory cells; see alta_logs/map.log'
fi

map_sources=(
    "$logic_dir/rtl/common.sv"
    "$logic_dir/rtl/capture_lifecycle.sv"
    "$logic_dir/rtl/ahb_mem32_pipeline.sv"
    "$logic_dir/test/rtl/simple_config_slave.sv"
    "$logic_dir/test/rtl/simple_test_producer.sv"
    "$logic_dir/test/rtl/headless_main.sv"
    "$logic_dir/test/facial_v2.v"
)
for source in "${map_sources[@]}"; do
    script_require_file "$source"
done
head=$(git -C "$workspace_dir" rev-parse HEAD) || script_die 'cannot identify source revision'
sv2v_version=$($sv2v_bin --version 2>&1 || true)
yosys_version=$($yosys_bin -V 2>&1 || true)
if ! "$python_bin" "$workspace_dir/scripts/lib/mapping_manifest.py" \
    "$workspace_dir" "$output_dir" "$logic_dir/rtl" "$head" \
    "$script_dir/map_headless_logic.sh" "$sv2v_version" "$yosys_version" \
    "${map_sources[@]}"; then
    script_die 'headless mapping provenance could not be written'
fi
printf 'HEADLESS MAPPING PASS: %s\n' "$output_dir"
