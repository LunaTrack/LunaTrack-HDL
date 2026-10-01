#!/usr/bin/env bash
set -Eeuo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
source "$script_dir/lib/script_common.sh"
if [[ "${1:-}" == --help || "${1:-}" == -h ]]; then
    cat <<'USAGE'
Usage: promote_logic.sh (--batch-directory DIR | --fit-directory DIR)
                        [--candidate-name NAME] [--validate-only] [--force]
                        [--headless]

Qualify a batch candidate or standalone fit below logic/build. Production fits
require SYSCLK >=160 MHz and all three camera PCLK constraints >=14 MHz.
--headless is single-fit only and requires fit_config.json confirming isolation.
--validate-only checks without copying; --force permits replacing logic artifacts.
USAGE
    exit 0
fi
python_bin=$(script_resolve_program python "${PYTHON_BIN:-python}")
exec "$python_bin" "$script_dir/lib/promote_logic.py" "$@"
