"""Create an archive manifest from positional paths.

Arguments: analysis directory, archive, final manifest, temporary manifest.
"""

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
