"""Verify native monitors reject three isolated faults in generated source copies.

Run with the same UCRT64 toolchain as scripts/lib/verilator_runner.py. Builds,
fixtures, copied sources, logs and result.json stay under logic/build. Every
invocation retains a new run directory; no authoritative source is rewritten.
Configure/build failures, runtime timeouts and unrelated diagnostics are errors,
never successful negative controls. Passing originals are required first.
"""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import time


ROOT = Path(__file__).resolve().parents[2]
BUILD_ROOT = ROOT / "logic/build"
SIM_DIR = ROOT / "logic/sim/verilator"
RTL_DIR = ROOT / "logic/rtl"
RAM_MODEL = SIM_DIR / "alta_ram9k_verilator.sv"

# Durable static mapping of the retired TB_MAIN_PIPELINE's six monitors, plus
# the approved all-control AHB extension. No legacy SV file is needed at runtime.
PROBES = {
    "med_context": {
        "med_sample": "dut.dpcm.lbuf_valid",
        "med_sel": "dut.dpcm.sel1",
        "context_commit": "dut.dpcm.dpcm_valid",
        "commit_sel": "dut.dpcm.sel3",
        "med_a": "dut.dpcm.med_predictor.a",
        "x_recon": "dut.dpcm.x_recon",
    },
    "live_slots": {
        "live_use": "dut.dpcm.med_valid",
        "live_sel": "dut.dpcm.sel2",
        "cdc_load[cam]": (
            "slot_pixel.req_valid != dut.dpcm.cdc_instances[cam].cdc.req_ff2"
        ),
        "slot_pixel": "dut.dpcm.cdc_instances[cam].cdc.pixel_sync",
    },
    "linebuffer": {
        "line_read_en": "dut.line_read.rw_en",
        "line_read_addr": "dut.line_read.addr",
        "line_write_en": "dut.line_write.rw_en",
        "line_write_addr": "dut.line_write.addr",
    },
    "residuals": {
        "residual_valid": "dut.residual.valid",
        "residual_frame_end": "dut.residual.frame_end",
        "residual_sel": "dut.residual.sel",
        "residual_q": "dut.residual.res_q",
    },
    "ahb": {
        "packed_valid": "dut.packed_word.valid",
        "hsel": "slave_ahb_hsel",
        "hready": "slave_ahb_hready",
        "hwrite": "slave_ahb_hwrite",
        "htrans": "slave_ahb_htrans",
        "hsize": "slave_ahb_hsize",
        "hburst": "slave_ahb_hburst",
        "haddr": "slave_ahb_haddr",
        "hwdata": "slave_ahb_hwdata",
    },
    "interrupts": {
        **{f"ints[{cam}]": f"cambuf_int{cam}_in" for cam in range(3)},
        **{f"frames[{cam}]": f"cam_frame_end{cam}_in" for cam in range(3)},
    },
}

