# This file is for converting compile_commands.json path's drive letter to lowercase
# clangd has some problems with windows path so this is needed
# otherwise some clangd errors may follow. like, you cant rename struct

import json
from pathlib import Path

Import("env")

def normalize_compiledb(source, target, env):
    path = Path(env.subst("$PROJECT_DIR")) / "compile_commands.json"

    if not path.exists():
        return

    data = json.loads(path.read_text(encoding="utf-8"))

    def normalize(value):
        if isinstance(value, str):
            if len(value) >= 2 and value[1] == ":":
                return value[0].lower() + value[1:]
            return value

        if isinstance(value, list):
            return [normalize(item) for item in value]

        if isinstance(value, dict):
            return {
                key: normalize(item)
                for key, item in value.items()
            }

        return value

    data = normalize(data)
    path.write_text(
        json.dumps(data, indent=2),
        encoding="utf-8"
    )

    print("Normalized compilation database paths.")

env.AddPostAction("compiledb", normalize_compiledb)
