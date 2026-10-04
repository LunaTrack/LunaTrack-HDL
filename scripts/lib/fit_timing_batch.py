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
PROFILE_SCHEMA_VERSION = 1
MAX_RUNS = 48
PROFILE_NAME_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$")
PROFILE_SETTINGS = {
    "Fitting": {"timing", "timing_more"},
    "Effort": {"high", "highest"},
    "Skew": {"basic", "advanced", "aggressive", "boosted"},
    "HoldX": {"default", "aggressive"},
    "Skope": {"all"},
    "Tuning": {"sharpest"},
}
WINDOWS_RESERVED_NAMES = {
    "CON", "PRN", "AUX", "NUL",
    *(f"COM{number}" for number in range(1, 10)),
    *(f"LPT{number}" for number in range(1, 10)),
}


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


def _unique_json_object(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
    result: dict[str, Any] = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"duplicate JSON object key: {key}")
        result[key] = value
    return result


def _require_exact_keys(value: Any, expected: set[str], label: str) -> dict[str, Any]:
    if not isinstance(value, dict):
        raise ValueError(f"{label} must be a JSON object")
    actual = set(value)
    missing = expected - actual
    unknown = actual - expected
    if missing or unknown:
        details = []
        if missing:
            details.append("missing fields: " + ", ".join(sorted(missing)))
        if unknown:
            details.append("unknown fields: " + ", ".join(sorted(unknown)))
        raise ValueError(f"{label} has " + "; ".join(details))
    return value


def validate_profile_document(document: Any) -> list[dict[str, Any]]:
    """Validate the v1 profile schema and return full AGM configurations."""
    root = _require_exact_keys(document, {"version", "profiles"}, "profile document")
    if type(root["version"]) is not int or root["version"] != PROFILE_SCHEMA_VERSION:
        raise ValueError(f"profile version must be integer {PROFILE_SCHEMA_VERSION}")
    entries = root["profiles"]
    if not isinstance(entries, list) or not entries:
        raise ValueError("profiles must be a non-empty array")
    if len(entries) > MAX_RUNS:
        raise ValueError(f"profiles may contain at most {MAX_RUNS} entries")

    configurations_out: list[dict[str, Any]] = []
    names: set[str] = set()
    for index, raw_profile in enumerate(entries):
        label = f"profiles[{index}]"
        profile = _require_exact_keys(raw_profile, {"name", "seed", "settings"}, label)
        name = profile["name"]
        if not isinstance(name, str) or not PROFILE_NAME_RE.fullmatch(name):
            raise ValueError(f"{label}.name must contain only letters, digits, '_' or '-', and start with a letter or digit")
        if name.upper() in WINDOWS_RESERVED_NAMES:
            raise ValueError(f"{label}.name is a reserved Windows device name")
        folded_name = name.casefold()
        if folded_name == "inputs":
            raise ValueError(f"{label}.name is reserved for the batch input snapshot directory")
        if folded_name in names:
            raise ValueError(f"duplicate profile name: {name}")
        names.add(folded_name)

        seed = profile["seed"]
        if type(seed) is not int or not 0 <= seed <= 0x7FFFFFFF:
            raise ValueError(f"{label}.seed must be an integer from 0 to 2147483647 (booleans are not accepted)")

        settings = _require_exact_keys(profile["settings"], set(PROFILE_SETTINGS), f"{label}.settings")
        config = {"Name": name, "Seed": seed}
        for setting, allowed in PROFILE_SETTINGS.items():
            value = settings[setting]
            if not isinstance(value, str) or value not in allowed:
                choices = ", ".join(sorted(allowed))
                raise ValueError(f"{label}.settings.{setting} must be one of: {choices}")
            config[setting] = value
        configurations_out.append(config)
    return configurations_out


