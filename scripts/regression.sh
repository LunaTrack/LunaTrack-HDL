#!/usr/bin/env bash

set -Eeuo pipefail

source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib/sim_common.sh"

main_clocks=("${MAIN_CLOCK_MHZ:-160}")
skip_ag32=${SKIP_AG32_COMPAT:-0}
alta_model=''
out_dir=''

while (($# > 0)); do
    case "$1" in
        --main-clock-mhz|-MainClockMHz)
            (($# >= 2)) || { printf 'ERROR: %s requires a value\n' "$1" >&2; exit 2; }
            main_clocks+=("$2")
            shift 2
            ;;
        --alta-rv32-model-path|-AltaRv32ModelPath)
            (($# >= 2)) || { printf 'ERROR: %s requires a path\n' "$1" >&2; exit 2; }
            alta_model=$2
            shift 2
            ;;
        --output-dir|-OutputDir|-o)
            (($# >= 2)) || { printf 'ERROR: %s requires a directory\n' "$1" >&2; exit 2; }
            out_dir=$2
            shift 2
            ;;
        --help|-h)
            cat <<'USAGE'
Usage: regression.sh [--output-dir DIR]

Environment:
  MAIN_CLOCK_MHZ       SYSCLK used by the MAIN test (default: 160)
  SKIP_AG32_COMPAT     Set to 1 to omit the AG32 SDK model test

Options:
  --main-clock-mhz MHZ Repeat for more than one MAIN SYSCLK setting.
  --alta-rv32-model-path PATH  Use an explicit AG32 SDK model.
USAGE
            exit 0
            ;;
        *)
            printf 'ERROR: unknown argument: %s\n' "$1" >&2
            exit 2
            ;;
    esac
done

for main_clock_mhz in "${main_clocks[@]}"; do
    [[ "$main_clock_mhz" =~ ^[0-9]+$ ]] || sim_die 'MAIN clock must be an integer in MHz'
done

out_dir=${out_dir:-"$SIM_WORKSPACE_DIR/logic/build/sim"}
mkdir -p "$out_dir"
export SIM_OUTPUT_DIR="$out_dir"

sim_log 'MED predictor'
"$SIM_SCRIPT_DIR/test/test_med_predictor.sh" --output-dir "$out_dir"
sim_log 'DPCM quantizer'
"$SIM_SCRIPT_DIR/test/test_dpcm_quant.sh" --output-dir "$out_dir"
sim_log 'entropy pipeline'
"$SIM_SCRIPT_DIR/test/test_entropy_pipeline.sh" --output-dir "$out_dir"

sv2v_bin=$(sim_resolve_program sv2v "${SV2V_BIN:-$SIM_WORKSPACE_DIR/tools/sv2v.exe}")
iverilog_bin=$(sim_resolve_program iverilog "${IVERILOG_BIN:-iverilog}")
vvp_bin=$(sim_resolve_program vvp "${VVP_BIN:-vvp}")
python_bin=$(sim_resolve_program python "${PYTHON_BIN:-python}")

fixture_dir="$out_dir/pipeline3"
sim_log 'export shared codec fixtures'
"$python_bin" "$SIM_WORKSPACE_DIR/logic/sim/export_pipeline_fixtures.py" \
    "$SIM_WORKSPACE_DIR" "$fixture_dir"

ahb_dir="$out_dir/ahb_pipeline"
mkdir -p "$ahb_dir"
ahb_raw="$ahb_dir/tb_ahb_pipeline.sv2v.raw.v"
ahb_flat="$ahb_dir/tb_ahb_pipeline.flat.v"
ahb_stderr="$ahb_dir/sv2v.stderr.log"
ahb_vvp="$ahb_dir/tb_ahb_pipeline.vvp"

sim_log 'sv2v direct AHB pipeline'
if ! "$sv2v_bin" --exclude=SeverityTask -DPIPELINE3_SIM_CHECKS \
    --top=TB_AHB_PIPELINE \
    "$SIM_WORKSPACE_DIR/logic/rtl/common.sv" \
    "$SIM_WORKSPACE_DIR/logic/sim/alta_ram9k_icarus.sv" \
    "$SIM_WORKSPACE_DIR/logic/rtl/ahb_mem32_pipeline.sv" \
    "$SIM_WORKSPACE_DIR/logic/sim/tb_ahb_pipeline.sv" \
    > "$ahb_raw" 2> "$ahb_stderr"; then
    sim_die "sv2v failed; see $ahb_stderr"
fi
sim_prepend_timescale "$ahb_raw" "$ahb_flat"

sim_log 'iverilog direct AHB pipeline'
"$iverilog_bin" -g2012 -s TB_AHB_PIPELINE -o "$ahb_vvp" "$ahb_flat"
sim_log 'vvp direct AHB pipeline'
"$vvp_bin" "$ahb_vvp"

if [[ "$skip_ag32" == 1 ]]; then
    sim_log 'skip AG32 SDK model test'
else
    ag32_dir="$out_dir/ag32_ahb"
    mkdir -p "$ag32_dir"
    sim_log 'AG32 SDK model test'
    if [[ -n "$alta_model" ]]; then
        "$SIM_SCRIPT_DIR/test/test_ag32_ahb.sh" --output-dir "$ag32_dir" \
            --alta-rv32-model-path "$alta_model"
    else
        "$SIM_SCRIPT_DIR/test/test_ag32_ahb.sh" --output-dir "$ag32_dir"
    fi
fi

main_dir="$out_dir/main_pipeline"
mkdir -p "$main_dir"
main_raw="$main_dir/tb_main_pipeline.sv2v.raw.v"
main_flat="$main_dir/tb_main_pipeline.flat.v"
main_stderr="$main_dir/sv2v.stderr.log"

sim_log 'sv2v MAIN pipeline'
if ! "$sv2v_bin" --exclude=SeverityTask \
    -DPIPELINE3_SIM_CHECKS -DENTROPY3_SIM_CHECKS \
    --top=TB_MAIN_PIPELINE \
    "$SIM_WORKSPACE_DIR/logic/rtl/common.sv" \
    "$SIM_WORKSPACE_DIR/logic/sim/alta_ram9k_icarus.sv" \
    "$SIM_WORKSPACE_DIR/logic/rtl/sdp8x1024.sv" \
    "$SIM_WORKSPACE_DIR/logic/rtl/dvp.sv" \
    "$SIM_WORKSPACE_DIR/logic/rtl/spatial_dpcm.sv" \
    "$SIM_WORKSPACE_DIR/logic/rtl/rice.sv" \
    "$SIM_WORKSPACE_DIR/logic/rtl/bitpacker.sv" \
    "$SIM_WORKSPACE_DIR/logic/rtl/ahb_mem32_pipeline.sv" \
    "$SIM_WORKSPACE_DIR/logic/rtl/main.sv" \
    "$SIM_WORKSPACE_DIR/logic/sim/tb_main_pipeline.sv" \
    > "$main_raw" 2> "$main_stderr"; then
    sim_die "sv2v failed; see $main_stderr"
fi
sim_prepend_timescale "$main_raw" "$main_flat"

for main_clock_mhz in "${main_clocks[@]}"; do
    for aligned in 0 1 2; do
        vvp_path="$main_dir/tb_main_pipeline_${main_clock_mhz}_${aligned}.vvp"
        sim_log "iverilog MAIN aligned=$aligned SYSCLK=$main_clock_mhz"
        "$iverilog_bin" -g2012 -s TB_MAIN_PIPELINE \
            -P "TB_MAIN_PIPELINE.ALIGNED=$aligned" \
            -P "TB_MAIN_PIPELINE.SYSCLK_MHZ=$main_clock_mhz" \
            -o "$vvp_path" "$main_flat"
        sim_log "vvp MAIN aligned=$aligned SYSCLK=$main_clock_mhz"
        "$vvp_bin" "$vvp_path" "+FIXTURE_DIR=$fixture_dir"
    done
done

printf 'REGRESSION PASS: all active shared-pipeline gates completed.\n'
