#!/usr/bin/env bash

set -Eeuo pipefail

SIM_SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
SIM_WORKSPACE_DIR=$(cd -- "$SIM_SCRIPT_DIR/.." && pwd)

sim_die() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

sim_log() {
    printf '[sim] %s\n' "$*"
}

sim_resolve_program() {
    local label=$1
    local candidate=$2

    if [[ "$candidate" == */* || "$candidate" == *\\* ]]; then
        [[ -f "$candidate" ]] || sim_die "$label was not found: $candidate"
        printf '%s\n' "$candidate"
        return 0
    fi

    command -v "$candidate" 2>/dev/null ||
        sim_die "$label was not found on PATH: $candidate"
}

sim_parse_output_dir() {
    SIM_OUTPUT_DIR=${SIM_OUTPUT_DIR:-"$SIM_WORKSPACE_DIR/logic/build/sim"}

    while (($# > 0)); do
        case "$1" in
            -o|--output-dir)
                (($# >= 2)) || sim_die "$1 requires a directory"
                SIM_OUTPUT_DIR=$2
                shift 2
                ;;
            --)
                shift
                break
                ;;
            -h|--help)
                return 2
                ;;
            *)
                sim_die "unknown argument: $1"
                ;;
        esac
    done

    mkdir -p "$SIM_OUTPUT_DIR"
    export SIM_OUTPUT_DIR
}

sim_extract_module() {
    local source=$1
    local module=$2
    local destination=$3

    awk -v module="$module" '
        $0 ~ "^module[[:space:]]+" module "\\(" { found=1 }
        found { print }
        found && $0 ~ "^endmodule([[:space:]]|$)" { exit }
    ' "$source" > "$destination"

    [[ -s "$destination" ]] ||
        sim_die "$module was not found in $source"
}

sim_prepend_timescale() {
    local source=$1
    local destination=$2
    {
        printf '%s\n' '`timescale 1ns/1ps'
        cat "$source"
    } > "$destination"
}
