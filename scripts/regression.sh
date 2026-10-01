#!/usr/bin/env bash
set -Eeuo pipefail

source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib/sim_common.sh"
python_bin=$(sim_resolve_program python "${PYTHON_BIN:-python}")
arguments=("$@")
has_clock=0
has_output=0
for argument in "$@"; do
    case "$argument" in
        --main-clock-mhz|--main-clock-mhz=*|-MainClockMHz) has_clock=1 ;;
        --output-dir|--output-dir=*|-OutputDir|-o) has_output=1 ;;
    esac
done
if [[ "$has_clock" == 0 && -n "${MAIN_CLOCK_MHZ:-}" ]]; then
    arguments+=(--main-clock-mhz "$MAIN_CLOCK_MHZ")
fi
if [[ "$has_output" == 0 && -n "${SIM_OUTPUT_DIR:-}" ]]; then
    arguments+=(--output-dir "$SIM_OUTPUT_DIR")
fi
if [[ "${SKIP_AG32_COMPAT:-0}" == 1 ]]; then
    arguments+=(--skip-ag32)
fi
exec "$python_bin" "$SIM_SCRIPT_DIR/lib/verilator_runner.py" "${arguments[@]}"