# Extra observability is required at the wrapper boundary, not in C++ checks.
READ_ONLY_PROBES = {
    "capture_cdc": {
        "capture_req[cam]": "dut.pixels[cam].req_valid",
        "capture_data[cam]": "dut.pixels[cam].data",
        "capture_x[cam]": "dut.pixels[cam].x",
        "capture_yeq0[cam]": "dut.pixels[cam].yeq0",
        "capture_frame_end[cam]": "dut.pixels[cam].frame_end",
        "cdc_req[cam]": "dut.dpcm.cdc_instances[cam].cdc.pixel.req_valid",
        "cdc_req_ff1[cam]": "dut.dpcm.cdc_instances[cam].cdc.req_ff1",
        "cdc_req_ff2[cam]": "dut.dpcm.cdc_instances[cam].cdc.req_ff2",
        "cdc_req_sync[cam]": "slot_pixel.req_valid",
        "cdc_data[cam]": "slot_pixel.data",
        "cdc_x[cam]": "slot_pixel.x",
        "cdc_yeq0[cam]": "slot_pixel.yeq0",
        "cdc_frame_end[cam]": "slot_pixel.frame_end",
    },
    "packed_packet": {
        "packed_data": "dut.packed_word.d",
        "packed_sel": "dut.packed_word.sel",
        "packed_frame_end": "dut.packed_word.frame_end",
    },
    "fifo_ownership": {
        "fifo_wr_ptr": "dut.ahb_ctrl.wr_ptr",
        "fifo_rd_ptr": "dut.ahb_ctrl.rd_ptr",
        "fifo_pending_valid": (
            "{dut.ahb_ctrl.pending_valid2, dut.ahb_ctrl.pending_valid1, dut.ahb_ctrl.pending_valid0}"
        ),
        "fifo_enqueue_valid": "dut.ahb_ctrl.enqueue_valid",
        "fifo_read_wait0": "dut.ahb_ctrl.read_wait0",
        "fifo_read_wait1": "dut.ahb_ctrl.read_wait1",
        "fifo_read_delivery": "dut.ahb_ctrl.read_delivery",
        "fifo_fetch_valid": "dut.ahb_ctrl.fetch_valid",
        "fifo_dispatch_valid": "dut.ahb_ctrl.dispatch_valid",
        "fifo_command_valid": "dut.ahb_ctrl.command_valid",
        "fifo_bus_state": "dut.ahb_ctrl.bus_state",
        "fifo_reset_clean": (
            "fifo_wr_ptr == 0 && fifo_rd_ptr == 0 && fifo_pending_valid == 0 && !fifo_enqueue_valid && "
            "!fifo_read_wait0 && !fifo_read_wait1 && !fifo_read_delivery && "
            "!fifo_fetch_valid && !fifo_dispatch_valid && !fifo_command_valid && "
            "fifo_bus_state == 0 && ints == 0 && frames == 0"
        ),
    },
}

CASES = {
    "main_bypass": {
        "target": "main",
        "diagnostic": (
            r"^TB_MAIN_PIPELINE FAIL: MED sampled stale previous-pixel context"
            r" at SYSCLK cycle \d+$"
        ),
    },
    "quant_ram_latency": {
        "target": "quant",
        "diagnostic": (
            r"^FAIL QUANT: QUANT after input \d+: "
            r"(?:signed residual mismatch|reconstruction/tag mismatch)$"
        ),
    },
    "ahb_payload": {
        "target": "ahb",
        "diagnostic": (
            r"^TB_AHB_PIPELINE FAIL: AHB payload/lane mismatch"
            r" camera=\d+ index=\d+ cycle=\d+$"
        ),
    },
}

PASS_MARKERS = {
    "main": "TB_MAIN_PIPELINE PASS:",
    "quant": "PASS QUANT:",
    "ahb": "TB_AHB_PIPELINE PASS:",
}


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def compact(text):
    return re.sub(r"\s+", "", text)


