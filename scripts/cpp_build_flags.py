import json
import subprocess
from pathlib import Path

Import("env")

env.Append(
    CXXFLAGS=[
        "-std=gnu++17",
        "-fno-exceptions",
        "-fno-rtti",
    ]
)

# Build identity for the UART HELLO (src/include/app/version.hpp): the release number
# with the git commit, and the SHA-256 of the promoted bitstream from its provenance
# record. Either falls back to "unknown" or empty when git or the record is missing.
FIRMWARE_RELEASE = "0.1.0"


def git_commit(project_dir):
    try:
        commit = subprocess.run(
            ["git", "describe", "--always", "--dirty", "--abbrev=7"],
            cwd=project_dir,
            capture_output=True,
            text=True,
            check=True,
        ).stdout.strip()
    except (OSError, subprocess.CalledProcessError):
        return "unknown"
    return f"g{commit}" if commit else "unknown"


def bitstream_sha256(project_dir):
    record = Path(project_dir) / "logic" / "board.bin.source.json"
    try:
        value = json.loads(record.read_text(encoding="utf-8")).get("Sha256", "")
    except (OSError, ValueError):
        return ""
    return value.lower() if len(value) == 64 else ""


project_dir = env.subst("$PROJECT_DIR")
env.Append(
    CPPDEFINES=[
        ("FT_FIRMWARE_VERSION", env.StringifyMacro(f"{FIRMWARE_RELEASE}+{git_commit(project_dir)}")),
        ("FT_BITSTREAM_SHA256", env.StringifyMacro(bitstream_sha256(project_dir))),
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
