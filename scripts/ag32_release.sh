#!/usr/bin/env bash
set -Eeuo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
source "$script_dir/lib/script_common.sh"
if [[ "${1:-}" == --help || "${1:-}" == -h ]]; then
    cat <<'USAGE'
Usage: ag32_release.sh [--output DIR] [--no-build] [--pio PATH] [--debug]

Build the release firmware and the SRAM flash loader, then pack them with the
promoted logic/board.bin and a manifest into build/ag32_release (or DIR). The
C5 application build embeds that directory (docs/FIRMWARE_UPDATE.md).
--debug packs the debug firmware instead, for bench diagnosis only.
USAGE
    exit 0
fi
python_bin=$(script_resolve_program python "${PYTHON_BIN:-python}")
exec "$python_bin" "$script_dir/lib/ag32_release.py" "$@"
