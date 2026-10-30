"""Pack the AG32 images that the C5 application embeds (docs/FIRMWARE_UPDATE.md).

Builds the PlatformIO release firmware and the SRAM flash loader, then writes a
release directory with the firmware, the promoted bitstream, the loader and
manifest.json. The C5 build reads that directory; nothing generated is committed.
"""

import argparse
import hashlib
import json
import shutil
import subprocess
import sys
import zlib
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
DEFAULT_OUTPUT = REPO / "build" / "ag32_release"

FORMAT = 1

# AG32 flash: 1 MiB from 0x80000000. `pio run -t logic` writes the uncompressed
# bitstream to the last 100 KiB, the address the option bytes at 0x81000030 hold
# (AgRV builder common.get_upload_info, etc/agrv2k.cfg check_logic).
FLASH_BASE = 0x80000000
FLASH_BYTES = 0x100000
BITSTREAM_RESERVED = 100 * 1024
BITSTREAM_ADDRESS = FLASH_BASE + FLASH_BYTES - BITSTREAM_RESERVED
FIRMWARE_ADDRESS = FLASH_BASE

# src/include/loader/flash_loader_mailbox.hpp
LOADER_ADDRESS = 0x20000000
LOADER_MAX_BYTES = 0x2000
LOADER_MAILBOX_VERSION = 1

FIRMWARE_ENV = "release"
DEBUG_FIRMWARE_ENV = "debug"
LOADER_ENV = "ag32-loader"
PROGRAM = "facial_v2"

# src/include/app/build_identity.hpp: the HELLO version field holds 32 bytes.
IDENTITY_MAX_BYTES = 32


def fail(message):
    print(f"ERROR: {message}", file=sys.stderr)
    sys.exit(1)


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def pio_executable(explicit):
    if explicit:
        return explicit
    found = shutil.which("pio")
    if found:
        return found
    home = Path.home() / ".platformio" / "penv" / "Scripts" / "pio.exe"
    if home.is_file():
        return str(home)
    fail("PlatformIO not found; pass --pio")


def build(pio, environment):
    print(f"[release] pio run -e {environment}")
    result = subprocess.run([pio, "run", "-e", environment], cwd=REPO)
    if result.returncode != 0:
        fail(f"pio run -e {environment} failed")


def image_end(elf):
    """Address of __flash_image_end in the firmware ELF (linker/sram_fpga_reserved.ld)."""
    nm = Path.home() / ".platformio" / "packages" / "toolchain-agrv" / "bin" / "riscv64-unknown-elf-nm"
    tool = shutil.which("riscv64-unknown-elf-nm") or str(nm)
    try:
        listing = subprocess.run([tool, str(elf)], capture_output=True, text=True, check=True).stdout
    except (OSError, subprocess.CalledProcessError):
        fail(f"cannot read the symbols of {elf} with {tool}")
    for line in listing.splitlines():
        fields = line.split()
        if len(fields) == 3 and fields[2] == "__flash_image_end":
            return int(fields[0], 16)
    fail(f"{elf} has no __flash_image_end")


def read(path):
    if not path.is_file():
        fail(f"{path} not found")
    return path.read_bytes()


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT, help="release directory (default build/ag32_release)")
    parser.add_argument("--no-build", action="store_true", help="pack the existing .pio builds")
    parser.add_argument("--pio", help="PlatformIO executable")
    parser.add_argument(
        "--debug",
        action="store_true",
        help="pack the debug firmware (SDK_DEBUG: the log and halt reports also go to UART0), for the bench only",
    )
    args = parser.parse_args()
    firmware_env = DEBUG_FIRMWARE_ENV if args.debug else FIRMWARE_ENV

    if not args.no_build:
        pio = pio_executable(args.pio)
        build(pio, firmware_env)
        build(pio, LOADER_ENV)

    firmware_dir = REPO / ".pio" / "build" / firmware_env
    firmware = read(firmware_dir / f"{PROGRAM}.bin")
    loader = read(REPO / ".pio" / "build" / LOADER_ENV / f"{PROGRAM}.bin")
    bitstream = read(REPO / "logic" / "board.bin")
    identity = json.loads(read(firmware_dir / "build_identity.json").decode("utf-8"))

    # The firmware reports the bitstream hash it was built with; it must be the
    # bitstream packed next to it, or the C5 would reprogram on every boot.
    bitstream_hash = sha256(bitstream)
    if identity.get("bitstream_sha256", "") != bitstream_hash:
        fail(
            "logic/board.bin does not match the bitstream SHA-256 compiled into the firmware "
            f"({identity.get('bitstream_sha256') or 'none'}); rebuild after promoting"
        )
    if len(bitstream) > BITSTREAM_RESERVED:
        fail(f"bitstream is {len(bitstream)} bytes, more than the {BITSTREAM_RESERVED} reserved")
    if FIRMWARE_ADDRESS + len(firmware) > BITSTREAM_ADDRESS:
        fail(f"firmware is {len(firmware)} bytes and runs into the bitstream at 0x{BITSTREAM_ADDRESS:08X}")
    if len(loader) > LOADER_MAX_BYTES:
        fail(f"loader is {len(loader)} bytes, more than {LOADER_MAX_BYTES}")
    # The firmware hashes __boot_addr..__flash_image_end at boot and appends the
    # CRC to its version (src/app/build_identity.cpp); that range must be the
    # .bin exactly, or the C5 would never see a match.
    end = image_end(firmware_dir / f"{PROGRAM}.elf")
    if end - FIRMWARE_ADDRESS != len(firmware):
        fail(f"__flash_image_end 0x{end:08X} does not end the {len(firmware)}-byte .bin")
    version = f"{identity['version']}.{zlib.crc32(firmware):08x}"
    if len(version) > IDENTITY_MAX_BYTES:
        fail(f"firmware identity {version!r} is longer than {IDENTITY_MAX_BYTES} bytes")

    manifest = {
        "format": FORMAT,
        "firmware": {
            "version": version,
            "address": FIRMWARE_ADDRESS,
            "bytes": len(firmware),
            "sha256": sha256(firmware),
        },
        "bitstream": {
            "address": BITSTREAM_ADDRESS,
            "bytes": len(bitstream),
            "sha256": bitstream_hash,
        },
        "loader": {
            "address": LOADER_ADDRESS,
            "bytes": len(loader),
            "sha256": sha256(loader),
            "mailbox_version": LOADER_MAILBOX_VERSION,
        },
    }

    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    (output / "ag32_firmware.bin").write_bytes(firmware)
    (output / "ag32_bitstream.bin").write_bytes(bitstream)
    (output / "ag32_loader.bin").write_bytes(loader)
    (output / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8", newline="\n")

    print(f"[release] {output}")
    print(f"[release] firmware {version}, {len(firmware)} bytes")
    print(f"[release] bitstream {bitstream_hash[:16]}, {len(bitstream)} bytes at 0x{BITSTREAM_ADDRESS:08X}")
    print(f"[release] loader {len(loader)} bytes")


if __name__ == "__main__":
    main()
