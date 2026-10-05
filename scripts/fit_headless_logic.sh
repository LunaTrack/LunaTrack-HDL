#!/usr/bin/env bash

set -Eeuo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
if [[ -f "$script_dir/lib/script_common.sh" ]]; then
    workspace_dir=$(cd -- "$script_dir/.." && pwd)
else
    workspace_dir=$(cd -- "$script_dir/../../../.." && pwd)
fi
source "$workspace_dir/scripts/lib/script_common.sh"

seed=777
retry=1
map_arg=''
output_arg=''
agm_arg=''

usage() {
    cat <<'USAGE'
Usage: fit_headless_logic.sh [--seed N] [--retry N] [--map-dir DIR]
                            [--output-dir DIR] [--agm-tool PATH]

Run an isolated explicit-seed AGM fit from a headless mapping directory.
USAGE
}

while (($# > 0)); do
    case "$1" in
        --seed|-Seed)
            (($# >= 2)) || { usage >&2; exit 2; }
            seed=$2
            shift 2
            ;;
        --retry|-Retry)
            (($# >= 2)) || { usage >&2; exit 2; }
            retry=$2
            shift 2
            ;;
        --map-dir|-MapDirectory)
            (($# >= 2)) || { usage >&2; exit 2; }
            map_arg=$2
            shift 2
            ;;
        --output-dir|-OutputDirectory)
            (($# >= 2)) || { usage >&2; exit 2; }
            output_arg=$2
            shift 2
            ;;
        --agm-tool|-AgmToolPath)
            (($# >= 2)) || { usage >&2; exit 2; }
            agm_arg=$2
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

[[ "$seed" =~ ^[0-9]+$ ]] || script_die '--seed must be a non-negative integer'
[[ "$retry" =~ ^[0-9]+$ ]] && ((retry <= 100)) || script_die '--retry must be an integer from 0 to 100'

map_dir=${map_arg:-$workspace_dir/logic/build/headless_test}
map_dir=$(cd -- "$map_dir" && pwd)
fit_dir=${output_arg:-$workspace_dir/logic/build/headless_test_fit}
mkdir -p "$fit_dir/build"
fit_dir=$(cd -- "$fit_dir" && pwd)
python_bin=$(script_resolve_program python "${PYTHON_BIN:-python}")
"$python_bin" - "$workspace_dir" "$fit_dir" <<'PY'
import sys
from pathlib import Path

workspace, directory = map(lambda value: Path(value).resolve(), sys.argv[1:])
build = workspace / "logic/build"
if directory == build or not directory.is_relative_to(build):
    raise SystemExit("headless fit output must be below logic/build")
# Remove only known generated results, so a failed fit cannot qualify an old
# binary or timing report left in the same output directory.
for name in ("board.bin", "board_batch.bin", "board.inc", "board_routed.v",
             "alta_db/fmax.rpt", "alta_db/setup_summary.rpt",
             "alta_db/hold_summary.rpt", "alta_logs/run.log", "console.log",
             "summary.json"):
    path = directory / name
    if path.is_file():
        path.unlink()
PY
agm_tool=$(script_resolve_external_tool "$agm_arg" AGM_TOOL_PATH 'AGM af_cmd' af_cmd.bat af_cmd)

script_require_file "$map_dir/build/gen.v"

# Wrapper and mapped artifacts must come from the same isolated headless map.
map_inputs=(board.v facial_v2.v board.vqm board.proj board.sdc board.vex
            board.asf board.pre.asf board.post.asf)
for name in "${map_inputs[@]}"; do
    source="$map_dir/$name"
    script_require_file "$source"
    cp -f "$source" "$fit_dir/$name"
done
for name in af_ip.tcl af_run.tcl; do
    source="$workspace_dir/logic/$name"
    script_require_file "$source"
    cp -f "$source" "$fit_dir/$name"
done
cp -f "$map_dir/build/gen.v" "$fit_dir/build/gen.v"

python_bin=$(script_resolve_program python "${PYTHON_BIN:-python}")
fit_config="$fit_dir/fit_config.json"
"$python_bin" - "$fit_config" "$map_dir" "$fit_dir" "$seed" "$retry" <<'PY'
import json
import sys
from pathlib import Path

path, mapping, output, seed, retry = sys.argv[1:]
Path(path).write_text(json.dumps({
    "seed": int(seed),
    "retry": int(retry),
    "map_directory": mapping,
    "output_directory": output,
    "production_board_bin_untouched": True,
    "no_production_binary_promotion": True,
}, indent=2) + "\n", encoding="utf-8")
PY

result_dir_agm=$(script_windows_path "$fit_dir")
result_dir_agm=${result_dir_agm//\\//}
pushd "$fit_dir" >/dev/null
trap 'popd >/dev/null' EXIT
script_log "AGM isolated headless fit seed=$seed retry=$retry"
if ! script_run_agm "$agm_tool" -B --batch --mode NATIVE \
    -X "set SEED $seed" \
    -X "set RESULT_DIR $result_dir_agm" \
    -X 'set QUARTUS_SDC true' \
    --retry "$retry" \
    -X 'set FITTING timing_more' \
    -X 'set EFFORT highest' \
    -X 'set HOLDX aggressive' \
    -X 'set SKEW boosted' \
    -X 'set SKOPE all' \
    -X 'set TUNING sharpest' \
    > fit.stdout.log 2> fit.stderr.log; then
    script_die 'headless AGM fit failed; see fit.stderr.log'
fi
printf 'HEADLESS FIT COMPLETE: %s\n' "$fit_dir"
