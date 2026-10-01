"""Time already compiled codec workloads; never compile or extract SDK sources.

One untimed warm-up precedes three measured runs of each workload by default.
Use --side baseline while the native build is in progress, then --side new;
both invocations update the same report and preserve the original source hashes.
"""

import argparse
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import shutil
import statistics
import subprocess
import sys
import time


ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'scripts/lib'))
from tool_discovery import configure_ucrt

MIGRATION = ROOT / "logic/build/verilator_migration"
UNIT_NAMES = ("med", "quant", "entropy", "ahb", "ag32", "ram")
BASELINE_FILES = {
    "med": "med_predictor/tb_med_predictor.vvp",
    "quant": "dpcm_quant/tb_dpcm_quant.vvp",
    "entropy": "entropy3/tb_entropy3.vvp",
    "ahb": "ahb_pipeline/tb_ahb_pipeline.vvp",
    "ag32": "ag32_ahb/tb_ahb_pipeline_ag32.vvp",
}
NOTES = [
    "Execution only: no compiler, SDK extraction, fixture generation, tracing or coverage flags are invoked.",
    "Cold and incremental build timings belong to the separate Verilator runner report.",
    "Paired totals include MED, quantization, entropy, AHB, AG32 and the three MAIN phases at 160 MHz.",
    "The native RAM bench has no matching compiled workload in the recorded baseline directory by default; its time is separate.",
    "Both entropy sides use stored image fixtures; MAIN uses two frames per camera and the same three phase settings.",
    "New unit benches add reset cases and entropy count/length/end combinations; the new SDK bench adds checks. Workloads are comparable, not instruction-identical.",
    "Legacy benches contain fixed SV seeds; native benches use --seed. Random streams are not identical between simulators.",
    "MED X-contamination checks require the separate four-state simulator gate; two-state native timing is not a replacement for that gate.",
    "Timings include process startup and stdout capture. Other simultaneous builds can affect runtime comparisons.",
    "Baseline source hashes are captured at first report creation and preserved across later runs; compiled-artifact hashes identify the actual timed programs.",
]


def timestamp():
    return datetime.now(timezone.utc).isoformat()


