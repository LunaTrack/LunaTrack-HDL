"""Verify an archive hash; positional arguments: manifest path, actual SHA-256."""

import json
import sys
from pathlib import Path

manifest_path = Path(sys.argv[1])
actual_hash = sys.argv[2].upper()
manifest = json.loads(manifest_path.read_text(encoding='utf-8'))
expected_hash = str(manifest.get('archive_sha256', '')).upper()
if expected_hash and expected_hash != actual_hash:
    raise SystemExit(f'archive SHA-256 does not match manifest: {manifest_path}')
