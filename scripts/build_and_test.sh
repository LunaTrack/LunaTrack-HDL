#!/usr/bin/env bash

set -Eeuo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
workspace_dir=$(cd -- "$script_dir/.." && pwd)

usage() {
    cat <<'USAGE'
Usage: build_and_test.sh [fit_batch.sh options]

Run Prepare LOGIC, the current regression, mapping, and the timing batch. Any
arguments are passed to fit_batch.sh after its generated regression log.
USAGE
}

if [[ "${1:-}" == '--help' || "${1:-}" == '-h' ]]; then
    usage
    exit 0
fi

regression_log="$workspace_dir/logic/build/build_regression.log"
mkdir -p "$(dirname -- "$regression_log")"

"$script_dir/prepare_logic.sh"

if ! "$script_dir/regression.sh" 2>&1 | tee "$regression_log"; then
    printf 'ERROR: regression failed; see %s\n' "$regression_log" >&2
    exit 1
fi

"$script_dir/map_logic.sh"
"$script_dir/fit_batch.sh" --regression-log "$regression_log" "$@"