def audit_main_probes():
    """Source-mapping audit, not a claim of Verilator code-coverage metrics."""
    wrapper = (SIM_DIR / "main_wrapper.sv").read_text()
    cpp = (SIM_DIR / "test_main.cpp").read_text()
    missing = []
    assignments = {
        compact(name): compact(expression)
        for name, expression in re.findall(r"\bassign\s+([^=;]+)=([^;]+);", wrapper)
    }
    header = wrapper.split(");", 1)[0]
    declarations = re.split(r"\b(input|output)\b", header)
    output_text = " ".join(
        declarations[i + 1] for i in range(1, len(declarations) - 1, 2)
        if declarations[i] == "output"
    )
    for group, mapping in {**PROBES, **READ_ONLY_PROBES}.items():
        for probe, source in mapping.items():
            if group in READ_ONLY_PROBES or source.startswith("dut.") or probe == "cdc_load[cam]":
                if assignments.get(compact(probe)) != compact(source):
                    missing.append(f"{group}: {probe} <- {source}")
            elif f".{source}({probe})" not in compact(wrapper):
                missing.append(f"{group}: MAIN port {source} -> {probe}")
            base = probe.split("[", 1)[0]
            if base == "slot_pixel":
                continue  # Local packed adapter feeds the exported CDC predicate.
            if not re.search(rf"\b{base}\b", output_text):
                missing.append(f"{group}: {base} is not an explicit output")
            if group in PROBES and not re.search(rf"\bmodel\.{base}\b", cpp):
                missing.append(f"{group}: {base} is not consumed in C++")

    # Also verify monitor sequencing and retained final goldens in the source.
    pre = re.search(r"void monitor_pre_edge\(\)\s*\{(.*?)\n    \}", cpp, re.S)
    expected_order = ["med_context", "live_slots", "linebuffer", "residuals", "ahb"]
    actual_order = re.findall(r"monitor_(\w+)\(\);", pre.group(1)) if pre else []
    if actual_order != expected_order:
        missing.append("pre-edge monitor order")
    ordering = {
        "MED sample before old commit retirement": (
            "camera.context_pending = true;", "cameras[model.commit_sel].context_pending = false;"
        ),
        "live consumption before CDC capture": (
            "camera.live_active = false;", "camera.live_active = true;"
        ),
        "physical writeback before new read": (
            "if (model.line_write_en)", "if (model.line_read_en)"
        ),
        "old AHB completion before new address": ("if (pending)", "pending = (model.htrans"),
        "pre-edge probes before clock batch": ("monitor_pre_edge();", "model.clk ^= 1;"),
    }
    for label, (first, second) in ordering.items():
        if first not in cpp or second not in cpp or cpp.index(first) >= cpp.index(second):
            missing.append(label)
    for marker in (
        "interrupt_delay_ps = 100;", "next_interrupt_check = time_ps + interrupt_delay_ps;",
        "monitor_interrupts();", "camera.residues == 2 * frame_pixels",
        "2 * fixtures[cam].words.size()", "!pending && produced == completed",
        "!camera.read_active", "!camera.live_active && !camera.context_pending",
        "model.hwrite == saved_write", "model.hsel == saved_sel", "model.hburst == saved_burst",
        "model.hready == model.ready", "model.hready == (model.ready ? 1U : saved_ready)",
        "saved_write = model.hwrite;", "saved_sel = model.hsel;",
        "saved_burst = model.hburst;", "saved_ready = model.hready;",
    ):
        if marker not in cpp:
            missing.append("post-edge/final check: " + marker)
    return {
        "kind": "static mapping and ordering audit; no legacy SV dependency",
        "groups": PROBES,
        "read_only_groups": READ_ONLY_PROBES,
        "mapping_sha256": hashlib.sha256(json.dumps(
            {"monitored": PROBES, "read_only": READ_ONLY_PROBES}, sort_keys=True
        ).encode()).hexdigest(),
        "wrapper_sha256": sha256(SIM_DIR / "main_wrapper.sv"),
        "cpp_sha256": sha256(SIM_DIR / "test_main.cpp"),
        "missing": missing,
    }


def replace_once(path, before, after):
    source = path.read_text()
    require(source.count(before) == 1, f"mutation anchor drift in {path.name}: {before!r}")
    original_hash = sha256(path)
    path.write_text(source.replace(before, after, 1), encoding="utf-8")
    return {"path": str(path), "before_sha256": original_hash, "after_sha256": sha256(path)}


def mutate(name, rtl, model):
    if name == "main_bypass":
        return replace_once(
            rtl / "spatial_dpcm.sv",
            ".a((dpcm_valid && sel3 == sel1) ? x_recon : a[sel1]),",
            ".a(a[sel1]),",
        )
    if name == "quant_ram_latency":
        # Remove the narrow port-A output FF from the observed RAM payload.
        # Valid/tag latency stays unchanged, so quant must catch misalignment.
        return replace_once(model, "assign DataOutA = out_a;", "assign DataOutA = read_a;")
    if name == "ahb_payload":
        path = rtl / "ahb_mem32_pipeline.sv"
        matches = re.findall(r"assign ahb\.hwdata\s*=\s*([^;]+);", path.read_text())
        require(len(matches) == 1, "AHB payload assignment anchor drift")
        expression = matches[0]
        return replace_once(
            path, expression + ";", "(" + expression + ") ^ 32'h00000001;"
        )
    raise RuntimeError("unknown mutation: " + name)


