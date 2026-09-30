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

"$python_bin" - "$analysis_path" "$archive_path" "$manifest_path" "$manifest_tmp" <<'PY'
import hashlib
import json
import os
import sys
from datetime import datetime
from pathlib import Path

analysis = Path(sys.argv[1]).resolve()
archive = Path(sys.argv[2]).resolve()
manifest_path = Path(sys.argv[3]).resolve()
manifest_tmp = Path(sys.argv[4]).resolve()

def excluded(path: Path) -> bool:
    relative = path.relative_to(analysis)
    parts = relative.parts
    if parts and (parts[0] == 'archive' or parts[0].startswith('archive_')):
        return True
    return path.name.endswith('.tar.xz')

files = sorted(
    (path for path in analysis.rglob('*') if path.is_file() and not excluded(path)),
    key=lambda path: path.relative_to(analysis).as_posix(),
)
if not files:
    raise SystemExit(f'no analysis files found under {analysis}')

records = []
source_bytes = 0
for path in files:
    digest = hashlib.sha256()
    with path.open('rb') as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b''):
            digest.update(block)
    records.append({
        'path': path.relative_to(analysis).as_posix(),
        'bytes': path.stat().st_size,
        'sha256': digest.hexdigest().upper(),
    })
    source_bytes += path.stat().st_size

archive_digest = hashlib.sha256()
with archive.open('rb') as stream:
    for block in iter(lambda: stream.read(1024 * 1024), b''):
        archive_digest.update(block)

manifest = {
    'schema': 1,
    'created_local': datetime.now().astimezone().isoformat(),
    'source': 'eda/analysis',
    'archive': archive.name,
    'archive_sha256': archive_digest.hexdigest().upper(),
    'source_file_count': len(records),
    'source_bytes': source_bytes,
    'files': records,
}
manifest_tmp.write_text(
    json.dumps(manifest, ensure_ascii=False, indent=2) + '\n',
    encoding='utf-8',
)
os.replace(manifest_tmp, manifest_path)
print(f"Created: {archive}")
print(f"SHA-256: {manifest['archive_sha256']}")
print(f"Files: {len(records)}")
print(f"Bytes: {source_bytes}")
PY

archive_created=0
