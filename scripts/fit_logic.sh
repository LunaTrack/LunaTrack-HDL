#!/usr/bin/env bash

set -Eeuo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
workspace_dir=$(cd -- "$script_dir/.." && pwd)
source "$script_dir/lib/script_common.sh"

seed=''
result_tag=''
retry=3
agm_tool_arg=''

usage() {
    cat <<'USAGE'
Usage: fit_logic.sh --seed N [--result-tag TAG] [--retry N] [--agm-tool PATH]

Run one isolated AGM fit under logic/build/seed_N[_TAG]. TAG may contain
letters, digits, underscores, and hyphens. The former affinity wrappers are
intentionally not part of this interface; fit results are stochastic even
with a fixed seed.
USAGE
}

while (($# > 0)); do
    case "$1" in
        --seed|-Seed)
            (($# >= 2)) || { usage >&2; exit 2; }
            seed=$2
            shift 2
            ;;
        --result-tag|-ResultTag)
            (($# >= 2)) || { usage >&2; exit 2; }
            result_tag=$2
            shift 2
            ;;
        --retry|-Retry)
            (($# >= 2)) || { usage >&2; exit 2; }
            retry=$2
            shift 2
            ;;
        --agm-tool|-AgmToolPath)
            (($# >= 2)) || { usage >&2; exit 2; }
            agm_tool_arg=$2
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

[[ "$seed" =~ ^[0-9]+$ ]] || { usage >&2; script_die '--seed is required and must be a non-negative integer'; }
[[ "$retry" =~ ^[0-9]+$ ]] && ((retry <= 100)) || script_die '--retry must be an integer from 0 to 100'
[[ -z "$result_tag" || "$result_tag" =~ ^[A-Za-z0-9_-]+$ ]] || script_die 'invalid --result-tag'

result_name="seed_${seed}"
[[ -z "$result_tag" ]] || result_name="${result_name}_${result_tag}"
result_dir="$workspace_dir/logic/build/$result_name"
result_dir_agm=$(script_windows_path "$result_dir")
result_dir_agm=${result_dir_agm//\\//}
agm_tool=$(script_resolve_external_tool "$agm_tool_arg" AGM_TOOL_PATH 'AGM af_cmd' af_cmd.bat af_cmd)

pushd "$workspace_dir/logic" >/dev/null
trap 'popd >/dev/null' EXIT
script_log "AGM isolated fit seed=$seed result=$result_name retry=$retry"
script_run_agm "$agm_tool" -B --batch --mode NATIVE \
    -X "set SEED $seed" \
    -X "set RESULT_DIR $result_dir_agm" \
    -X 'set QUARTUS_SDC true' \
    --retry "$retry" \
    -X 'set FITTING timing_more' \
    -X 'set EFFORT highest' \
    -X 'set HOLDX aggressive' \
    -X 'set SKEW boosted' \
    -X 'set SKOPE all' \
    -X 'set TUNING sharpest'
