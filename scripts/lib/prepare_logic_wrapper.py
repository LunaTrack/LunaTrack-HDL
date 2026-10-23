"""Install the project-owned MAIN body into the generated facial_v2 wrapper."""

from __future__ import annotations

import argparse
import re
from pathlib import Path


def _default_body_path() -> Path:
    # This stays repository-relative at runtime and does not encode a machine
    # path in the project.  scripts/lib/ is two parents below the repository.
    return Path(__file__).resolve().parents[2] / "logic" / "facial_v2_body.vh"


def _read_body(body_path: Path) -> str:
    if not body_path.is_file():
        raise SystemExit(f"project-owned facial_v2 body was not found: {body_path}")
    body = body_path.read_text(encoding="utf-8")
    if not re.search(r"(?m)^\s*MAIN\s+main\s*\(", body):
        raise SystemExit(
            f"project-owned facial_v2 body has no MAIN instance: {body_path}"
        )
    if re.search(r"(?m)^\s*module\s+", body) or re.search(
        r"(?m)^\s*endmodule\s*\r?$", body
    ):
        raise SystemExit(
            "project-owned facial_v2 body must contain instance logic only"
        )
    return body


def _replace_body(
    text: str,
    body: str,
    newline: str = "\n",
) -> tuple[str, bool]:
    modules = list(
        re.finditer(r"(?m)^[ \t]*module[ \t]+([A-Za-z_]\w*)\b", text)
    )
    if len(modules) != 1 or modules[0].group(1) != "facial_v2":
        raise SystemExit(
            "facial_v2 wrapper must contain exactly one facial_v2 module"
        )

    endmodules = list(
        re.finditer(r"(?m)^[ \t]*endmodule[ \t]*(?:\r?\n|$)", text)
    )
    if len(endmodules) != 1:
        raise SystemExit("facial_v2 wrapper must contain exactly one endmodule")

    port_end = re.search(
        r"(?m)^[ \t]*\);[ \t]*(?:\r?\n|$)", text[modules[0].end() :]
    )
    if port_end is None:
        raise SystemExit("facial_v2 wrapper has no closing port-list anchor")
    port_end_end = modules[0].end() + port_end.end()
    endmodule_start = endmodules[0].start()
    if port_end_end > endmodule_start:
        raise SystemExit("facial_v2 wrapper port list is malformed")

    replacement = body.rstrip("\r\n") + newline
    updated = text[:port_end_end] + replacement + text[endmodule_start:]
    return updated, updated != text


def patch_wrapper(path: Path, body_path: Path | None = None) -> bool:
    raw = path.read_bytes()
    newline = b"\r\n" if b"\r\n" in raw else b"\n"
    text = raw.decode("utf-8")
    original_text = text
    body = _default_body_path() if body_path is None else body_path

    line_ending = newline.decode("ascii")
    body_text = _read_body(body).replace("\r\n", "\n").replace(
        "\n", line_ending
    )
    template = path.with_name(path.stem + "_tmpl" + path.suffix)
    if template.is_file():
        template_text = template.read_text(encoding="utf-8")
        template_text = "\n".join(line for line in template_text.splitlines()
                                  if "bus_clock" not in line and "bus_clk" not in line) + "\n"
        text = template_text.replace("\n", line_ending)
    text, _ = _replace_body(text, body_text, line_ending)
    changed = text != original_text
    if changed:
        encoded = text.replace("\r\n", "\n").replace("\n", newline.decode("ascii"))
        path.write_bytes(encoded.encode("utf-8"))
    return changed


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Install the project-owned MAIN body in facial_v2.v"
    )
    parser.add_argument("wrapper", type=Path)
    parser.add_argument("--body-path", "--body", dest="body_path", type=Path)
    args = parser.parse_args()
    if not args.wrapper.is_file():
        parser.error(f"wrapper was not found: {args.wrapper}")
    changed = patch_wrapper(args.wrapper, args.body_path)
    print("patched facial_v2 wrapper" if changed else "facial_v2 wrapper already current")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
