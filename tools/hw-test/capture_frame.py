#!/usr/bin/env python3
"""Save a hw-test frame dump as a grayscale PNG.

The hw-test console command `i N` prints frame N of the last capture as
"IMG BEGIN", one "IMG yyy <hex pixels>" line per row, and "IMG END". This tool
reads those lines either from a saved console log or straight from the serial
port, and writes a PNG with the Python standard library only.

    capture_frame.py log.txt -o frame.png
    capture_frame.py --port COM7 --capture --frame 0 -o frame.png

--port needs pyserial (PlatformIO's Python has it) and the port must not be
open in another monitor.
"""

import argparse
import struct
import sys
import zlib


def parse_rows(lines):
    """Returns (rows, end_line) for the last IMG BEGIN..IMG END block."""
    rows = None
    result = None

    for line in lines:
        line = line.strip()

        if line.startswith("IMG BEGIN"):
            rows = {}
        elif line.startswith("IMG END"):
            if rows is not None:
                result = (rows, line)
            rows = None
        elif line.startswith("IMG ") and rows is not None:
            _, index, pixels = line.split()
            rows[int(index)] = bytes.fromhex(pixels)

    if result is None:
        sys.exit("no complete IMG BEGIN..IMG END block found")

    return result


def read_serial(port, baud, capture, frame):
    import serial  # pylint: disable=import-outside-toplevel

    lines = []

    with serial.Serial(port, baud, timeout=30) as link:
        commands = (["c"] if capture else []) + [f"i {frame:x}"]

        for command in commands:
            link.write(f"{command}\r".encode())
            done = "capture:" if command == "c" else "IMG END"

            while True:
                raw = link.readline()
                if not raw:
                    sys.exit(f"timed out waiting for the reply to '{command}'")

                line = raw.decode(errors="replace").rstrip()
                lines.append(line)

                if not line.startswith("IMG "):
                    print(line)

                # The capture report ends with "capture: N complete frames".
                if line.startswith(done) and (command != "c" or "complete frames" in line):
                    break

    return lines


def write_png(path, rows, scale):
    width = max(len(row) for row in rows)
    raw = bytearray()

    for row in rows:
        row = row.ljust(width, b"\0")
        wide = bytes(pixel for pixel in row for _ in range(scale))
        for _ in range(scale):
            raw += b"\0" + wide

    def chunk(kind, data):
        body = kind + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body))

    header = struct.pack(">IIBBBBB", width * scale, len(rows) * scale, 8, 0, 0, 0, 0)

    with open(path, "wb") as png:
        png.write(b"\x89PNG\r\n\x1a\n")
        png.write(chunk(b"IHDR", header))
        png.write(chunk(b"IDAT", zlib.compress(bytes(raw), 9)))
        png.write(chunk(b"IEND", b""))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("log", nargs="?", help="console log holding an IMG block")
    parser.add_argument("--port", help="read from this serial port instead of a log")
    parser.add_argument("--baud", type=int, default=115200)
    parser.add_argument("--capture", action="store_true", help="send 'c' before the dump")
    parser.add_argument("--frame", type=int, default=0, help="frame index to dump")
    parser.add_argument("--scale", type=int, default=2, help="integer upscale factor")
    parser.add_argument("-o", "--output", default="frame.png")
    args = parser.parse_args()

    if args.port:
        lines = read_serial(args.port, args.baud, args.capture, args.frame)
    elif args.log:
        with open(args.log, encoding="utf-8", errors="replace") as log:
            lines = log.readlines()
    else:
        parser.error("give a log file or --port")

    rows, end_line = parse_rows(lines)
    missing = [index for index in range(max(rows) + 1) if index not in rows]

    print(end_line)
    print(f"{len(rows)} rows, widths {sorted({len(row) for row in rows.values()})}")
    if missing:
        print(f"missing rows: {missing[:10]}{' ...' if len(missing) > 10 else ''}")

    ordered = [rows.get(index, b"") for index in range(max(rows) + 1)]
    write_png(args.output, ordered, args.scale)
    print(f"wrote {args.output}")


if __name__ == "__main__":
    main()
