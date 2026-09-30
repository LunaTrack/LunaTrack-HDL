#!/usr/bin/env bash

set -Eeuo pipefail

source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/sim_common.sh"

if ! sim_parse_output_dir "$@"; then
    cat <<'USAGE'
Usage: test_med_predictor.sh [--output-dir DIR]
USAGE
    exit 0
fi

out_dir="$SIM_OUTPUT_DIR/med_predictor"
mkdir -p "$out_dir"

source_path="$SIM_WORKSPACE_DIR/logic/rtl/spatial_dpcm.sv"
module_path="$out_dir/med_predictor.snapshot.sv"
flat_path="$out_dir/tb_med_predictor.flat.v"
raw_path="$out_dir/tb_med_predictor.sv2v.raw.v"
stderr_path="$out_dir/sv2v.stderr.log"
vvp_path="$out_dir/tb_med_predictor.vvp"

sv2v_bin=$(sim_resolve_program sv2v "${SV2V_BIN:-$SIM_WORKSPACE_DIR/tools/sv2v.exe}")
iverilog_bin=$(sim_resolve_program iverilog "${IVERILOG_BIN:-iverilog}")
vvp_bin=$(sim_resolve_program vvp "${VVP_BIN:-vvp}")

sim_extract_module "$source_path" MED_PREDICTOR "$module_path"

sim_log 'sv2v MED predictor'
if ! "$sv2v_bin" --exclude=SeverityTask --top=TB_MED_PREDICTOR \
    "$SIM_WORKSPACE_DIR/logic/rtl/common.sv" \
    "$module_path" \
    "$SIM_WORKSPACE_DIR/logic/sim/tb_med_predictor.sv" \
    > "$raw_path" 2> "$stderr_path"; then
    sim_die "sv2v failed; see $stderr_path"
fi
sim_prepend_timescale "$raw_path" "$flat_path"

sim_log 'iverilog MED predictor'
"$iverilog_bin" -g2012 -s TB_MED_PREDICTOR -o "$vvp_path" "$flat_path"

sim_log 'vvp MED predictor'
"$vvp_bin" "$vvp_path"
