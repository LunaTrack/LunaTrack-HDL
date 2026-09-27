"""Export existing image Rice/packed fixtures without regenerating their oracle."""
import json
import sys
from pathlib import Path

workspace = Path(sys.argv[1])
output = Path(sys.argv[2])
output.mkdir(parents=True, exist_ok=True)
references = [
    json.loads((workspace / "testdata" / "pgm" / f"{name}.reference.json").read_text())
    for name in ("left_eye", "right_eye", "lower_face")
]
assert all(len(ref["rice"]) == 50176 for ref in references)
with (output / "codes.hex").open("w", encoding="ascii") as file:
    for pixel in range(50176):
        for ref in references:
            code = ref["rice"][pixel]
            value = (code["d"] << 6) | (code["length"] << 1) | int(code["frame_end"])
            file.write(f"{value:06x}\n")
with (output / "packed.hex").open("w", encoding="ascii") as file:
    for ref in references:
        assert len(ref["packed"]) <= 32768
        for word in ref["packed"]:
            file.write(f"{(int(word['frame_end']) << 16) | word['data']:05x}\n")
        for _ in range(32768 - len(ref["packed"])):
            file.write("00000\n")
(output / "counts.hex").write_text(
    "".join(f"{len(ref['packed']):08x}\n" for ref in references), encoding="ascii"
)
