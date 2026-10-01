#!/usr/bin/env python3
"""MSYS2/Python implementation of the controlled AGM timing batch.

The shell entry point owns the user-facing interface.  This helper keeps the
provenance, report parsing, and concurrent-process logic readable without
depending on PowerShell-specific JSON or process APIs.
"""

from __future__ import annotations

import argparse
import concurrent.futures
import csv
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, NoReturn


WORKSPACE = Path(__file__).resolve().parents[2]
LOGIC = WORKSPACE / "logic"


def die(message: str) -> NoReturn:
    raise SystemExit(f"ERROR: {message}")


def digest(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            h.update(block)
    return h.hexdigest().upper()


def save_json(path: Path, value: Any) -> None:
    path.write_text(json.dumps(value, indent=2) + "\n", encoding="utf-8")


def normalize_path(value: str | Path, base: Path = WORKSPACE) -> Path:
    text = str(value)
    if re.match(r"^[A-Za-z]:[\\/]", text):
        return Path(text.replace("\\", "/"))
    if re.match(r"^/[A-Za-z]/", text):
        cygpath = shutil.which("cygpath")
        if cygpath:
            converted = subprocess.check_output([cygpath, "-w", text], text=True).strip()
            return Path(converted)
    path = Path(text)
    if not path.is_absolute():
        path = base / path
    return path.resolve()


def windows_path(path: Path) -> str:
    text = str(path)
    if re.match(r"^[A-Za-z]:[\\/]", text):
        return text.replace("\\", "/")
    cygpath = shutil.which("cygpath")
    if cygpath:
        return subprocess.check_output([cygpath, "-w", text], text=True).strip().replace("\\", "/")
    return text


def resolve_agm(explicit: str) -> Path | str:
    candidate = explicit or os.environ.get("AGM_TOOL_PATH", "")
    if candidate:
        path = normalize_path(candidate)
        if path.is_file():
            return path
        if shutil.which(candidate):
            return candidate
        die(f"AGM af_cmd was not found: {candidate}")
    for name in ("af_cmd.bat", "af_cmd"):
        found = shutil.which(name)
        if found:
            return found
    die("AGM af_cmd was not found; set AGM_TOOL_PATH or add af_cmd.bat/af_cmd to PATH")


def command_for_agm(tool: Path | str, retry: int) -> list[str]:
    tool_text = windows_path(Path(tool)) if isinstance(tool, Path) else str(tool)
    arguments = [
        "-B", "--batch", "--mode", "NATIVE", "--retry", str(retry),
    ]
    if tool_text.lower().endswith((".bat", ".cmd")):
        command_line = "call " + subprocess.list2cmdline([tool_text] + arguments)
        return ["cmd.exe", "/d", "/c", command_line]
    return [tool_text] + arguments


def configuration(name: str, seed: int, fitting: str = "timing_more",
                  effort: str = "highest", skew: str = "boosted",
                  holdx: str = "aggressive") -> dict[str, Any]:
    return {
        "Name": name, "Seed": seed, "Fitting": fitting, "Effort": effort,
        "Skew": skew, "HoldX": holdx, "Skope": "all", "Tuning": "sharpest",
    }


def configurations() -> list[dict[str, Any]]:
    return [
        configuration("seed1_base", 1),
        configuration("seed2_base", 2),
        configuration("seed9_base", 9),
        configuration("seed42_base", 42),
        configuration("seed666_base", 666),
        configuration("seed888_base", 888),
        configuration("seed2_advanced_default", 2, skew="advanced", holdx="default"),
        configuration("seed42_advanced_default", 42, skew="advanced", holdx="default"),
        configuration("seed9_aggressive_default", 9, skew="aggressive", holdx="default"),
        configuration("seed666_timing_boosted", 666, fitting="timing", skew="boosted"),
        configuration("seed888_timing_default", 888, fitting="timing", skew="advanced", holdx="default"),
        configuration("seed123_base", 123),
        configuration("seed3_base", 3),
        configuration("seed7_base", 7),
        configuration("seed11_base", 11),
        configuration("seed21_base", 21),
        configuration("seed84_base", 84),
        configuration("seed256_base", 256),
        configuration("seed314_base", 314),
        configuration("seed512_base", 512),
        configuration("seed777_base", 777),
        configuration("seed1001_base", 1001),
        configuration("seed2024_base", 2024),
        configuration("seed7_advanced_default", 7, skew="advanced", holdx="default"),
        configuration("seed42_basic_aggressive_timing_more_highest", 42, skew="basic"),
        configuration("seed666_basic_aggressive_timing_more_highest", 666, skew="basic"),
        configuration("seed777_basic_aggressive_timing_more_highest", 777, skew="basic"),
        configuration("seed888_basic_aggressive_timing_more_highest", 888, skew="basic"),
        configuration("seed42_basic_default_timing_more_highest", 42, skew="basic", holdx="default"),
        configuration("seed666_basic_default_timing_more_highest", 666, skew="basic", holdx="default"),
        configuration("seed777_basic_default_timing_highest", 777, fitting="timing", skew="basic", holdx="default"),
        configuration("seed888_basic_default_timing_highest", 888, fitting="timing", skew="basic", holdx="default"),
        configuration("seed42_advanced_aggressive_timing_more_highest", 42, skew="advanced"),
        configuration("seed777_advanced_aggressive_timing_high", 777, fitting="timing", effort="high", skew="advanced"),
        configuration("seed666_aggressive_aggressive_timing_more_high", 666, effort="high", skew="aggressive"),
        configuration("seed888_boosted_default_timing_more_high", 888, effort="high", skew="boosted", holdx="default"),
    ]


def read_report(directory: Path, name: str) -> str:
    path = directory / "alta_db" / name
    return path.read_text(encoding="utf-8", errors="replace") if path.is_file() else ""


def read_number(text: str, pattern: str) -> float | None:
    match = re.search(pattern, text)
    return float(match.group(1)) if match else None


def tcl_path(path: Path) -> str:
    return windows_path(path).replace("\\", "/")


def run_fit(config: dict[str, Any], output: Path, source: Path,
            fit_inputs: list[str], agm_tool: Path | str, retry: int,
            source_hashes: dict[str, str]) -> dict[str, Any]:
    output.mkdir(parents=True, exist_ok=True)
    save_json(output / "fit_config.json", config)
    for name in fit_inputs:
        shutil.copy2(source / name, output / name)

    prefix = "\n".join([
        f"set SEED {config['Seed']}",
        f"set RESULT_DIR {{{tcl_path(output)}}}",
        "set QUARTUS_SDC true",
        f"set RETRY {retry}",
        "set MODE NATIVE",
        "set FLOW ALL",
        f"set FITTING {config['Fitting']}",
        f"set EFFORT {config['Effort']}",
        f"set HOLDX {config['HoldX']}",
        f"set SKEW {config['Skew']}",
        f"set SKOPE {config['Skope']}",
        f"set TUNING {config['Tuning']}",
        'puts "BATCH FIT: SEED=$SEED RETRY=$RETRY SKEW=$SKEW HOLDX=$HOLDX FITTING=$FITTING EFFORT=$EFFORT SKOPE=$SKOPE TUNING=$TUNING"',
        "",
    ])
    af_run = source / "af_run.tcl"
    (output / "af_run.tcl").write_text(prefix + af_run.read_text(encoding="utf-8") , encoding="utf-8")

    command = command_for_agm(agm_tool, retry)
    completed = subprocess.run(command, cwd=windows_path(output), capture_output=True, text=True, errors="replace")
    stdout = completed.stdout or ""
    stderr = completed.stderr or ""
    (output / "fit.stdout.log").write_text(stdout, encoding="utf-8")
    (output / "fit.stderr.log").write_text(stderr, encoding="utf-8")
    console = stdout + "\n" + stderr
    (output / "console.log").write_text(console, encoding="utf-8")

    fmax = read_report(output, "fmax.rpt")
    setup = read_report(output, "setup_summary.rpt")
    hold = read_report(output, "hold_summary.rpt")
    clocks: dict[str, float] = {}
    constraints: dict[str, float] = {}
    for match in re.finditer(r"User constraint:\s*([0-9.]+)MHz, Fmax:\s*([0-9.]+)MHz, Clock:\s*([^\r\n]+)", fmax):
        clock = match.group(3).strip()
        constraints[clock] = float(match.group(1))
        clocks[clock] = float(match.group(2))
    sysclk = clocks.get("pll_inst|clkout0")
    setup_slack = read_number(setup, r"Worst setup:\s*([-0-9.]+), with clock pll_inst\|clkout0")
    hold_slack = read_number(hold, r"Worst\s+hold:\s*([-0-9.]+), with clock pll_inst\|clkout0")
    negative_slacks = [float(match.group(1)) for match in re.finditer(
        r"(?:Slack:|Worst\s+(?:setup|hold):)\s*([-0-9.]+)", setup + hold
    ) if float(match.group(1)) < 0]
    totals = list(re.finditer(r"Total (\d+) fatals, (\d+) errors, (\d+) warnings", console))
    errors = (int(totals[-1].group(1)) + int(totals[-1].group(2))) if totals else None
    routes = list(re.finditer(r"iter = .*?overflow#\s*:\s*(\d+), conflict#\s*:\s*(\d+)", console, re.S))
    route = routes[-1] if routes else None
    route_clean = bool(route and int(route.group(1)) == 0 and int(route.group(2)) == 0)
    clocks_pass = sysclk is not None and sysclk >= 160 and constraints.get("pll_inst|clkout0") == 160
    for camera in range(3):
        name = f"dvp{camera}_pclk"
        clocks_pass = clocks_pass and name in clocks and clocks[name] >= 14
    netlist = output / "board.vqm"
    netlist_match = netlist.is_file() and digest(netlist) == source_hashes.get("board.vqm")
    if not netlist_match:
        status = "INPUT_CHANGED"
    elif completed.returncode != 0 or (errors is not None and errors > 0):
        status = "TOOL_ERROR"
    elif not fmax or not setup or not hold or errors is None:
        status = "INCOMPLETE"
    elif not route_clean:
        status = "ROUTE_FAIL"
    elif (not clocks_pass or setup_slack is None or hold_slack is None or
          setup_slack < 0 or hold_slack < 0 or negative_slacks):
        status = "TIMING_FAIL"
    elif not (output / "board.bin").is_file():
        status = "NO_BINARY"
    else:
        status = "PASS"

    binary = output / "board.bin"
    result = {
        "Name": config["Name"], "Seed": config["Seed"], "Skew": config["Skew"],
        "Fitting": config["Fitting"], "Effort": config["Effort"], "HoldX": config["HoldX"],
        "Skope": config["Skope"], "Tuning": config["Tuning"], "Retry": retry,
        "Jobs": int(os.environ.get("FIT_BATCH_JOBS", "0")),
        "AffinityMask": "",
        "SysclkMHz": sysclk, "SetupSlackNs": setup_slack, "HoldSlackNs": hold_slack,
        "Status": status, "ExitCode": completed.returncode, "ToolErrors": errors,
        "FinalOverflow": int(route.group(1)) if route else None,
        "FinalConflict": int(route.group(2)) if route else None,
        "LogicSlices": read_number(console, r"Logic\s+Slices\s*:\s*(\d+)/(\d+)"),
        "Clocks": clocks, "NetlistVerified": netlist_match,
        "BinarySha256": digest(binary) if binary.is_file() else None,
        "ResultDirectory": str(output),
    }
    save_json(output / "summary.json", result)
    return result


def write_csv(path: Path, results: list[dict[str, Any]]) -> None:
    fields = [
        "Name", "Seed", "Skew", "Fitting", "Effort", "HoldX", "Skope", "Tuning",
        "Retry", "Jobs", "AffinityMask", "SysclkMHz", "SetupSlackNs", "HoldSlackNs",
        "Status", "ExitCode", "ToolErrors", "FinalOverflow", "FinalConflict",
        "LogicSlices", "NetlistVerified", "BinarySha256", "ResultDirectory",
    ]
    with path.open("w", newline="", encoding="utf-8") as stream:
        writer = csv.DictWriter(stream, fieldnames=fields)
        writer.writeheader()
        for result in sorted(results, key=lambda item: item.get("SysclkMHz") or -1, reverse=True):
            writer.writerow({field: result.get(field) for field in fields})


def main() -> int:
    parser = argparse.ArgumentParser(description="Run explicit concurrent AGM timing fits")
    parser.add_argument("--jobs", type=int, default=6)
    parser.add_argument("--count", type=int, default=36)
    parser.add_argument("--retry", type=int, default=3)
    parser.add_argument("--batch-tag", default="")
    parser.add_argument("--map-directory", default="")
    parser.add_argument("--regression-log", required=True)
    parser.add_argument("--agm-tool", default="")
    args = parser.parse_args()
    if not 1 <= args.jobs <= 8 or not 1 <= args.count <= 48 or not 0 <= args.retry <= 100:
        die("jobs/count/retry are outside their allowed ranges")
    configs = configurations()
    if args.count > len(configs):
        die(f"requested count={args.count}, but the experiment matrix contains only {len(configs)} configurations")
    configs = configs[:args.count]
    tag = args.batch_tag or datetime.now().strftime("%Y%m%d_%H%M%S")
    if not re.match(r"^[A-Za-z0-9_-]+$", tag):
        die("invalid batch tag")
    result_root = LOGIC / "build" / f"timing_batch_{tag}"
    if result_root.exists():
        die(f"batch result directory already exists: {result_root}; choose another batch tag")

    regression_log = normalize_path(args.regression_log)
    if "REGRESSION PASS:" not in regression_log.read_text(encoding="utf-8", errors="replace"):
        die("a passing regression log is required")
    map_dir = normalize_path(args.map_directory) if args.map_directory else LOGIC
    manifest_path = map_dir / "build" / "mapping_manifest.json"
    if not manifest_path.is_file():
        die(f"mapping manifest was not found: {manifest_path}")
    mapping = json.loads(manifest_path.read_text(encoding="utf-8"))
    for input_file in mapping["inputs"]:
        input_path = normalize_path(input_file["path"], map_dir)
        if digest(input_path) != input_file["sha256"]:
            die(f"mapped input changed: {input_path}")

    result_root.mkdir(parents=True)
    source = result_root / "inputs"
    source.mkdir()
    copy_source = ["board.vqm", "board.proj", "board.sdc", "board.vex", "board.asf", "board.pre.asf", "board.post.asf", "af_ip.tcl", "af_run.tcl"]
    shutil.copy2(map_dir / "board.vqm", source / "board.vqm")
    shutil.copy2(manifest_path, source / "mapping_manifest.json")
    shutil.copy2(map_dir / "alta_logs" / "map.log", source / "source_map.log")
    shutil.copy2(regression_log, source / "regression.log")
    for name in copy_source:
        if not (LOGIC / name).is_file():
            die(f"fit input was not found: {LOGIC / name}")
        shutil.copy2(LOGIC / name, source / name)
    source_hashes = {path.name: digest(path) for path in source.iterdir() if path.is_file()}
    save_json(result_root / "batch_manifest.json", {
        "CreatedAtUtc": datetime.now(timezone.utc).isoformat(),
        "Workspace": str(WORKSPACE), "Jobs": args.jobs, "Count": args.count,
        "Retry": args.retry, "AffinityMask": "",
        "MapDirectory": str(map_dir), "InputSha256": source_hashes,
        "SourcesVerified": True, "SysclkTargetMHz": 160, "PclkTargetMHz": 14,
        "AgmToolPath": args.agm_tool or os.environ.get("AGM_TOOL_PATH", ""),
        "Configurations": configs,
    })

    agm_tool = resolve_agm(args.agm_tool)
    fit_inputs = ["board.vqm", "board.proj", "board.sdc", "board.vex", "board.asf", "board.pre.asf", "board.post.asf", "af_ip.tcl"]
    os.environ["FIT_BATCH_JOBS"] = str(args.jobs)
    results: list[dict[str, Any]] = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=args.jobs) as executor:
        futures = []
        for config in configs:
            output = result_root / config["Name"]
            futures.append(executor.submit(run_fit, config, output, source, fit_inputs, agm_tool, args.retry, source_hashes))
        for future in concurrent.futures.as_completed(futures):
            result = future.result()
            results.append(result)
            print(f"Completed {result['Name']}: {result['Status']}, SYSCLK={result['SysclkMHz']}, setup={result['SetupSlackNs']}, hold={result['HoldSlackNs']}, errors={result['ToolErrors']}")

    summary_path = result_root / "batch_summary.csv"
    write_csv(summary_path, results)
    print(f"Batch results: {result_root}")
    print(f"Summary: {summary_path}")
    return 0 if any(result["Status"] == "PASS" for result in results) else 2


if __name__ == "__main__":
    raise SystemExit(main())
