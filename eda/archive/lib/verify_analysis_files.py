"""Verify restored files; positional arguments: manifest path, destination."""

import hashlib
import json
import sys
from pathlib import Path

manifest_path = Path(sys.argv[1])
destination = Path(sys.argv[2]).resolve()
manifest = json.loads(manifest_path.read_text(encoding='utf-8'))
records = manifest.get('files') or []
for record in records:
    relative = Path(str(record['path']))
    if relative.is_absolute() or '..' in relative.parts:
        raise SystemExit(f'unsafe manifest path: {record["path"]}')
    restored = (destination / relative).resolve()
    if destination != restored and destination not in restored.parents:
        raise SystemExit(f'manifest path escapes destination: {record["path"]}')
    if not restored.is_file():
        raise SystemExit(f'manifest file missing after extraction: {record["path"]}')
    digest = hashlib.sha256()
    with restored.open('rb') as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b''):
            digest.update(block)
    if digest.hexdigest().upper() != str(record['sha256']).upper():
        raise SystemExit(f'manifest hash mismatch after extraction: {record["path"]}')
print(f'Verified {len(records)} files against manifest.')
