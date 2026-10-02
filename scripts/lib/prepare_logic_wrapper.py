"""Keep the project-owned generated facial_v2 wrapper in sync with MAIN."""

from __future__ import annotations

import re
import sys
from pathlib import Path


def _insert_capture_port(text: str) -> tuple[str, bool]:
    if re.search(r"(?m)^\s*output\s+tri0\s+capture_stopped_in\s*,?\s*$", text):
        return text, False

    anchor = re.search(
        r"(?m)^(?P<indent>\s*output\s+tri0\s+cambuf_int2_in,\s*)(?P<nl>\r?\n)",
        text,
    )
    if anchor is None:
        raise SystemExit(
            "facial_v2 wrapper has no cambuf_int2_in port anchor for capture_stopped_in"
        )

    newline = anchor.group("nl")
    indent = re.match(r"\s*", anchor.group(0)).group(0)
    insertion = (
        anchor.group(0)
        + indent
        + "output tri0        capture_stopped_in,"
        + newline
    )
    return text[: anchor.start()] + insertion + text[anchor.end() :], True


def _connect_capture_port(text: str) -> tuple[str, bool]:
    main_start = re.search(r"(?m)^\s*MAIN\s+main\s*\(", text)
    if main_start is None:
        raise SystemExit(
            "facial_v2 wrapper has no project-owned MAIN instance to connect capture_stopped_in"
        )

    main_text = text[main_start.start() :]
    if re.search(r"\.capture_stopped_in\s*\(", main_text):
        return text, False

    anchor = re.search(
        r"(?m)^(?P<indent>\s*)\.cambuf_int2_in\s*\([^\r\n]+\),(?P<nl>\r?\n)",
        main_text,
    )
    if anchor is None:
        raise SystemExit(
            "facial_v2 MAIN instance has no cambuf_int2_in connection anchor"
        )

    newline = anchor.group("nl")
    indent = anchor.group("indent")
    connection = (
        anchor.group(0)
        + indent
        + ".capture_stopped_in(capture_stopped_in),"
        + newline
    )
    absolute_start = main_start.start() + anchor.start()
    absolute_end = main_start.start() + anchor.end()
    return text[:absolute_start] + connection + text[absolute_end:], True


def patch_wrapper(path: Path) -> bool:
    raw = path.read_bytes()
    newline = b"\r\n" if b"\r\n" in raw else b"\n"
    text = raw.decode("utf-8")

    text, port_changed = _insert_capture_port(text)
    text, connection_changed = _connect_capture_port(text)
    changed = port_changed or connection_changed
    if changed:
        encoded = text.replace("\r\n", "\n").replace("\n", newline.decode("ascii"))
        path.write_bytes(encoded.encode("utf-8"))
    return changed


def main() -> int:
    if len(sys.argv) != 2:
        print(f"usage: {Path(sys.argv[0]).name} WRAPPER", file=sys.stderr)
        return 2
    path = Path(sys.argv[1])
    if not path.is_file():
        print(f"wrapper was not found: {path}", file=sys.stderr)
        return 2
    changed = patch_wrapper(path)
    print("patched facial_v2 wrapper" if changed else "facial_v2 wrapper already current")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
