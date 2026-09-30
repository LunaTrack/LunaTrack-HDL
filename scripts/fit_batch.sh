#!/usr/bin/env bash

set -Eeuo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
workspace_dir=$(cd -- "$script_dir/.." && pwd)
source "$script_dir/lib/script_common.sh"

python_bin=$(script_resolve_program python "${PYTHON_BIN:-python}")
exec "$python_bin" "$script_dir/lib/fit_timing_batch.py" "$@"
