#!/usr/bin/env bash

set -Eeuo pipefail

source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/sim_common.sh"

if ! sim_parse_output_dir "$@"; then
    cat <<'USAGE'
Usage: test_entropy_pipeline.sh [--output-dir DIR]
USAGE
    exit 0
fi

out_dir="$SIM_OUTPUT_DIR/entropy3"
mkdir -p "$out_dir"

fixture_dir="$out_dir/fixtures"
flat_path="$out_dir/tb_entropy3.flat.v"
raw_path="$out_dir/tb_entropy3.sv2v.raw.v"
stderr_path="$out_dir/sv2v.stderr.log"
vvp_path="$out_dir/tb_entropy3.vvp"

sv2v_bin=$(sim_resolve_program sv2v "${SV2V_BIN:-$SIM_WORKSPACE_DIR/tools/sv2v.exe}")
iverilog_bin=$(sim_resolve_program iverilog "${IVERILOG_BIN:-iverilog}")
vvp_bin=$(sim_resolve_program vvp "${VVP_BIN:-vvp}")
python_bin=$(sim_resolve_program python "${PYTHON_BIN:-python}")

sim_log 'export entropy fixtures'
"$python_bin" "$SIM_WORKSPACE_DIR/logic/sim/export_entropy_fixtures.py" \
    "$SIM_WORKSPACE_DIR" "$fixture_dir"

sim_log 'sv2v entropy pipeline'
if ! "$sv2v_bin" --exclude=SeverityTask -DENTROPY3_SIM_CHECKS \
    --top=TB_ENTROPY3_PIPELINE \
    "$SIM_WORKSPACE_DIR/logic/rtl/common.sv" \
    "$SIM_WORKSPACE_DIR/logic/sim/alta_ram9k_icarus.sv" \
    "$SIM_WORKSPACE_DIR/logic/rtl/rice.sv" \
    "$SIM_WORKSPACE_DIR/logic/rtl/bitpacker.sv" \
    "$SIM_WORKSPACE_DIR/logic/sim/tb_entropy3_pipeline.sv" \
    > "$raw_path" 2> "$stderr_path"; then
    sim_die "sv2v failed; see $stderr_path"
fi
sim_prepend_timescale "$raw_path" "$flat_path"

sim_log 'iverilog entropy pipeline'
"$iverilog_bin" -g2012 -s TB_ENTROPY3_PIPELINE -o "$vvp_path" "$flat_path"

sim_log 'vvp entropy pipeline'
"$vvp_bin" "$vvp_path" "+FIXTURE_DIR=$fixture_dir"
