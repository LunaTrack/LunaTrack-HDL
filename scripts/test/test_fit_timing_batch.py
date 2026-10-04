"""Profile validation, headless gates, and fit-input provenance without AGM."""
import contextlib
import csv
import hashlib
import io
import json
from pathlib import Path
import shutil
import sys
import unittest
import uuid
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib"))
import fit_timing_batch as batch


def profile(name="safe_seed", seed=7, **setting_changes):
    settings = {
        "Fitting": "timing_more", "Effort": "highest", "Skew": "boosted",
        "HoldX": "aggressive", "Skope": "all", "Tuning": "sharpest",
    }
    settings.update(setting_changes)
    return {"name": name, "seed": seed, "settings": settings}


def mock_agm_run(command, cwd, **_kwargs):
    output = Path(cwd)
    reports = output / "alta_db"
    reports.mkdir(exist_ok=True)
    (reports / "fmax.rpt").write_text(
        "User constraint: 160.000MHz, Fmax: 165.000MHz, Clock: pll_inst|clkout0\n",
        encoding="utf-8")
    (reports / "setup_summary.rpt").write_text(
        "Worst setup: 0.100, with clock pll_inst|clkout0\n", encoding="utf-8")
    (reports / "hold_summary.rpt").write_text(
        "Worst hold: 0.200, with clock pll_inst|clkout0\n", encoding="utf-8")
    (output / "board.bin").write_bytes(b"isolated test image")
    return batch.subprocess.CompletedProcess(
        command, 0,
        stdout="iter = 1/1, overflow# : 0, conflict# : 0\nTotal 0 fatals, 0 errors, 1 warnings\n",
        stderr="")


