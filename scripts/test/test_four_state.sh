#!/usr/bin/env bash
set -Eeuo pipefail

source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/sim_common.sh"
sdk_model=${AGRV_ALTA_SIM_MODEL:-}
output_args=()
while (($#)); do
    case "$1" in
        --alta-sim-model-path)
            (($# >= 2)) || sim_die "$1 requires a path"
            sdk_model=$2; shift 2 ;;
        -o|--output-dir)
            (($# >= 2)) || sim_die "$1 requires a directory"
            output_args+=("$1" "$2"); shift 2 ;;
        -h|--help)
            printf 'Usage: test_four_state.sh [--output-dir DIR] [--alta-sim-model-path SDK/alta_sim.v]\n'
            printf 'AGRV_ALTA_SIM_MODEL also selects an original SDK RAM comparison.\n'
            exit 0 ;;
        *) sim_die "unknown argument: $1" ;;
    esac
done
sim_parse_output_dir "${output_args[@]}"
out_dir="$SIM_OUTPUT_DIR/four_state"
mkdir -p "$out_dir"
sv2v_bin=$(sim_resolve_program sv2v "${SV2V_BIN:-$SIM_WORKSPACE_DIR/tools/sv2v.exe}")
iverilog_bin=$(sim_resolve_program iverilog "${IVERILOG_BIN:-iverilog}")
vvp_bin=$(sim_resolve_program vvp "${VVP_BIN:-vvp}")
raw="$out_dir/tb_four_state.raw.v"
flat="$out_dir/tb_four_state.flat.v"
executable="$out_dir/tb_four_state.vvp"
reference="$out_dir/alta_ram9k_reference.sv"
definitions=(-DRAM_REFERENCE)
reference_sources=("$reference")
compile_extra=()
# Mechanical rename in an ignored snapshot keeps the tracked reference intact.
if [[ -n "$sdk_model" ]]; then
    [[ -f "$sdk_model" ]] || sim_die "SDK model not found: $sdk_model"
    # Keep the exact SDK primitive bodies and delays, excluding unrelated ADC
    # and MCU models. Only alta_ram9k is renamed to avoid a module collision.
    awk '
        BEGIN { print "`timescale 1ns/10ps" }
        /^module / {
            name=$2; sub(/[ (#].*/, "", name)
            keep=(name ~ /^alta_(ram9k|bram9k|bram_pulse_generator|clkenctrl|clkenctrl_rst|srff|dff|dff_stall)$/)
            if (keep) found[name]=1
        }
        keep { sub(/^module alta_ram9k #/, "module alta_ram9k_reference #"); print }
        /^endmodule/ { keep=0 }
        END { if (length(found) != 8) exit 1 }
    ' "$sdk_model" > "$reference" || sim_die 'SDK RAM dependency boundary changed'
    definitions+=(-DRAM_SDK_REFERENCE)
    reference_sources=()
    compile_extra=(-DALTA_SIM "$reference")
    sim_log "original SDK RAM reference: $sdk_model"
else
    awk '{ sub(/^module alta_ram9k #/, "module alta_ram9k_reference #"); print }' \
        "$SIM_WORKSPACE_DIR/logic/sim/alta_ram9k_icarus.sv" > "$reference"
fi
rm -f -- "$raw" "$flat" "$executable"
sim_log 'sv2v focused four-state suite and independent RAM reference'
if ! "$sv2v_bin" --exclude=SeverityTask "${definitions[@]}" --top=TB_FOUR_STATE \
    "$SIM_WORKSPACE_DIR/logic/rtl/common.sv" \
    "$SIM_WORKSPACE_DIR/logic/rtl/capture_lifecycle.sv" \
    "$SIM_WORKSPACE_DIR/logic/sim/verilator/alta_ram9k_verilator.sv" \
    "${reference_sources[@]}" "$SIM_WORKSPACE_DIR/logic/sim/verilator/ram_wrapper.sv" \
    "$SIM_WORKSPACE_DIR/logic/rtl/sdp8x1024.sv" \
    "$SIM_WORKSPACE_DIR/logic/rtl/dvp.sv" \
    "$SIM_WORKSPACE_DIR/logic/rtl/spatial_dpcm.sv" \
    "$SIM_WORKSPACE_DIR/logic/rtl/rice.sv" \
    "$SIM_WORKSPACE_DIR/logic/rtl/bitpacker.sv" \
    "$SIM_WORKSPACE_DIR/logic/rtl/ahb_mem32_pipeline.sv" \
    "$SIM_WORKSPACE_DIR/logic/rtl/main.sv" \
    "$SIM_WORKSPACE_DIR/logic/sim/tb_four_state.sv" \
    > "$raw" 2> "$out_dir/sv2v.stderr.log"; then
    sim_die "sv2v failed; see $out_dir/sv2v.stderr.log"
fi
sim_prepend_timescale "$raw" "$flat"
"$iverilog_bin" -g2012 -s TB_FOUR_STATE -o "$executable" "${compile_extra[@]}" "$flat"
sim_log 'Icarus MED X, DVP startup, MAIN Z and RAM reference'
"$vvp_bin" "$executable"
