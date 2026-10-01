#!/usr/bin/env bash

set -Eeuo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
workspace_dir=$(cd -- "$script_dir/../.." && pwd)
source "$workspace_dir/scripts/lib/script_common.sh"

archive_arg=''
destination_arg=''

usage() {
    cat <<'USAGE'
Usage: unpack_analysis.sh [--archive-path FILE] [--destination DIR]

Restore an analysis archive after validating its manifest and archive paths.
When no archive is supplied, the newest timestamped archive beside this script
is selected. Restoration requires an explicit y confirmation.
USAGE
}

while (($# > 0)); do
    case "$1" in
        --archive-path|-ArchivePath)
            (($# >= 2)) || { usage >&2; exit 2; }
            archive_arg=$2
            shift 2
            ;;
        --destination|-Destination)
            (($# >= 2)) || { usage >&2; exit 2; }
            destination_arg=$2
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

if [[ -z "$archive_arg" ]]; then
    archive_name=$(find "$script_dir" -maxdepth 1 -type f -printf '%f\n' |
        awk '/^analysis_[0-9]{8}_[0-9]{6}(_KST)?\.tar\.xz$/ { print }' |
        sort -r | head -n 1)
    [[ -n "$archive_name" ]] || script_die "no timestamped analysis archive found under $script_dir"
    archive_arg="$script_dir/$archive_name"
fi

archive_path=$(resolve_path "$archive_arg")
[[ -f "$archive_path" ]] || script_die "archive was not found: $archive_path"
case "$archive_path" in
    *.tar.xz) ;;
    *) script_die "archive must be a .tar.xz file: $archive_path" ;;
esac
archive_path=$(cd -- "$(dirname -- "$archive_path")" && pwd)/$(basename -- "$archive_path")

if [[ -z "$destination_arg" ]]; then
    destination_arg="$script_dir/../analysis"
fi
destination_path=$(resolve_path "$destination_arg")
destination_parent=$(dirname -- "$destination_path")
mkdir -p "$destination_parent"
destination_path=$(cd -- "$destination_parent" && pwd)/$(basename -- "$destination_path")

entries_tmp=$(mktemp)
cleanup() {
    local status=$?
    rm -f -- "$entries_tmp"
    exit "$status"
}
trap cleanup EXIT

if ! tar -tJf "$archive_path" > "$entries_tmp"; then
    script_die "could not list archive: $archive_path"
fi

has_top_level_analysis=0
while IFS= read -r entry || [[ -n "$entry" ]]; do
    entry=${entry%$'\r'}
    name=${entry#./}
    [[ -n "$name" && "$name" != '.' ]] || continue
    [[ "$name" != /* && ! "$name" =~ ^[A-Za-z]:/ ]] ||
        script_die "unsafe archive path: $entry"
    IFS='/' read -r -a components <<< "$name"
    for component in "${components[@]}"; do
        [[ "$component" != '..' ]] || script_die "unsafe archive path: $entry"
    done
    if [[ "$name" == 'analysis' || "$name" == analysis/* ]]; then
        has_top_level_analysis=1
    fi
done < "$entries_tmp"

manifest_path="$archive_path.manifest.json"
python_bin=''
if [[ -f "$manifest_path" ]]; then
    python_bin=$(script_resolve_program python "${PYTHON_BIN:-python}")
    archive_hash=$(script_sha256 "$archive_path")
    "$python_bin" "$script_dir/lib/verify_analysis_archive.py" "$manifest_path" "$archive_hash"
else
    printf 'WARNING: manifest not found; archive hash and restored-file verification are unavailable.\n' >&2
fi

printf 'Unpacking archive %s to %s\n' "$archive_path" "$destination_path"
if [[ -d "$destination_path" ]] && find "$destination_path" -mindepth 1 -print -quit | grep -q .; then
    printf 'WARNING: destination contains existing files; matching files may be overwritten.\n' >&2
fi
if ! read -r -p 'Proceed? (y/n) ' answer; then
    printf 'Cancelled.\n'
    exit 0
fi
[[ "$answer" =~ ^[Yy]$ ]] || { printf 'Cancelled.\n'; exit 0; }

mkdir -p "$destination_path"
extract_root="$destination_path"
if ((has_top_level_analysis)); then
    extract_root=$(dirname -- "$destination_path")
    mkdir -p "$extract_root"
fi

if ! tar -xJf "$archive_path" -C "$extract_root"; then
    script_die 'tar extraction failed'
fi

if [[ -n "$python_bin" ]]; then
    "$python_bin" "$script_dir/lib/verify_analysis_files.py" "$manifest_path" "$destination_path"
fi
printf 'Restored: %s\n' "$destination_path"
