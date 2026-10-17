#!/usr/bin/env bash
set -Eeuo pipefail

source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/script_common.sh"
output_args=()
while (($#)); do
    case "$1" in
        -o|--output-dir)
            (($# >= 2)) || { script_die "$1 requires a directory"; exit 1; }
            output_args+=("$1" "$2"); shift 2 ;;
        -h|--help)
            printf 'Usage: test_four_state.sh [--output-dir DIR]\n'
            exit 0 ;;
        *) script_die "unknown argument: $1"; exit 1 ;;
    esac
done
script_parse_output_dir "${output_args[@]}"
out_dir="$SIM_OUTPUT_DIR/four_state"
mkdir -p "$out_dir"
sv2v_bin=$(script_resolve_program sv2v "${SV2V_BIN:-$SCRIPT_WORKSPACE_DIR/tools/sv2v.exe}")
iverilog_bin=$(script_resolve_program iverilog "${IVERILOG_BIN:-iverilog}")
vvp_bin=$(script_resolve_program vvp "${VVP_BIN:-vvp}")
raw="$out_dir/tb_four_state.raw.v"
flat="$out_dir/tb_four_state.flat.v"
executable="$out_dir/tb_four_state.vvp"
# Vendor-derived RAM reference: only the module name changes, so it cannot
# collide with the simulation RAM wrapper. The tracked source is untouched.
reference="$out_dir/alta_ram9k_reference.sv"
awk '{ sub(/^module alta_ram9k #/, "module alta_ram9k_reference #"); print }' \
    "$SCRIPT_WORKSPACE_DIR/logic/sim/alta_ram9k_icarus.sv" > "$reference"
rm -f -- "$raw" "$flat" "$executable"
script_log 'sv2v focused four-state suite and independent RAM reference'
if ! "$sv2v_bin" --exclude=SeverityTask -DRAM_REFERENCE --top=TB_FOUR_STATE \
    "$SCRIPT_WORKSPACE_DIR/logic/rtl/common.sv" \
    "$SCRIPT_WORKSPACE_DIR/logic/rtl/lifecycle.sv" \
    "$SCRIPT_WORKSPACE_DIR/logic/sim/verilator/alta_ram9k_verilator.sv" \
    "$reference" "$SCRIPT_WORKSPACE_DIR/logic/sim/verilator/ram_wrapper.sv" \
    "$SCRIPT_WORKSPACE_DIR/logic/rtl/sdp8x1024.sv" \
    "$SCRIPT_WORKSPACE_DIR/logic/rtl/dvp.sv" \
    "$SCRIPT_WORKSPACE_DIR/logic/rtl/spatial_dpcm.sv" \
    "$SCRIPT_WORKSPACE_DIR/logic/rtl/rice.sv" \
    "$SCRIPT_WORKSPACE_DIR/logic/rtl/bitpacker.sv" \
    "$SCRIPT_WORKSPACE_DIR/logic/rtl/ahb.sv" \
    "$SCRIPT_WORKSPACE_DIR/logic/rtl/packer16_32.sv" \
    "$SCRIPT_WORKSPACE_DIR/logic/rtl/main.sv" \
    "$SCRIPT_WORKSPACE_DIR/logic/sim/tb_four_state.sv" \
    > "$raw" 2> "$out_dir/sv2v.stderr.log"; then
    script_die "sv2v failed; see $out_dir/sv2v.stderr.log"
    exit 1
fi
script_prepend_timescale "$raw" "$flat"
"$iverilog_bin" -g2012 -s TB_FOUR_STATE -o "$executable" "$flat"
script_log 'Icarus MED X, DVP startup, MAIN Z and RAM reference'
"$vvp_bin" "$executable"
