#!/usr/bin/env python3
"""Merge the main-board and FPC-receiver LCSC BOMs into one order BOM."""

from __future__ import annotations

import argparse
import csv
from collections import OrderedDict
from pathlib import Path
from typing import Iterable


SCRIPT_DIR = Path(__file__).resolve().parent
DEFAULT_INPUTS = (SCRIPT_DIR / "bom.csv", SCRIPT_DIR / "fpc_recv_pcb" / "bom.csv")
DEFAULT_OUTPUT = SCRIPT_DIR / "merged_bom.csv"
REQUIRED_COLUMNS = {"Qty", "LCSC"}


def read_bom(path: Path, quantities: OrderedDict[str, int], board_quantity: int) -> int:
    """Add numbered LCSC rows from *path* and return the number of skipped rows."""
    skipped = 0
    with path.open("r", encoding="utf-8-sig", newline="") as bom_file:
        reader = csv.DictReader(bom_file)
        if reader.fieldnames is None or not REQUIRED_COLUMNS.issubset(reader.fieldnames):
            raise ValueError(
                f"{path} must contain the columns {', '.join(sorted(REQUIRED_COLUMNS))}; "
                f"found {reader.fieldnames or []}"
            )

        for line_number, row in enumerate(reader, start=2):
            lcsc = (row.get("LCSC") or "").strip()
            if not lcsc:
                skipped += 1
                continue

            qty_text = (row.get("Qty") or "").strip()
            try:
                qty = int(qty_text)
            except ValueError as error:
                raise ValueError(f"{path}:{line_number} has an invalid Qty: {qty_text!r}") from error
            if qty < 0:
                raise ValueError(f"{path}:{line_number} has a negative Qty: {qty}")

            quantities[lcsc] = quantities.get(lcsc, 0) + qty * board_quantity
    return skipped


def merge_boms(
    inputs: Iterable[Path], output: Path, board_quantities: dict[str, int] | None = None
) -> tuple[int, int, int]:
    """Merge *inputs* by LCSC number and write the compact order BOM to *output*."""
    quantities: OrderedDict[str, int] = OrderedDict()
    skipped = 0
    source_rows = 0

    board_quantities = board_quantities or {}
    for path in inputs:
        if not path.is_file():
            raise FileNotFoundError(f"BOM input does not exist: {path}")
        board_name = path.parent.name if path.name == "bom.csv" and path.parent != SCRIPT_DIR else "main_pcb"
        board_quantity = board_quantities.get(board_name, 1)
        if board_quantity < 1:
            raise ValueError(f"Board quantity for {board_name} must be at least 1")
        with path.open("r", encoding="utf-8-sig", newline="") as bom_file:
            source_rows += sum(1 for _ in csv.DictReader(bom_file))
        skipped += read_bom(path, quantities, board_quantity)

    output.parent.mkdir(parents=True, exist_ok=True)
    with output.open("w", encoding="utf-8", newline="") as output_file:
        writer = csv.writer(output_file, quoting=csv.QUOTE_ALL)
        writer.writerow(("Qty", "LCSC"))
        for lcsc, qty in quantities.items():
            writer.writerow((qty, lcsc))

    return source_rows, skipped, len(quantities)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--output",
        type=Path,
        default=DEFAULT_OUTPUT,
        help=f"Merged BOM path (default: {DEFAULT_OUTPUT})",
    )
    parser.add_argument(
        "--main-pcb-qty",
        type=int,
        default=1,
        metavar="N",
        help="Number of main PCBs (default: 1)",
    )
    parser.add_argument(
        "--fpc-recv-pcb-qty",
        type=int,
        default=1,
        metavar="N",
        help="Number of FPC receiver PCBs (default: 1)",
    )
    args = parser.parse_args()

    if args.main_pcb_qty < 1 or args.fpc_recv_pcb_qty < 1:
        parser.error("board quantities must be at least 1")

    source_rows, skipped, merged_rows = merge_boms(
        DEFAULT_INPUTS,
        args.output,
        {"main_pcb": args.main_pcb_qty, "fpc_recv_pcb": args.fpc_recv_pcb_qty},
    )
    print(
        f"Wrote {args.output}: {merged_rows} numbered LCSC lines from "
        f"{source_rows} input rows (main_pcb x{args.main_pcb_qty}, "
        f"fpc_recv_pcb x{args.fpc_recv_pcb_qty}); skipped {skipped} row(s) "
        "without an LCSC number."
    )


if __name__ == "__main__":
    main()
