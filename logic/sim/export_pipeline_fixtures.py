"""Independent scalar reference for the shared NEAR-quantized DPCM codec."""
from pathlib import Path
import re
import sys

root = Path(sys.argv[1])
near = int(re.search(r"localparam int NEAR = (\d+);",
                    (root / "logic/rtl/common.sv").read_text()).group(1))
step = 2 * near + 1
sq_size = ((255 + near) // step).bit_length() + 1
out = Path(sys.argv[2])
out.mkdir(parents=True, exist_ok=True)
counts = []
for cam, name in enumerate(("left_eye", "right_eye", "lower_face")):
    image = [int(v, 16) for v in (root / f"testdata/pgm/{name}.hex").read_text().split()]
    assert len(image) == 224 * 224
    line = [0] * 224
    residuals, words = [], []
    buffer = bits = 0
    for index, x in enumerate(image):
        col, row = index % 224, index // 224
        b = line[col]
        if row == 0:
            pred = 128 if col == 0 else a
        elif col == 0:
            pred = b
        elif c >= max(a, b):
            pred = min(a, b)
        elif c <= min(a, b):
            pred = max(a, b)
        else:
            pred = a + b - c
        raw_residual = x - pred
        magnitude = (abs(raw_residual) + near) // step
        residual = -magnitude if raw_residual < 0 else magnitude
        line[col] = a = max(0, min(255, pred + step * residual))
        assert abs(x - a) <= near
        c = b
        residuals.append(residual & ((1 << sq_size) - 1))
        zigzag = 2 * residual if residual >= 0 else -2 * residual - 1
        quotient = zigzag >> 2
        code, length = ((4 | (zigzag & 3), quotient + 3)
                        if quotient < 16 - sq_size else (zigzag, 16))
        while length:
            n = min(4, length)
            buffer = (buffer << n) | (code & ((1 << n) - 1))
            bits += n
            code >>= n
            length -= n
            if bits >= 16:
                words.append(buffer & 65535)
                buffer >>= 16
                bits -= 16
    if bits:
        words.append(buffer)
    for prefix, values, width in (("image", image, 2), ("res", residuals, 2), ("words", words, 4)):
        (out / f"{prefix}{cam}.hex").write_text("".join(f"{v:0{width}x}\n" for v in values))
    counts.append(len(words))
    print(f"Shared codec reference camera {cam}: {len(residuals)} residuals, {len(words)} words")
(out / "counts.hex").write_text("".join(f"{n:08x}\n" for n in counts))