class Verification:
    def __init__(self, args, directory):
        self.args = args
        self.directory = directory
        self.logs = directory / "logs"
        self.logs.mkdir()
        self.environment = os.environ.copy()
        self.ucrt = Path(self.environment.get("UCRT64_BIN", "C:/msys64/ucrt64/bin"))
        if self.ucrt.is_dir():
            self.environment["PATH"] = str(self.ucrt) + os.pathsep + self.environment.get("PATH", "")
        self.tools = {}
        for name in ("cmake", "ninja", "g++", "verilator_bin"):
            self.tools[name] = shutil.which(name, path=self.environment.get("PATH"))
            require(self.tools[name], f"{name} missing from configured UCRT64 toolchain")
        self.report = {
            "passed": False, "seed": args.seed, "directory": str(directory),
            "tools": self.tools, "commands": [], "baseline": {}, "negative_controls": {},
        }

    def command(self, label, command, timeout, successful=True):
        command = list(map(str, command))
        log = self.logs / (label + ".log")
        print(f"[negative] {label}; log={log}", flush=True)
        entry = {"label": label, "argv": command, "log": str(log)}
        self.report["commands"].append(entry)
        start = time.monotonic()
        with log.open("w", encoding="utf-8") as output:
            try:
                process = subprocess.run(
                    command, cwd=ROOT, env=self.environment, stdout=output,
                    stderr=subprocess.STDOUT, timeout=timeout, check=False,
                )
            except subprocess.TimeoutExpired as error:
                entry["timed_out"] = True
                raise RuntimeError(f"{label} timed out; not a negative-control pass; see {log}") from error
        entry["seconds"] = time.monotonic() - start
        entry["returncode"] = process.returncode
        if successful and process.returncode != 0:
            tail = "\n".join(log.read_text(encoding="utf-8", errors="replace").splitlines()[-25:])
            raise RuntimeError(f"{label} failed ({process.returncode}); see {log}\n{tail}")
        return process.returncode, log

    def build(self, name, rtl, model, targets):
        build = self.directory / name / "build"
        command = [
            self.tools["cmake"], "-S", SIM_DIR, "-B", build, "-G", "Ninja",
            "-DCMAKE_BUILD_TYPE=Release", f"-DCMAKE_CXX_COMPILER={self.tools['g++']}",
            f"-DCMAKE_MAKE_PROGRAM={self.tools['ninja']}",
            f"-DVERILATOR_BIN={self.tools['verilator_bin']}",
            f"-DSIM_RTL_DIR={rtl.as_posix()}", f"-DSIM_RAM_MODEL={model.as_posix()}",
            "-DSIM_SDK_MODEL=", "-DSIM_TRACE=OFF", "-DSIM_COVERAGE=OFF",
            # Context time is the sole time source. MinGW cannot use the weak
            # optional sc_time_stamp symbol assumed by the legacy fallback.
            "-DCMAKE_CXX_FLAGS=-DVL_TIME_CONTEXT",
        ]
        if self.ucrt.is_dir():
            command.append(f"-Dverilator_DIR={(self.ucrt.parent / 'share/verilator').as_posix()}")
        self.command(name + ".configure", command, self.args.build_timeout)
        self.command(
            name + ".build",
            [self.tools["cmake"], "--build", build, "--parallel", self.args.jobs,
             "--target", *["test_" + target for target in targets]],
            self.args.build_timeout,
        )
        return build

    def run_bench(self, label, build, target, fixtures):
        executable = build / ("test_" + target + (".exe" if os.name == "nt" else ""))
        require(executable.is_file(), f"build did not produce {executable}")
        return self.command(
            label,
            [executable, "--seed", self.args.seed, "--fixture-dir", fixtures,
             "--main-clock-mhz", "160", "--phase", "2" if target == "main" else "0"],
            self.args.run_timeout, successful=False,
        )

    def verify(self):
        self.report["probe_coverage"] = audit_main_probes()
        missing = self.report["probe_coverage"]["missing"]
        require(not missing, "MAIN probe/ordering coverage missing: " + "; ".join(missing))
        print("[negative] MAIN static mapping: all six monitors and read-only groups covered; no missing probes", flush=True)

        # Freeze originals once so all three variants start from identical bytes.
        originals = [*sorted(RTL_DIR.rglob("*.sv")), RAM_MODEL]
        hashes = {str(path.relative_to(ROOT)): sha256(path) for path in originals}
        self.report["authoritative_sha256"] = hashes
        baseline_rtl = self.directory / "baseline" / "rtl"
        shutil.copytree(RTL_DIR, baseline_rtl)
        baseline_model = baseline_rtl.parent / RAM_MODEL.name
        shutil.copy2(RAM_MODEL, baseline_model)
        fixtures = self.directory / "fixtures"
        self.command(
            "fixtures", [sys.executable, ROOT / "logic/sim/export_pipeline_fixtures.py", ROOT, fixtures],
            self.args.build_timeout,
        )
        baseline_build = self.build("baseline", baseline_rtl, baseline_model, ["main", "quant", "ahb"])
        for target, marker in PASS_MARKERS.items():
            code, log = self.run_bench("baseline." + target, baseline_build, target, fixtures)
            text = log.read_text(encoding="utf-8", errors="replace")
            require(code == 0 and marker in text, f"unmodified {target} failed; see {log}")
            self.report["baseline"][target] = {"passed": True, "log": str(log)}
            print(f"[negative] original {target}: PASS", flush=True)

        for name, case in CASES.items():
            rtl = self.directory / name / "rtl"
            shutil.copytree(baseline_rtl, rtl)
            model = rtl.parent / RAM_MODEL.name
            shutil.copy2(baseline_model, model)
            entry = {"target": case["target"], "expected_diagnostic": case["diagnostic"]}
            self.report["negative_controls"][name] = entry
            entry["mutation"] = mutate(name, rtl, model)
            build = self.build(name, rtl, model, [case["target"]])
            code, log = self.run_bench(name + ".run", build, case["target"], fixtures)
            text = log.read_text(encoding="utf-8", errors="replace")
            diagnostic = re.search(case["diagnostic"], text, re.M)
            entry.update(returncode=code, log=str(log), passed=False)
            require(code != 0, f"{name} unexpectedly passed; see {log}")
            require(diagnostic, f"{name} failed without the required monitor diagnostic; see {log}\n{text[-3000:]}")
            require(PASS_MARKERS[case["target"]] not in text, f"{name} also emitted PASS; see {log}")
            entry.update(passed=True, diagnostic=diagnostic.group(0))
            print(f"[negative] {name}: caught {diagnostic.group(0)}", flush=True)

        current_hashes = {str(path.relative_to(ROOT)): sha256(path) for path in originals}
        self.report["authoritative_sources_unchanged"] = current_hashes == hashes
        require(current_hashes == hashes, "authoritative RTL/model sources changed during verification")
        self.report["passed"] = True


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-dir", type=Path, default=BUILD_ROOT / "sim/verilator_negative")
    parser.add_argument("--seed", type=int, default=4259)
    parser.add_argument("--jobs", type=int, default=4)
    parser.add_argument("--run-timeout", type=int, default=60, help="seconds per simulator")
    parser.add_argument("--build-timeout", type=int, default=600, help="seconds per configure/build/export")
    args = parser.parse_args()
    require(0 <= args.seed <= 0xFFFFFFFF, "seed must fit uint32")
    require(args.jobs > 0 and args.run_timeout > 0 and args.build_timeout > 0, "jobs/timeouts must be positive")
    output = args.output_dir.resolve()
    require(output.is_relative_to(BUILD_ROOT.resolve()), "output directory must stay under logic/build")
    output.mkdir(parents=True, exist_ok=True)
    directory = Path(tempfile.mkdtemp(prefix="run_", dir=output))
    print(f"[negative] evidence directory: {directory}", flush=True)
    verification = Verification(args, directory)
    try:
        verification.verify()
    except Exception as error:
        verification.report["error"] = str(error)
        raise
    finally:
        report_path = directory / "result.json"
        report_path.write_text(json.dumps(verification.report, indent=2) + "\n", encoding="utf-8")
        print(f"[negative] report: {report_path}", flush=True)
    print("NEGATIVE CONTROL PASS: all three mutants rejected by their specific runtime monitors.", flush=True)


if __name__ == "__main__":
    try:
        main()
    except (OSError, RuntimeError, ValueError) as error:
        print(f"NEGATIVE CONTROL FAIL: {error}", file=sys.stderr)
        sys.exit(1)
