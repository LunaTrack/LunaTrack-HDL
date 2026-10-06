#!/usr/bin/env bash
set -Eeuo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
workspace_dir=$(cd -- "$script_dir/../.." && pwd)
source "$workspace_dir/scripts/lib/script_common.sh"
python_bin=$(script_resolve_program python "${PYTHON_BIN:-python}")
mkdir -p "$workspace_dir/logic/build"
test_dir=$(mktemp -d "$workspace_dir/logic/build/map_inputs_test_XXXXXX")

# Exercise packaging with prepared production inputs, without synthesis or fit.
cat > "$test_dir/sv2v" <<'MOCK'
#!/usr/bin/env bash
printf 'module MAIN; endmodule\n'
MOCK
cat > "$test_dir/yosys" <<'MOCK'
#!/usr/bin/env bash
[[ "${1:-}" == -V ]] && { echo 'mock Yosys'; exit 0; }
printf 'module board; endmodule\n' > board.vqm
printf 'packaging test only\n' > alta_logs/map.log
MOCK
chmod +x "$test_dir/sv2v" "$test_dir/yosys"
SV2V_BIN="$test_dir/sv2v" YOSYS_PATH="$test_dir/yosys" \
    bash "$workspace_dir/scripts/map_logic.sh" --output-dir "$test_dir/map"

"$python_bin" - "$workspace_dir" "$test_dir/map" <<'PY'
from pathlib import Path
import sys
workspace, output = map(Path, sys.argv[1:])
sys.path.insert(0, str(workspace / 'scripts' / 'lib'))
from fit_timing_batch import collect_fit_input_sources
sources = collect_fit_input_sources(output, workspace / 'logic')
assert all(path.parent == output for path in sources.values())
for name, path in sources.items():
    if name != 'board.vqm':
        assert path.read_bytes() == (workspace / 'logic' / name).read_bytes(), name
print('MAP FIT INPUTS PASS: isolated inputs match prepared production files')
PY
