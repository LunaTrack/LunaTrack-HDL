#!/usr/bin/env bash

set -Eeuo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
scripts_dir=$(cd -- "$script_dir/.." && pwd)
workspace_dir=$(cd -- "$scripts_dir/.." && pwd)
source "$scripts_dir/lib/script_common.sh"

model_arg=''
output_dir=''

usage() {
    cat <<'USAGE'
Usage: test_ag32_ahb.sh [--alta-rv32-model-path PATH] [--output-dir DIR]

Validate the grouped AHB writer against the AG32 SDK alta_rv32_top model.
AGRV_RV32_MODEL may provide the model path when the default SDK locations are
not used.
USAGE
}

while (($# > 0)); do
    case "$1" in
        --alta-rv32-model-path|-AltaRv32ModelPath)
            (($# >= 2)) || { usage >&2; exit 2; }
            model_arg=$2
            shift 2
            ;;
        --output-dir|-OutputDir)
            (($# >= 2)) || { usage >&2; exit 2; }
            output_dir=$2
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

if [[ -z "$model_arg" ]]; then
    if [[ -n "${AGRV_RV32_MODEL:-}" ]]; then
        model_arg=$AGRV_RV32_MODEL
    else
        for candidate in \
            "$HOME/Desktop/AGM_MCU/pio/AgRV_pio/packages/tool-agrv_logic/etc/arch/rodinia/alta_rv32_top.v" \
            "$HOME/.platformio/packages/tool-agrv_logic/etc/arch/rodinia/alta_rv32_top.v"; do
            if [[ -f "$candidate" ]]; then
                model_arg=$candidate
                break
            fi
        done
    fi
fi
[[ -n "$model_arg" ]] || script_die 'alta_rv32_top.v was not found; pass --alta-rv32-model-path or set AGRV_RV32_MODEL'
model_path=$(script_unix_path "$model_arg")
script_require_file "$model_path"

if [[ -z "$output_dir" ]]; then
    output_dir="$workspace_dir/logic/build/sim/ag32_ahb"
else
    output_dir=$(cd -- "$(dirname -- "$output_dir")" && pwd)/$(basename -- "$output_dir")
fi
mkdir -p "$output_dir"

sv2v_bin=$(script_resolve_program sv2v "${SV2V_BIN:-$workspace_dir/tools/sv2v.exe}")
iverilog_bin=$(script_resolve_program iverilog "${IVERILOG_BIN:-iverilog}")
vvp_bin=$(script_resolve_program vvp "${VVP_BIN:-vvp}")
flat_path="$output_dir/tb_ahb_pipeline_ag32.flat.v"
raw_path="$output_dir/tb_ahb_pipeline_ag32.sv2v.raw.v"
stderr_path="$output_dir/tb_ahb_pipeline_ag32.sv2v.stderr.log"
vvp_path="$output_dir/tb_ahb_pipeline_ag32.vvp"
snapshot_path="$output_dir/alta_rv32_top_ahb_slave.sv"
rm -f "$flat_path" "$raw_path" "$stderr_path" "$vvp_path"

grep -Fq 'semaphore mem_ahb_sem = new(1);' "$model_path" ||
    script_die "unsupported host-task boundary was not found in $model_path"

awk '
    index($0, "semaphore mem_ahb_sem = new(1);") { found=1; exit }
    { print }
' "$model_path" > "$snapshot_path"
printf 'endmodule\n' >> "$snapshot_path"

script_log "sv2v AG32 AHB model: $model_path"
if ! "$sv2v_bin" --exclude=SeverityTask -DPIPELINE3_SIM_CHECKS \
    --top=TB_AHB_PIPELINE_AG32 \
    "$workspace_dir/logic/rtl/common.sv" \
    "$workspace_dir/logic/sim/alta_ram9k_icarus.sv" \
    "$workspace_dir/logic/rtl/ahb_mem32_pipeline.sv" \
    "$snapshot_path" \
    "$workspace_dir/logic/sim/tb_ahb_pipeline_ag32.sv" \
    > "$raw_path" 2> "$stderr_path"; then
    script_die "sv2v failed for the AG32 AHB model; see $stderr_path"
fi
{
    printf '%s\n' '`timescale 1ns/1ps'
    cat "$raw_path"
} > "$flat_path"

script_log 'iverilog AG32 AHB model'
"$iverilog_bin" -g2012 -s TB_AHB_PIPELINE_AG32 -o "$vvp_path" "$flat_path"
script_log 'vvp AG32 AHB model'
"$vvp_bin" "$vvp_path"
printf 'AG32 AHB MODEL PASS\n'
