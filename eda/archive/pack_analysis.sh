#!/usr/bin/env bash

set -Eeuo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
workspace_dir=$(cd -- "$script_dir/../.." && pwd)
source "$workspace_dir/scripts/lib/script_common.sh"

analysis_arg=''
archive_arg=''

usage() {
    cat <<'USAGE'
Usage: pack_analysis.sh [--analysis-path DIR] [--archive-path FILE]

Create an XZ-compressed archive and SHA-256 manifest for eda/analysis.
Existing archive files and archive metadata under the input tree are excluded.
The default archive is written beside this script as
analysis_YYYYmmdd_HHmmss_KST.tar.xz.
USAGE
}

while (($# > 0)); do
    case "$1" in
        --analysis-path|-AnalysisPath)
            (($# >= 2)) || { usage >&2; exit 2; }
            analysis_arg=$2
            shift 2
            ;;
        --archive-path|-ArchivePath)
            (($# >= 2)) || { usage >&2; exit 2; }
            archive_arg=$2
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

resolve_path() {
    local raw=$1
    local path
    path=$(script_unix_path "$raw")
    if [[ "$path" != /* ]]; then
        path="$PWD/$path"
    fi
    printf '%s\n' "$path"
}

analysis_arg=${analysis_arg:-"$script_dir/../analysis"}
analysis_path=$(resolve_path "$analysis_arg")
[[ -d "$analysis_path" ]] || script_die "analysis directory was not found: $analysis_path"
analysis_path=$(cd -- "$analysis_path" && pwd)

if [[ -z "$archive_arg" ]]; then
    archive_arg="$script_dir/analysis_$(date +%Y%m%d_%H%M%S)_KST.tar.xz"
fi
archive_path=$(resolve_path "$archive_arg")
case "$archive_path" in
    *.tar.xz) ;;
    *) script_die "archive path must end in .tar.xz: $archive_path" ;;
esac

archive_parent=$(dirname -- "$archive_path")
mkdir -p "$archive_parent"
archive_path=$(cd -- "$archive_parent" && pwd)/$(basename -- "$archive_path")
manifest_path="$archive_path.manifest.json"
manifest_tmp="$manifest_path.tmp.$$"

case "$archive_path" in
    "$analysis_path"|"$analysis_path"/*)
        script_die 'the output archive must not be inside the analysis input directory'
        ;;
esac
[[ ! -e "$archive_path" ]] || script_die "archive already exists: $archive_path"
[[ ! -e "$manifest_path" ]] || script_die "manifest already exists: $manifest_path"

python_bin=$(script_resolve_program python "${PYTHON_BIN:-python}")
archive_created=0

cleanup() {
    local status=$?
    rm -f -- "$manifest_tmp"
    if ((archive_created)); then
        rm -f -- "$archive_path"
    fi
    exit "$status"
}
trap cleanup EXIT

script_log "creating archive from $analysis_path"
if ! tar --exclude=./archive --exclude=./archive_* --exclude='*.tar.xz' \
    -cJf "$archive_path" -C "$analysis_path" .; then
    script_die 'tar failed while creating the archive'
fi
archive_created=1

"$python_bin" "$script_dir/lib/pack_analysis_manifest.py" "$analysis_path" "$archive_path" "$manifest_path" "$manifest_tmp"

archive_created=0
