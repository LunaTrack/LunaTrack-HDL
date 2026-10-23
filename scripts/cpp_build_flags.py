import json
from pathlib import Path

Import("env")

env.Append(
    CXXFLAGS=[
        "-std=gnu++17",
        "-fno-exceptions",
        "-fno-rtti",
    ]
)

# Keep the clangd compile database inside the build directory instead of the project
# root. .clangd points clangd at .pio/build/debug.
env.Replace(COMPILATIONDB_PATH="$BUILD_DIR/compile_commands.json")


# clangd on Windows mismatches VS Code's lowercase drive letters against PlatformIO's
# uppercase ones (renames fail, for example), so lowercase every leading drive letter.
def lowercase_drive_letters(target, source, env):
    path = Path(str(target[0]))
    entries = json.loads(path.read_text(encoding="utf-8"))
    for entry in entries:
        for key, value in entry.items():
            if isinstance(value, str) and value[1:2] == ":":
                entry[key] = value[0].lower() + value[1:]
    path.write_text(json.dumps(entries, indent=2), encoding="utf-8")


env.AddPostAction("$COMPILATIONDB_PATH", lowercase_drive_letters)
