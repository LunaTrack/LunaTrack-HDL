"""Write mapping provenance from positional arguments.

Arguments: workspace, output directory, RTL directory, source commit, shell
mapping script, sv2v version, Yosys version, then the ordered RTL source paths.
"""

import hashlib
import json
import sys
from datetime import datetime, timezone
from pathlib import Path

workspace, output, rtl, head, mapping_script, sv2v_version, yosys_version, *sources = sys.argv[1:]
workspace = Path(workspace)
output = Path(output)
rtl = Path(rtl)

def digest(path: Path) -> str:
    h = hashlib.sha256()
    with path.open('rb') as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b''):
            h.update(block)
    return h.hexdigest().upper()

input_paths = [Path(item) for item in sources] + [
    output / 'board.v',
    output / 'facial_v2.v',
    workspace / 'board.ve',
    workspace / 'logic' / 'af_map.tcl',
]
manifest = {
    'source_commit': head,
    'retiming': 100,
    'top': 'board',
    'generated_at': datetime.now(timezone.utc).isoformat(),
    'sv2v_defines': ['ALTA_SYN'],
    'mapping_script_sha256': digest(Path(mapping_script)),
    'mapping_helper_sha256': digest(Path(__file__)),
    'sv2v_version': sv2v_version,
    'yosys_version': yosys_version,
    'inputs': [{'path': str(path), 'sha256': digest(path)} for path in input_paths],
}
(output / 'build' / 'mapping_manifest.json').write_text(
    json.dumps(manifest, indent=2) + '\n', encoding='utf-8'
)
