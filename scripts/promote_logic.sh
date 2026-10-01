#!/usr/bin/env bash

set -Eeuo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
workspace_dir=$(cd -- "$script_dir/.." && pwd)
source "$script_dir/lib/script_common.sh"

batch_arg=''
candidate_name=''
force=0

usage() {
    cat <<'USAGE'
Usage: promote_logic.sh --batch-directory DIR [--candidate-name NAME] [--force]

Validate timing-batch reports and promote the strongest qualified board.bin
into logic/. The destination is protected unless --force is supplied.
USAGE
}

while (($# > 0)); do
    case "$1" in
        --batch-directory|-BatchDirectory)
            (($# >= 2)) || { usage >&2; exit 2; }
            batch_arg=$2
            shift 2
            ;;
        --candidate-name|-CandidateName)
            (($# >= 2)) || { usage >&2; exit 2; }
            candidate_name=$2
            shift 2
            ;;
        --force|-Force)
            force=1
            shift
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

[[ -n "$batch_arg" ]] || { usage >&2; exit 2; }
batch_path=$(script_unix_path "$batch_arg")
if [[ ! -d "$batch_path" && "$batch_path" != /* ]]; then
    batch_path="$workspace_dir/$batch_path"
fi
batch_path=$(cd -- "$batch_path" && pwd)
logic_dir="$workspace_dir/logic"
build_root=$(cd -- "$logic_dir/build" && pwd)
destination="$logic_dir/board.bin"

case "$batch_path" in
    "$build_root"/*) ;;
    *) script_die "refusing to scan a batch directory outside logic/build: $batch_path" ;;
esac

if [[ -e "$destination" && "$force" != 1 ]]; then
    script_die "destination already exists: $destination; re-run with --force to replace it"
fi

python_bin=$(script_resolve_program python "${PYTHON_BIN:-python}")
"$python_bin" - "$batch_path" "$logic_dir" "$candidate_name" "$force" <<'PY'
import hashlib
import json
import re
import shutil
import sys
from datetime import datetime, timezone
from pathlib import Path

batch_path = Path(sys.argv[1]).resolve()
logic_dir = Path(sys.argv[2]).resolve()
candidate_name = sys.argv[3]
force = sys.argv[4] == '1'
destination = logic_dir / 'board.bin'

if destination.exists() and not force:
    raise SystemExit(f'destination already exists: {destination}; use --force')

def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open('rb') as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b''):
            h.update(block)
    return h.hexdigest().upper()

def fmax(report: str, clock: str):
    match = re.search(r'Fmax:\s+([0-9.]+)MHz,\s+Clock:\s+' + re.escape(clock), report)
    return float(match.group(1)) if match else None

candidates = []
for directory in sorted(path for path in batch_path.iterdir() if path.is_dir()):
    if candidate_name and directory.name != candidate_name:
        continue
    report_path = directory / 'alta_db' / 'fmax.rpt'
    binary_path = directory / 'board.bin'
    summary_path = directory / 'summary.json'
    if not report_path.is_file() or not binary_path.is_file() or not summary_path.is_file():
        continue
    report = report_path.read_text(encoding='utf-8', errors='replace')
    summary = json.loads(summary_path.read_text(encoding='utf-8'))
    sysclk = fmax(report, 'pll_inst|clkout0')
    if (
        sysclk is None or summary.get('Status') != 'PASS' or
        not summary.get('NetlistVerified') or summary.get('ToolErrors') != 0 or
        summary.get('SetupSlackNs') is None or summary.get('SetupSlackNs') < 0 or
        summary.get('HoldSlackNs') is None or summary.get('HoldSlackNs') < 0 or
        summary.get('BinarySha256', '').upper() != sha256(binary_path)
    ):
        continue
    if any((fmax(report, f'dvp{camera}_pclk') or 0) < 14 for camera in range(3)):
        continue
    if sysclk < 160:
        continue
    candidates.append({
        'Name': directory.name,
        'SysclkMHz': sysclk,
        'SysMarginMHz': sysclk - 160.0,
        'WorstMarginMHz': sysclk - 160.0,
        'ReportPath': str(report_path),
        'BinaryPath': str(binary_path),
    })

if not candidates:
    if candidate_name:
        raise SystemExit(f"candidate '{candidate_name}' has no complete qualified result in {batch_path}")
    raise SystemExit(f'no qualified candidate in {batch_path} meets SYSCLK >= 160 MHz')

selected = sorted(candidates, key=lambda item: (item['WorstMarginMHz'], item['SysclkMHz']), reverse=True)[0]
source_dir = Path(selected['BinaryPath']).parent
artifact_names = ('board.bin', 'board_batch.bin', 'board.inc', 'board_routed.v')
copied = []
for name in artifact_names:
    source = source_dir / name
    destination_artifact = logic_dir / name
    if not source.is_file():
        if name == 'board.bin':
            raise SystemExit(f'selected candidate is missing required artifact: {source}')
        print(f'WARNING: optional AGM artifact is missing: {source}', file=sys.stderr)
        continue
    shutil.copy2(source, destination_artifact)
    copied.append(str(destination_artifact))

destination_hash = sha256(destination)
manifest = {
    'PromotedAtUtc': datetime.now(timezone.utc).isoformat(),
    'SourceBatch': str(batch_path),
    'SourceCandidate': selected['Name'],
    'SourceBinary': selected['BinaryPath'],
    'SourceFmaxReport': selected['ReportPath'],
    'SysclkMHz': selected['SysclkMHz'],
    'WorstMarginMHz': selected['WorstMarginMHz'],
    'CopiedArtifacts': copied,
    'Destination': str(destination),
    'Sha256': destination_hash,
}
(logic_dir / 'board.bin.source.json').write_text(
    json.dumps(manifest, indent=2) + '\n', encoding='utf-8'
)
print(f"Promoted {selected['Name']}: SYSCLK={selected['SysclkMHz']} MHz, margin={selected['WorstMarginMHz']} MHz")
print('Copied AGM artifacts: ' + ', '.join(copied))
print(f'Destination: {destination}')
print(f"Source report: {selected['ReportPath']}")
print(f'SHA-256: {destination_hash}')
PY
