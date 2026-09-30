#!/usr/bin/env bash

set -Eeuo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
source "$script_dir/lib/script_common.sh"

resolve_external_tool() {
    script_resolve_external_tool "$@"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    explicit=''
    environment_name=''
    display_name='external tool'
    commands=()
    while (($# > 0)); do
        case "$1" in
            --path)
                (($# >= 2)) || { printf 'ERROR: --path requires a value\n' >&2; exit 2; }
                explicit=$2
                shift 2
                ;;
            --environment)
                (($# >= 2)) || { printf 'ERROR: --environment requires a value\n' >&2; exit 2; }
                environment_name=$2
                shift 2
                ;;
            --display-name)
                (($# >= 2)) || { printf 'ERROR: --display-name requires a value\n' >&2; exit 2; }
                display_name=$2
                shift 2
                ;;
            --help|-h)
                cat <<'USAGE'
Usage: resolve_tool.sh --environment VARIABLE --display-name LABEL [--path PATH] COMMAND...

Print the first existing explicit path, environment-variable path, or PATH
command. Other scripts source this file to share the same resolution policy.
USAGE
                exit 0
                ;;
            *)
                commands+=("$1")
                shift
                ;;
        esac
    done
    ((${#commands[@]} > 0)) || { printf 'ERROR: at least one command name is required\n' >&2; exit 2; }
    resolve_external_tool "$explicit" "$environment_name" "$display_name" "${commands[@]}"
fi
