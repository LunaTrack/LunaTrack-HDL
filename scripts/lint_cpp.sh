#!/usr/bin/env bash
# Format-check and lint the MCU C++ sources and host tests.
#
# Usage: scripts/lint_cpp.sh [--fix]
#   default  report clang-format drift and clang-tidy findings
#   --fix    rewrite files with clang-format instead of reporting drift
#
# clang-tidy runs on the firmware sources with the AG32 RISC-V toolchain headers
# from the PlatformIO packages directory (PLATFORMIO_CORE_DIR, or ~/.platformio).
set -Eeuo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
cd -- "$repo_root"

fix=0
[[ ${1:-} == --fix ]] && fix=1

mapfile -t format_files < <(find src tests -type f \( -name '*.cpp' -o -name '*.hpp' -o -name '*.h' \) | sort)
mapfile -t tidy_files < <(find src -type f -name '*.cpp' | sort)

# Formatting
if ((fix)); then
    clang-format -i "${format_files[@]}"
    echo "clang-format: rewrote ${#format_files[@]} files"
else
    clang-format --dry-run "${format_files[@]}" 2>&1 | grep -E '^[^ ].*warning:' | cut -d: -f1 | sort | uniq -c || true
fi

# Lint
pio_home=${PLATFORMIO_CORE_DIR:-$HOME/.platformio}
native_path() { if command -v cygpath > /dev/null; then cygpath -m "$1"; else echo "$1"; fi; }
toolchain=$(native_path "$pio_home/packages/toolchain-agrv")
framework=$(native_path "$pio_home/packages/framework-agrv_sdk")
board=$(native_path "$pio_home/platforms/AgRV/boards/agrv2k_407")
libc_include="$toolchain/riscv64-unknown-elf/include"
gcc_include="$toolchain/lib/gcc/riscv64-unknown-elf/11.1.0"

repo_native=$(native_path "$repo_root")

# Report only project files: normalize separators, strip the repository root.
clang-tidy --quiet --header-filter='src[\/]include' "${tidy_files[@]}" -- \
    --target=riscv32-unknown-elf -march=rv32imafc -mabi=ilp32f -std=gnu++17 -nostdinc \
    -isystem "$libc_include/c++/11.1.0" \
    -isystem "$libc_include/c++/11.1.0/riscv64-unknown-elf/rv32imafc/ilp32f" \
    -isystem "$gcc_include/include" -isystem "$gcc_include/include-fixed" -isystem "$libc_include" \
    -isystem "$framework/misc" -isystem "$framework/src" -isystem "$board" \
    -I src/include -I . -I logic -I .pio/build/debug 2>&1 \
    | grep -E '(warning|error):' | tr '\\' '/' | sed "s|^$repo_native/||" | grep -E '^src/' | sort -u || true