class FitProfileTests(unittest.TestCase):
    def setUp(self):
        workspace = Path(__file__).resolve().parents[2].resolve()
        build_area = workspace / "logic" / "build"
        build_area.mkdir(parents=True, exist_ok=True)
        self.root = build_area / f"fit-profiles-test-{uuid.uuid4().hex}"
        self.root.mkdir()
        self.addCleanup(self._cleanup_root, build_area.resolve())

    def _cleanup_root(self, workspace):
        resolved = self.root.resolve()
        if resolved.parent != workspace or not resolved.name.startswith("fit-profiles-test-"):
            raise RuntimeError(f"refusing to remove unexpected test directory: {resolved}")
        shutil.rmtree(resolved)

    def write_profiles(self, document, name="profiles.json"):
        path = self.root / name
        path.write_text(json.dumps(document, indent=2) + "\n", encoding="utf-8")
        return path

    def test_default_count_and_json_prefix_order(self):
        default_configs, _, source = batch.select_configurations(None, None)
        self.assertEqual(source, "legacy-default")
        self.assertEqual(len(default_configs), 36)
        self.assertEqual(default_configs, batch.configurations())
        default_prefix, _, _ = batch.select_configurations(None, 3)
        self.assertEqual(default_prefix, batch.configurations()[:3])

        profile_path = Path(__file__).resolve().parents[1] / "profiles/headless_reduced_v1.json"
        all_profiles, provenance, source = batch.select_configurations(str(profile_path), None)
        first_three, _, _ = batch.select_configurations(str(profile_path), 3)
        self.assertEqual(source, "profiles-file")
        self.assertEqual(len(all_profiles), 6)
        self.assertEqual(first_three, all_profiles[:3])
        self.assertEqual([item["Name"] for item in all_profiles], [
            "seed888_basic_aggressive_timing_more_highest", "seed123_base", "seed1_base",
            "seed777_basic_default_timing_highest", "seed42_advanced_default", "seed1001_base",
        ])
        self.assertEqual(provenance["Sha256"], hashlib.sha256(profile_path.read_bytes()).hexdigest().upper())

        summary = self.root / "ordered.csv"
        batch.write_csv(summary, [
            {"Name": "second", "SysclkMHz": 180},
            {"Name": "first", "SysclkMHz": 150},
        ], [{"Name": "first"}, {"Name": "second"}])
        with summary.open(newline="", encoding="utf-8") as stream:
            self.assertEqual([row["Name"] for row in csv.DictReader(stream)], ["first", "second"])

    def test_profile_schema_rejects_invalid_and_injectable_inputs(self):
        valid = {"version": 1, "profiles": [profile()]}
        cases = [
            ({"version": True, "profiles": [profile()]}, "version"),
            ({"version": 1, "profiles": []}, "non-empty"),
            ({"version": 1, "profiles": [profile(), profile()]}, "duplicate profile name"),
            ({"version": 1, "profiles": [profile(name="../escape")]}, "name must contain"),
            ({"version": 1, "profiles": [profile(name="safe; exec puts pwn")]}, "name must contain"),
            ({"version": 1, "profiles": [profile(name="INPUTS")]}, "reserved for the batch input"),
            ({"version": 1, "profiles": [profile(seed=True)]}, "integer"),
            ({"version": 1, "profiles": [profile(seed=-1)]}, "integer"),
            ({"version": 1, "profiles": [profile(seed=2147483648)]}, "integer"),
            ({"version": 1, "profiles": [profile(Skew="}; exec puts pwn; #")]}, "one of"),
            ({"version": 1, "profiles": [profile(Skope="none")]}, "one of"),
            ({"version": 1, "profiles": [{**profile(), "extra": 1}]}, "unknown fields"),
            ({"version": 1, "profiles": [{"name": "x", "seed": 1, "settings": {"Fitting": "timing"}}]}, "missing fields"),
            ({"version": 1, "profiles": [profile(), profile(name="SAFE_SEED")]}, "duplicate profile name"),
        ]
        for document, message in cases:
            with self.subTest(document=document), self.assertRaisesRegex(ValueError, message):
                batch.validate_profile_document(document)

        with self.assertRaisesRegex(ValueError, "unknown fields"):
            batch.validate_profile_document({**valid, "extra": True})

    def test_duplicate_json_keys_are_rejected(self):
        path = self.root / "duplicate.json"
        path.write_text('{"version":1,"version":1,"profiles":[]}', encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "duplicate JSON object key"):
            batch.load_profiles(str(path))

    def test_dry_run_needs_no_regression_map_or_agm_and_creates_no_output(self):
        profile_path = self.write_profiles({"version": 1, "profiles": [profile("first"), profile("second", 8)]})
        logic_dir = self.root / "logic"
        stdout = io.StringIO()
        with patch.object(batch, "LOGIC", logic_dir), \
             patch.object(batch, "resolve_agm", side_effect=AssertionError("AGM lookup must not run")), \
             contextlib.redirect_stdout(stdout):
            self.assertEqual(batch.main(["--profiles", str(profile_path), "--headless", "--dry-run"]), 0)
        result = json.loads(stdout.getvalue())
        self.assertEqual([item["Name"] for item in result["Configurations"]], ["first", "second"])
        self.assertEqual(result["ProfileFileSha256"], hashlib.sha256(profile_path.read_bytes()).hexdigest().upper())
        self.assertFalse(logic_dir.exists())

    def test_selected_map_design_files_and_generic_fallback(self):
        map_dir = self.root / "map"
        logic_dir = self.root / "logic"
        target = self.root / "staged"
        map_dir.mkdir()
        logic_dir.mkdir()
        target.mkdir()
        for name in batch.DESIGN_FIT_INPUTS:
            (map_dir / name).write_text("mapped:" + name, encoding="utf-8")
            (logic_dir / name).write_text("production:" + name, encoding="utf-8")
        (logic_dir / "af_ip.tcl").write_text("generic:af_ip", encoding="utf-8")
        (logic_dir / "af_run.tcl").write_text("generic:af_run", encoding="utf-8")
        sources = batch.collect_fit_input_sources(map_dir, logic_dir)
        batch.copy_fit_inputs(sources, target)
        self.assertEqual((target / "board.vqm").read_text(), "mapped:board.vqm")
        self.assertEqual((target / "board.proj").read_text(), "mapped:board.proj")
        self.assertEqual((target / "af_ip.tcl").read_text(), "generic:af_ip")
        self.assertEqual((target / "af_run.tcl").read_text(), "generic:af_run")
        (map_dir / "board.post.asf").unlink()
        with self.assertRaisesRegex(ValueError, "selected map directory"):
            batch.collect_fit_input_sources(map_dir, logic_dir)

    def test_mapping_manifest_rejects_empty_inputs(self):
        manifest = self.root / "mapping_manifest.json"
        manifest.write_text('{"inputs": []}', encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "valid inputs array"):
            batch._validate_mapping_manifest(manifest, self.root)

    def test_explicit_regression_log_rejects_missing_or_nonpassing_file(self):
        log = self.root / "optional-regression.log"
        with patch.object(batch, "resolve_agm") as resolve_agm:
            with self.assertRaisesRegex(SystemExit, "regression log was not found"):
                batch.main(["--regression-log", str(log)])
            log.write_text("DIAGNOSTIC PASS: partial suite", encoding="utf-8")
            with self.assertRaisesRegex(SystemExit, "must contain REGRESSION PASS:"):
                batch.main(["--regression-log", str(log)])
            resolve_agm.assert_not_called()

    def test_mocked_headless_fit_skips_only_camera_clocks_and_marks_isolation(self):
        source = self.root / "inputs"
        source.mkdir()
        for name in (*batch.DESIGN_FIT_INPUTS, "af_ip.tcl", "af_run.tcl"):
            (source / name).write_text("input:" + name, encoding="utf-8")
        hashes = {path.name: batch.digest(path) for path in source.iterdir()}
        config = batch.configuration("mock_headless", 42)
        output = self.root / "headless-fit"
        with patch.object(batch.subprocess, "run", side_effect=mock_agm_run):
            headless = batch.run_fit(
                config, output, source,
                [*batch.DESIGN_FIT_INPUTS, "af_ip.tcl"],
                "mock-agm", 3, hashes, headless=True)
        self.assertEqual(headless["Status"], "HEADLESS_PASS")
        self.assertTrue(headless["Headless"])
        fit_config = json.loads((output / "fit_config.json").read_text())
        self.assertIs(fit_config["production_board_bin_untouched"], True)

        production_output = self.root / "production-fit"
        with patch.object(batch.subprocess, "run", side_effect=mock_agm_run):
            production = batch.run_fit(
                config, production_output, source,
                [*batch.DESIGN_FIT_INPUTS, "af_ip.tcl"],
                "mock-agm", 3, hashes, headless=False)
        self.assertEqual(production["Status"], "TIMING_FAIL")
        self.assertFalse(production["Headless"])

    def test_mocked_main_records_exact_profile_and_selected_map_provenance(self):
        logic_dir = self.root / "workspace/logic"
        logic_dir.mkdir(parents=True)
        map_dir = self.root / "selected-map"
        (map_dir / "build").mkdir(parents=True)
        (map_dir / "alta_logs").mkdir()
        for name in batch.DESIGN_FIT_INPUTS:
            (map_dir / name).write_text("mapped:" + name, encoding="utf-8")
            (logic_dir / name).write_text("production:" + name, encoding="utf-8")
        (logic_dir / "af_ip.tcl").write_text("generic:af_ip", encoding="utf-8")
        (logic_dir / "af_run.tcl").write_text("generic:af_run", encoding="utf-8")
        (map_dir / "alta_logs/map.log").write_text("mapping done", encoding="utf-8")
        manifest_input = map_dir / "manifest_input.sv"
        manifest_input.write_text("source", encoding="utf-8")
        mapping = {"inputs": [{"path": str(manifest_input), "sha256": batch.digest(manifest_input)}],
                   "experiment": {"source": "retained"}}
        (map_dir / "build/mapping_manifest.json").write_text(json.dumps(mapping), encoding="utf-8")
        regression_log = self.root / "regression.log"
        regression_log.write_text("REGRESSION PASS: mocked", encoding="utf-8")
        profile_path = self.write_profiles({"version": 1, "profiles": [profile("mock_run", 22)]})
        original_profile_bytes = profile_path.read_bytes()
        original_profile = original_profile_bytes.decode("utf-8")
        with patch.object(batch, "LOGIC", logic_dir), \
             patch.object(batch, "resolve_agm", return_value="mock-agm"), \
             patch.object(batch.subprocess, "run", side_effect=mock_agm_run):
            self.assertEqual(batch.main([
                "--profiles", str(profile_path), "--headless", "--jobs", "1",
                "--batch-tag", "mock_batch", "--regression-log", str(regression_log),
                "--map-directory", str(map_dir), "--agm-tool", "mock-agm",
            ]), 0)
        result_root = logic_dir / "build/timing_batch_mock_batch"
        manifest = json.loads((result_root / "batch_manifest.json").read_text())
        self.assertTrue(manifest["RegressionLogProvided"])
        self.assertTrue(manifest["RegressionLogVerified"])
        self.assertEqual((result_root / "inputs/regression.log").read_text(),
                         regression_log.read_text())
        selection = manifest["ProfileSelection"]
        self.assertEqual(selection["OriginalProfileText"], original_profile)
        self.assertEqual(selection["ProfileFileSha256"], hashlib.sha256(original_profile_bytes).hexdigest().upper())
        self.assertEqual(selection["SelectedConfigurations"][0]["Name"], "mock_run")
        self.assertTrue(manifest["Headless"])
        self.assertEqual(json.loads((result_root / "inputs/mapping_manifest.json").read_text()), mapping)
        self.assertEqual((result_root / "inputs/board.vqm").read_text(), "mapped:board.vqm")
        self.assertEqual((result_root / "inputs/board.proj").read_text(), "mapped:board.proj")
        self.assertEqual((result_root / "inputs/af_ip.tcl").read_text(), "generic:af_ip")
        self.assertEqual((result_root / "mock_run/summary.json").read_text() and
                         json.loads((result_root / "mock_run/summary.json").read_text())["Status"], "HEADLESS_PASS")

        with patch.object(batch, "LOGIC", logic_dir), \
             patch.object(batch, "resolve_agm", return_value="mock-agm"), \
             patch.object(batch.subprocess, "run", side_effect=mock_agm_run):
            self.assertEqual(batch.main([
                "--profiles", str(profile_path), "--headless", "--jobs", "1",
                "--batch-tag", "no_regression", "--map-directory", str(map_dir),
                "--agm-tool", "mock-agm",
            ]), 0)
        unchecked_root = logic_dir / "build/timing_batch_no_regression"
        unchecked_manifest = json.loads((unchecked_root / "batch_manifest.json").read_text())
        self.assertFalse(unchecked_manifest["RegressionLogProvided"])
        self.assertFalse(unchecked_manifest["RegressionLogVerified"])
        self.assertNotIn("regression.log", unchecked_manifest["InputSha256"])
        self.assertFalse((unchecked_root / "inputs/regression.log").exists())


if __name__ == "__main__":
    unittest.main()