def sha256(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def hashes(paths):
    result = {}
    for path in sorted(set(paths)):
        if not path.is_file():
            continue
        try:
            name = path.relative_to(ROOT).as_posix()
        except ValueError:
            name = path.as_posix()
        result[name] = sha256(path)
    return result


def source_snapshot():
    paths = list((ROOT / "logic/rtl").glob("*.sv"))
    paths += list((ROOT / "logic/sim").glob("*.sv"))
    paths += list((ROOT / "logic/sim").glob("*.py"))
    paths += list((ROOT / "logic/sim").glob("*.js"))
    paths += list((ROOT / "scripts").glob("*.sh"))
    paths += list((ROOT / "scripts/test").glob("*.sh"))
    paths += list((ROOT / "scripts/lib").glob("*.sh"))
    return {"captured_at": timestamp(), "sha256": hashes(paths)}


def save_report(path, report):
    path.parent.mkdir(parents=True, exist_ok=True)
    # Retain an intact previous report if interrupted while serializing.
    temporary = path.with_suffix(path.suffix + ".tmp")
    temporary.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    temporary.replace(path)


def fixture_directory(directory, names):
    for name in names:
        if not (directory / name).is_file():
            raise RuntimeError(f"missing fixture: {directory / name}")
    return directory.as_posix()


def workloads(args, side):
    result = {}
    if side == "baseline":
        vvp = args.vvp or shutil.which("vvp")
        if not vvp:
            raise RuntimeError("vvp is unavailable; supply --vvp")
        for name, relative in BASELINE_FILES.items():
            artifact = args.baseline / relative
            command = [str(vvp), artifact.as_posix()]
            if name == "entropy":
                directory = fixture_directory(args.baseline / "entropy3/fixtures", ("codes.hex", "packed.hex", "counts.hex"))
                command.append(f"+FIXTURE_DIR={directory}")
            result[name] = (artifact, command)
        if args.baseline_ram:
            result["ram"] = (args.baseline_ram, [str(vvp), args.baseline_ram.as_posix()])
        for phase in range(3):
            artifact = args.baseline / f"main_pipeline/tb_main_pipeline_160_{phase}.vvp"
            names = tuple(f"{stem}{cam}.hex" for cam in range(3) for stem in ("image", "res", "words")) + ("counts.hex",)
            directory = fixture_directory(args.baseline / "pipeline3", names)
            result[f"main_160_{phase}"] = (artifact, [str(vvp), artifact.as_posix(), f"+FIXTURE_DIR={directory}"])
    else:
        for name in (*UNIT_NAMES, "main_160_0", "main_160_1", "main_160_2"):
            bench = "main" if name.startswith("main_") else name
            artifact = args.new / (f"test_{bench}" + (".exe" if os.name == "nt" else ""))
            command = [artifact.as_posix(), "--seed", str(args.seed)]
            if bench == "entropy":
                directory = fixture_directory(args.new_fixtures / "entropy", ("codes.hex", "packed.hex", "counts.hex"))
                command += ["--fixture-dir", directory]
            elif bench == "main":
                names = tuple(f"{stem}{cam}.hex" for cam in range(3) for stem in ("image", "res", "words")) + ("counts.hex",)
                directory = fixture_directory(args.new_fixtures / "pipeline", names)
                command += ["--fixture-dir", directory, "--main-clock-mhz", "160", "--phase", name[-1]]
            result[name] = (artifact, command)
    for name, (artifact, _) in result.items():
        if not artifact.is_file():
            raise RuntimeError(f"{side} {name}: missing compiled workload {artifact}")
    return result


def execute(command, timeout):
    start = time.perf_counter()
    process = subprocess.run(command, cwd=ROOT, capture_output=True, text=True, errors="replace", timeout=timeout)
    elapsed = time.perf_counter() - start
    output = process.stdout + process.stderr
    if process.returncode != 0 or "PASS" not in output:
        raise RuntimeError(f"execution failed ({process.returncode}): {' '.join(command)}\n{output[-6000:]}")
    return elapsed, output


def aggregate(tests):
    names = list(tests)
    main_names = [name for name in names if name.startswith("main_")]
    paired_names = [name for name in names if name != "ram"]

    def totals(group):
        if not group:
            return None
        size = min(len(tests[name]["runs_seconds"]) for name in group)
        runs = [sum(tests[name]["runs_seconds"][i] for name in group) for i in range(size)]
        return {
            "workloads": group,
            "runs_seconds": runs,
            "median_seconds": statistics.median(runs),
            "sum_of_workload_medians_seconds": sum(tests[name]["median_seconds"] for name in group),
        }

    return {"main_phases": totals(main_names), "paired_suite": totals(paired_names), "all_executions": totals(names)}


def comparisons(report):
    baseline = report["results"].get("baseline", {}).get("tests", {})
    native = report["results"].get("new", {}).get("tests", {})
    result = {"workloads": {}, "ram_paired": "ram" in baseline and "ram" in native}
    for name in sorted(set(baseline) | set(native)):
        old = baseline.get(name, {}).get("median_seconds")
        new = native.get(name, {}).get("median_seconds")
        result["workloads"][name] = {
            "baseline_median_seconds": old,
            "new_median_seconds": new,
            "speedup": old / new if old is not None and new else None,
        }
    for group in ("main_phases", "paired_suite"):
        old = report["results"].get("baseline", {}).get("aggregate", {}).get(group)
        new = report["results"].get("new", {}).get("aggregate", {}).get(group)
        if old and new and set(old["workloads"]) == set(new["workloads"]):
            result[group] = {"baseline_median_seconds": old["median_seconds"],
                             "new_median_seconds": new["median_seconds"],
                             "speedup": old["median_seconds"] / new["median_seconds"]}
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline", type=Path, default=MIGRATION / "baseline")
    parser.add_argument("--new", type=Path, default=MIGRATION / "new/verilator/normal")
    parser.add_argument("--new-fixtures", type=Path, default=MIGRATION / "new/fixtures")
    parser.add_argument("--report", type=Path, default=MIGRATION / "benchmark.json")
    parser.add_argument("--side", choices=("baseline", "new", "both"), default="both")
    parser.add_argument("--snapshot-only", action="store_true")
    parser.add_argument("--resume", action="store_true", help="retain completed measurements with identical settings/artifacts")
    parser.add_argument("--baseline-ram", type=Path, help="optional existing matching RAM vvp; no automatic historical substitution")
    parser.add_argument("--vvp", help="path to the existing vvp interpreter")
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--runs", type=int, default=3)
    parser.add_argument("--warmups", type=int, default=1)
    parser.add_argument("--timeout", type=float, default=300)
    args = parser.parse_args()
    if args.runs < 1 or args.warmups < 0 or args.timeout <= 0:
        parser.error("runs and timeout must be positive; warmups must be nonnegative")
    for name in ("baseline", "new", "new_fixtures", "report", "baseline_ram"):
        value = getattr(args, name)
        if value is not None:
            setattr(args, name, value.resolve())
    configure_ucrt(os.environ, required=os.name == 'nt' and args.side != 'baseline'
                   and not args.snapshot_only)
    report = json.loads(args.report.read_text(encoding="utf-8")) if args.report.exists() else {}
    report.setdefault("schema_version", 1)
    if "baseline_sources" not in report:
        report["baseline_sources"] = source_snapshot()
    if "baseline_inputs_sha256" not in report:
        report["baseline_inputs_sha256"] = hashes(args.baseline.rglob("*"))
    report.setdefault("results", {})
    locations = {"baseline": str(args.baseline), "new": str(args.new), "new_fixtures": str(args.new_fixtures)}
    if "locations" in report and report["locations"] != locations:
        raise RuntimeError("report belongs to different input directories; use a different --report")
    report["locations"] = locations
    report["notes"] = NOTES
    report["execution_only"] = True
    report["updated_at"] = timestamp()
    save_report(args.report, report)
    if args.snapshot_only:
        print(f"Baseline source and compiled-input hashes preserved in {args.report}")
        return
    sides = ("baseline", "new") if args.side == "both" else (args.side,)
    for side in sides:
        try:
            selected = workloads(args, side)
            result = report['results'].get(side) if args.resume else None
            if result:
                expected_seed = args.seed if side == 'new' else 'fixed in compiled SV'
                if (result['runs'], result['warmups'], result['seed']) != (args.runs, args.warmups, expected_seed):
                    raise RuntimeError('resume settings differ from saved measurements')
                result['status'] = 'running'
                result.setdefault('resumed_at', []).append(timestamp())
            else:
                result = {"status": "running", "started_at": timestamp(), "runs": args.runs,
                          "warmups": args.warmups, "seed": args.seed if side == "new" else "fixed in compiled SV",
                          "tests": {}}
            report["results"][side] = result
            save_report(args.report, report)
            for name, (artifact, command) in selected.items():
                if name in result['tests']:
                    saved = result['tests'][name]
                    if saved['artifact_sha256'] != sha256(artifact) or saved['command'] != command:
                        raise RuntimeError(f'resume input changed for {name}')
                    print(f'[benchmark] {side} {name}: retained completed measurement', flush=True)
                    continue
                print(f"[benchmark] {side} {name}: {args.warmups} warm-up + {args.runs} measured runs", flush=True)
                for _ in range(args.warmups):
                    execute(command, args.timeout)
                runs = []
                output = ""
                artifact_hash = sha256(artifact)
                for _ in range(args.runs):
                    elapsed, output = execute(command, args.timeout)
                    runs.append(elapsed)
                if sha256(artifact) != artifact_hash:
                    raise RuntimeError(f"compiled artifact changed during timing: {artifact}")
                result["tests"][name] = {"command": command, "artifact_sha256": artifact_hash,
                                         "runs_seconds": runs, "median_seconds": statistics.median(runs),
                                         "last_output": output}
                result["aggregate"] = aggregate(result["tests"])
                report["comparison"] = comparisons(report)
                save_report(args.report, report)
                print(f"[benchmark] {side} {name}: {statistics.median(runs):.6f} s median", flush=True)
            result["status"] = "complete"
            result["completed_at"] = timestamp()
        except (RuntimeError, OSError, subprocess.TimeoutExpired) as error:
            report["results"].setdefault(side, {})["status"] = "failed"
            report["results"][side]["error"] = str(error)
            save_report(args.report, report)
            raise
        report["comparison"] = comparisons(report)
        report["updated_at"] = timestamp()
        save_report(args.report, report)
    print(f"Execution benchmark saved: {args.report}")


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, OSError, ValueError, subprocess.TimeoutExpired) as error:
        print(f"BENCHMARK FAIL: {error}", file=sys.stderr)
        sys.exit(1)
