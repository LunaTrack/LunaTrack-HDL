"""Lower generated RAM-wrapper processes; positional argument: af_map.tcl path."""

import re
import sys
from pathlib import Path

path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")
anchor = re.compile(r"(?m)^    flatten -separator \|\r?\n(?=\r?\n#map_ffram:)")
replacement = (
    "    flatten -separator |\n"
    "    # RAM wrappers introduce processes after the earlier proc pass. Lower them\n"
    "    # before memory_map, otherwise the remaining context arrays are skipped.\n"
    "    yosys proc\n"
)
if anchor.search(text):
    text = anchor.sub(replacement, text, count=1)
elif not re.search(r"(?s)flatten -separator \|\s*(?:#[^\r\n]*\s*)*yosys proc\s*#map_ffram:", text):
    raise SystemExit("generated af_map.tcl has an unexpected RAM-wrapper mapping sequence")
path.write_text(text, encoding="utf-8", newline="")
