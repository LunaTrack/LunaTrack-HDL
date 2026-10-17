#!/usr/bin/env bash

# Shared helpers for the MSYS2 shell entry points.  This file intentionally
# contains no project-specific test logic; it only handles paths, diagnostics,
# and Windows-native tool invocation.

if [[ -n "${FACIAL_SCRIPT_COMMON_LOADED:-}" ]]; then
    return 0
fi
FACIAL_SCRIPT_COMMON_LOADED=1

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
SCRIPT_WORKSPACE_DIR=$(cd -- "$SCRIPT_DIR/.." && pwd)

script_die() {
    printf 'ERROR: %s\n' "$*" >&2
    return 1
}

script_log() {
    printf '[script] %s\n' "$*"
}

script_unix_path() {
    local path=$1
    if [[ "$path" =~ ^[A-Za-z]:[\\/] ]]; then
        if command -v cygpath >/dev/null 2>&1; then
            cygpath -u "$path"
        else
            printf '%s\n' "$path"
        fi
    else
        printf '%s\n' "$path"
    fi
}

script_windows_path() {
    local path=$1
    if [[ "$path" =~ ^[A-Za-z]:[\\/] || "$path" =~ ^[A-Za-z]:$ ]]; then
        printf '%s\n' "${path//\\//}"
    elif [[ "$path" == /* ]] && command -v cygpath >/dev/null 2>&1; then
        cygpath -w "$path"
    else
        printf '%s\n' "$path"
    fi
}

script_resolve_program() {
    local label=$1
    local candidate=$2
    local normalized

    if [[ -n "$candidate" && ( "$candidate" == */* || "$candidate" == *\\* ) ]]; then
        normalized=$(script_unix_path "$candidate")
        [[ -f "$normalized" ]] || script_die "$label was not found: $candidate"
        printf '%s\n' "$normalized"
        return 0
    fi

    if [[ -n "$candidate" ]]; then
        local found=''
        if found=$(command -v "$candidate" 2>/dev/null); then
            printf '%s\n' "$found"
            return 0
        fi
    fi
    script_die "$label was not found on PATH: $candidate"
}

script_resolve_external_tool() {
    local explicit=$1
    local environment_name=$2
    local label=$3
    shift 3

    local candidate=$explicit
    local environment_value=''
    if [[ -n "$environment_name" ]]; then
        environment_value=${!environment_name:-}
    fi
    [[ -n "$candidate" ]] || candidate=$environment_value

    local name
    if [[ -z "$candidate" ]]; then
        for name in "$@"; do
            if command -v "$name" >/dev/null 2>&1; then
                command -v "$name"
                return 0
            fi
        done
    fi

    if [[ -n "$candidate" && ( "$candidate" == */* || "$candidate" == *\\* ) ]]; then
        candidate=$(script_unix_path "$candidate")
        [[ -f "$candidate" ]] || script_die "$label was not found: $candidate"
        printf '%s\n' "$candidate"
        return 0
    fi

    if [[ -n "$candidate" ]] && command -v "$candidate" >/dev/null 2>&1; then
        command -v "$candidate"
        return 0
    fi

    script_die "$label was not found. Set ${environment_name:-the explicit path} or add one of [$*] to PATH."
}

script_run_agm() {
    local tool=$1
    shift
    local windows_tool
    windows_tool=$(script_windows_path "$tool")

    # af_cmd is normally a batch file.  Always use cmd/call for batch tools so
    # the same entry point works from MSYS2 and from a native Windows prompt.
    if [[ "$windows_tool" =~ \.(bat|cmd)$ ]]; then
        # /d and /c are cmd switches, not MSYS paths. Conversion otherwise
        # launches an interactive cmd which can exit successfully without
        # ever running the fit. Callers already convert file paths explicitly.
        MSYS2_ARG_CONV_EXCL='*' MSYS_NO_PATHCONV=1 \
            cmd.exe /d /c call "$windows_tool" "$@"
    else
        "$tool" "$@"
    fi
}

script_require_file() {
    local path=$1
    [[ -f "$path" ]] || script_die "required file was not found: $path"
}

script_sha256() {
    sha256sum "$1" | awk '{print toupper($1)}'
}

script_parse_output_dir() {
    SIM_OUTPUT_DIR=${SIM_OUTPUT_DIR:-"$SCRIPT_WORKSPACE_DIR/logic/build/sim"}

    while (($# > 0)); do
        case "$1" in
            -o|--output-dir)
                (($# >= 2)) || { script_die "$1 requires a directory"; return 1; }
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
                script_die "unknown argument: $1"
                return 1
                ;;
        esac
    done

    mkdir -p "$SIM_OUTPUT_DIR"
    export SIM_OUTPUT_DIR
}

script_prepend_timescale() {
    local source=$1
    local destination=$2
    {
        printf '%s\n' '`timescale 1ns/1ps'
        cat "$source"
    } > "$destination"
}
