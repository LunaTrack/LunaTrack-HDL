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
FIRMWARE_RELEASE = "1.0.0"


def git_commit(project_dir):
    # --exclude=* leaves tags out: a commit after an annotated tag, such as
    # v1.0.0-1-g1a2b3c4, would not fit the 32 bytes of the HELLO field. Keep it one
    # argument, or the MSYS2 git expands the * to file names.
    try:
        commit = subprocess.run(
            ["git", "describe", "--always", "--dirty", "--abbrev=7", "--exclude=*"],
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
firmware_version = f"{FIRMWARE_RELEASE}+{git_commit(project_dir)}"
firmware_bitstream = bitstream_sha256(project_dir)
env.Append(
    CPPDEFINES=[
        ("FT_FIRMWARE_VERSION", env.StringifyMacro(firmware_version)),
        ("FT_BITSTREAM_SHA256", env.StringifyMacro(firmware_bitstream)),
    ]
)

# The same identity beside the binary, for scripts/ag32_release.sh: the C5 compares
# the HELLO reply with exactly these strings.
build_dir = Path(env.subst("$BUILD_DIR"))
build_dir.mkdir(parents=True, exist_ok=True)
(build_dir / "build_identity.json").write_text(
    json.dumps({"version": firmware_version, "bitstream_sha256": firmware_bitstream}, indent=2) + "\n",
    encoding="utf-8",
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