def load_profiles(path_value: str) -> tuple[list[dict[str, Any]], dict[str, Any]]:
    """Load profiles and preserve both their exact UTF-8 text and source hash."""
    path = normalize_path(path_value)
    if not path.is_file():
        raise ValueError(f"profiles file was not found: {path}")
    raw_bytes = path.read_bytes()
    try:
        raw_text = raw_bytes.decode("utf-8")
        document = json.loads(raw_text, object_pairs_hook=_unique_json_object)
    except (UnicodeDecodeError, json.JSONDecodeError) as error:
        raise ValueError(f"profiles file is not valid UTF-8 JSON: {path}: {error}") from None
    profiles = validate_profile_document(document)
    provenance = {
        "Path": str(path),
        "Sha256": hashlib.sha256(raw_bytes).hexdigest().upper(),
        "RawContent": raw_text,
        "Document": document,
    }
    return profiles, provenance


def select_configurations(profiles_path: str | None, count: int | None) -> tuple[list[dict[str, Any]], dict[str, Any] | None, str]:
    if profiles_path is not None:
        profiles, provenance = load_profiles(profiles_path)
        selected_count = len(profiles) if count is None else count
        source = "profiles-file"
    else:
        profiles = configurations()
        selected_count = 36 if count is None else count
        source = "legacy-default"
        provenance = None
    if not 1 <= selected_count <= MAX_RUNS:
        raise ValueError(f"count must be from 1 to {MAX_RUNS}")
    if selected_count > len(profiles):
        raise ValueError(f"requested count={selected_count}, but the selected profile set contains only {len(profiles)} configurations")
    return profiles[:selected_count], provenance, source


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
            source_hashes: dict[str, str], headless: bool = False) -> dict[str, Any]:
    output.mkdir(parents=True, exist_ok=True)
    fit_config = dict(config)
    fit_config["production_board_bin_untouched"] = headless
    fit_config["headless"] = headless
    save_json(output / "fit_config.json", fit_config)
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
    if not headless:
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
        status = "HEADLESS_PASS" if headless else "PASS"

    binary = output / "board.bin"
    result = {
        "Name": config["Name"], "Seed": config["Seed"], "Skew": config["Skew"],
        "Fitting": config["Fitting"], "Effort": config["Effort"], "HoldX": config["HoldX"],
        "Skope": config["Skope"], "Tuning": config["Tuning"], "Retry": retry,
        "Headless": headless,
        "QualificationMode": "headless" if headless else "production",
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


def write_csv(path: Path, results: list[dict[str, Any]],
              configurations_in_order: list[dict[str, Any]]) -> None:
    fields = [
        "Name", "Seed", "Skew", "Fitting", "Effort", "HoldX", "Skope", "Tuning",
        "Retry", "Headless", "QualificationMode", "Jobs", "AffinityMask", "SysclkMHz", "SetupSlackNs", "HoldSlackNs",
        "Status", "ExitCode", "ToolErrors", "FinalOverflow", "FinalConflict",
        "LogicSlices", "NetlistVerified", "BinarySha256", "ResultDirectory",
    ]
    configuration_rank = {config["Name"]: index
                          for index, config in enumerate(configurations_in_order)}
    with path.open("w", newline="", encoding="utf-8") as stream:
        writer = csv.DictWriter(stream, fieldnames=fields)
        writer.writeheader()
        for result in sorted(results, key=lambda item: configuration_rank[item["Name"]]):
            writer.writerow({field: result.get(field) for field in fields})


DESIGN_FIT_INPUTS = (
    "board.vqm", "board.proj", "board.sdc", "board.vex", "board.asf",
    "board.pre.asf", "board.post.asf",
)
GENERIC_FIT_INPUTS = ("af_ip.tcl", "af_run.tcl")


def collect_fit_input_sources(map_dir: Path, logic_dir: Path) -> dict[str, Path]:
    """Use every design-owned file from the selected map; fall back only for generic Tcl."""
    sources: dict[str, Path] = {}
    for name in DESIGN_FIT_INPUTS:
        path = map_dir / name
        if not path.is_file():
            raise ValueError(f"design fit input was not found in selected map directory: {path}")
        sources[name] = path
    for name in GENERIC_FIT_INPUTS:
        path = map_dir / name
        if not path.is_file():
            path = logic_dir / name
        if not path.is_file():
            raise ValueError(f"fit input was not found in selected map directory or logic directory: {name}")
        sources[name] = path
    return sources


def copy_fit_inputs(sources: dict[str, Path], destination: Path) -> None:
    for name, path in sources.items():
        shutil.copy2(path, destination / name)


def _profile_selection_record(source_name: str, configs: list[dict[str, Any]],
                              provenance: dict[str, Any] | None) -> dict[str, Any]:
    return {
        "Source": source_name,
        "ProfileFile": provenance["Path"] if provenance else None,
        "ProfileFileSha256": provenance["Sha256"] if provenance else None,
        "ResolvedProfileContent": provenance["Document"] if provenance else None,
        "OriginalProfileText": provenance["RawContent"] if provenance else None,
        "SelectedConfigurations": configs,
    }


def _validate_mapping_manifest(manifest_path: Path, map_dir: Path) -> dict[str, Any]:
    if not manifest_path.is_file():
        raise ValueError(f"mapping manifest was not found: {manifest_path}")
    try:
        mapping = json.loads(manifest_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise ValueError(f"mapping manifest is unreadable: {manifest_path}: {error}") from None
    if (not isinstance(mapping, dict) or not isinstance(mapping.get("inputs"), list)
            or not mapping["inputs"]):
        raise ValueError(f"mapping manifest has no valid inputs array: {manifest_path}")
    for index, input_file in enumerate(mapping["inputs"]):
        if not isinstance(input_file, dict) or not isinstance(input_file.get("path"), str) or not isinstance(input_file.get("sha256"), str):
            raise ValueError(f"mapping manifest inputs[{index}] has invalid path/hash fields")
        input_path = normalize_path(input_file["path"], map_dir)
        if not input_path.is_file() or digest(input_path).upper() != input_file["sha256"].upper():
            raise ValueError(f"mapped input changed or is missing: {input_path}")
    return mapping


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Run explicit concurrent AGM timing fits")
    parser.add_argument("--jobs", type=int, default=6)
    parser.add_argument("--count", type=int, default=None,
                        help="run the first N profiles; defaults to 36 without --profiles and all profiles with it")
    parser.add_argument("--profiles", default=None, help="JSON v1 profile file")
    parser.add_argument("--retry", type=int, default=3)
    parser.add_argument("--batch-tag", default="")
    parser.add_argument("--map-directory", default="")
    parser.add_argument("--regression-log", default="",
                        help="optional passing regression log; if supplied, requires REGRESSION PASS:")
    parser.add_argument("--agm-tool", default="")
    parser.add_argument("--headless", action="store_true",
                        help="require SYSCLK only and mark results isolated from the production board image")
    parser.add_argument("--dry-run", action="store_true",
                        help="validate and print selected profiles without checking map, regression, or AGM")
    args = parser.parse_args(argv)
    if not 1 <= args.jobs <= 8 or not 0 <= args.retry <= 100:
        die("jobs/retry are outside their allowed ranges")
    try:
        configs, profile_provenance, selection_source = select_configurations(
            args.profiles, args.count)
    except (OSError, ValueError) as error:
        die(str(error))

    tag = args.batch_tag or datetime.now().strftime("%Y%m%d_%H%M%S")
    if not re.fullmatch(r"[A-Za-z0-9_-]+", tag):
        die("invalid batch tag")
    if args.dry_run:
        print(json.dumps({
            "SelectionSource": selection_source,
            "Headless": args.headless,
            "ProfileFileSha256": profile_provenance["Sha256"] if profile_provenance else None,
            "Configurations": configs,
        }, indent=2))
        return 0

    regression_log = normalize_path(args.regression_log) if args.regression_log else None
    if regression_log is not None:
        if not regression_log.is_file():
            die(f"regression log was not found: {regression_log}")
        if "REGRESSION PASS:" not in regression_log.read_text(encoding="utf-8", errors="replace"):
            die("supplied regression log must contain REGRESSION PASS:")
    map_dir = normalize_path(args.map_directory) if args.map_directory else LOGIC.resolve()
    if not map_dir.is_dir():
        die(f"map directory was not found: {map_dir}")
    manifest_path = map_dir / "build" / "mapping_manifest.json"
    try:
        _validate_mapping_manifest(manifest_path, map_dir)
        fit_input_sources = collect_fit_input_sources(map_dir, LOGIC)
    except (OSError, ValueError) as error:
        die(str(error))
    map_log = map_dir / "alta_logs" / "map.log"
    if not map_log.is_file():
        die(f"map log was not found: {map_log}")

    result_root = LOGIC / "build" / f"timing_batch_{tag}"
    if result_root.exists():
        die(f"batch result directory already exists: {result_root}; choose another batch tag")
    try:
        agm_tool = resolve_agm(args.agm_tool)
    except SystemExit:
        raise

    # All configuration, source, regression, map, and tool checks above complete
    # before the result directory is created.
    result_root.mkdir(parents=True)
    source = result_root / "inputs"
    source.mkdir()
    copy_fit_inputs(fit_input_sources, source)
    shutil.copy2(manifest_path, source / "mapping_manifest.json")
    shutil.copy2(map_log, source / "source_map.log")
    if regression_log is not None:
        shutil.copy2(regression_log, source / "regression.log")
    source_hashes = {path.name: digest(path) for path in source.iterdir() if path.is_file()}
    fit_source_records = {
        name: {"Path": str(path), "Sha256": digest(source / name)}
        for name, path in fit_input_sources.items()
    }
    profile_selection = _profile_selection_record(selection_source, configs, profile_provenance)
    save_json(result_root / "batch_manifest.json", {
        "CreatedAtUtc": datetime.now(timezone.utc).isoformat(),
        "Workspace": str(WORKSPACE), "Jobs": args.jobs, "Count": len(configs),
        "Retry": args.retry, "AffinityMask": "",
        "MapDirectory": str(map_dir), "InputSha256": source_hashes,
        "FitInputSources": fit_source_records,
        "SourcesVerified": True, "SysclkTargetMHz": 160,
        "RegressionLogProvided": regression_log is not None,
        "RegressionLogVerified": regression_log is not None,
        "PclkTargetMHz": None if args.headless else 14,
        "Headless": args.headless,
        "QualificationMode": "headless" if args.headless else "production",
        "ProductionBoardBinUntouched": args.headless,
        "AgmToolPath": args.agm_tool or os.environ.get("AGM_TOOL_PATH", ""),
        "ProfileSelection": profile_selection,
        "Configurations": configs,
    })

    fit_inputs = list(DESIGN_FIT_INPUTS) + ["af_ip.tcl"]
    os.environ["FIT_BATCH_JOBS"] = str(args.jobs)
    results: list[dict[str, Any]] = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=args.jobs) as executor:
        futures = []
        for config in configs:
            output = result_root / config["Name"]
            futures.append(executor.submit(
                run_fit, config, output, source, fit_inputs, agm_tool,
                args.retry, source_hashes, args.headless))
        for future in concurrent.futures.as_completed(futures):
            result = future.result()
            results.append(result)
            print(f"Completed {result['Name']}: {result['Status']}, SYSCLK={result['SysclkMHz']}, setup={result['SetupSlackNs']}, hold={result['HoldSlackNs']}, errors={result['ToolErrors']}")

    summary_path = result_root / "batch_summary.csv"
    write_csv(summary_path, results, configs)
    print(f"Batch results: {result_root}")
    print(f"Summary: {summary_path}")
    accepted_status = "HEADLESS_PASS" if args.headless else "PASS"
    return 0 if any(result["Status"] == accepted_status for result in results) else 2


if __name__ == "__main__":
    raise SystemExit(main())
