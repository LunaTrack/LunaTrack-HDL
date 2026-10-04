"""Promotion gates and artifact writes using isolated synthetic fit results."""
import hashlib
import json
from pathlib import Path
import sys
import shutil
import unittest
import uuid

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'lib'))
from promote_logic import main, qualify


class PromotionTests(unittest.TestCase):
    def setUp(self):
        workspace = Path(__file__).resolve().parents[2].resolve()
        build_area = workspace / 'logic' / 'build'
        build_area.mkdir(parents=True, exist_ok=True)
        self.root = build_area / f'promotion-test-{uuid.uuid4().hex}'
        self.root.mkdir()
        self.addCleanup(self._cleanup_root, build_area.resolve())
        self.fit = self.root / 'logic/build/batch/single'
        reports = self.fit / 'alta_db'
        reports.mkdir(parents=True)
        (self.fit / 'board.bin').write_bytes(b'qualified binary')
        (self.fit / 'console.log').write_text(
            'iter = 1/1, overflow# : 0, conflict# : 0\n'
            'Total 0 fatals, 0 errors, 618 warnings\n')
        (reports / 'fmax.rpt').write_text(
            'Fmax: 170.000MHz, Clock: pll_inst|clkout0\n' +
            ''.join(f'Fmax: 20.000MHz, Clock: dvp{i}_pclk\n' for i in range(3)))
        for kind in ('setup', 'hold'):
            (reports / f'{kind}_summary.rpt').write_text(
                f'Worst {kind}: 0.25, with clock pll_inst|clkout0\n')

    def _cleanup_root(self, workspace):
        resolved = self.root.resolve()
        if resolved.parent != workspace or not resolved.name.startswith('promotion-test-'):
            raise RuntimeError(f'refusing to remove unexpected test directory: {resolved}')
        shutil.rmtree(resolved)

    def test_validate_only_and_force(self):
        arguments = ['--fit-directory', str(self.fit)]
        self.assertEqual(main(arguments + ['--validate-only'], self.root), 0)
        destination = self.root / 'logic/board.bin'
        self.assertFalse(destination.exists())
        main(arguments, self.root)
        destination.write_bytes(b'existing')
        with self.assertRaises(ValueError):
            main(arguments, self.root)
        self.assertEqual(destination.read_bytes(), b'existing')
        main(arguments + ['--force'], self.root)
        self.assertEqual(destination.read_bytes(), b'qualified binary')

    def test_failed_timing_and_routing(self):
        report = self.fit / 'alta_db/setup_summary.rpt'
        report.write_text('Worst setup: -0.1, with clock pll_inst|clkout0\n')
        with self.assertRaisesRegex(ValueError, 'negative'):
            qualify(self.fit)
        report.write_text('Worst setup: 0.1, with clock pll_inst|clkout0\n')
        log = self.fit / 'console.log'
        log.write_text(log.read_text().replace('conflict# : 0', 'conflict# : 1'))
        with self.assertRaisesRegex(ValueError, 'routing'):
            qualify(self.fit)

    def test_batch_hash_gate(self):
        summary = {'Status': 'PASS', 'NetlistVerified': True, 'ExitCode': 0,
                   'ToolErrors': 0, 'FinalOverflow': 0, 'FinalConflict': 0,
                   'SetupSlackNs': 0.25, 'HoldSlackNs': 0.25,
                   'BinarySha256': hashlib.sha256(b'qualified binary').hexdigest()}
        (self.fit / 'summary.json').write_text(json.dumps(summary))
        self.assertEqual(main(['--batch-directory', str(self.fit.parent),
                               '--validate-only'], self.root), 0)
        (self.fit / 'board.bin').write_bytes(b'tampered')
        with self.assertRaisesRegex(ValueError, 'hash'):
            qualify(self.fit, batch=True)

    def test_headless_is_explicit(self):
        (self.fit / 'alta_db/fmax.rpt').write_text(
            'Fmax: 170.000MHz, Clock: pll_inst|clkout0\n')
        with self.assertRaisesRegex(ValueError, 'PCLK'):
            qualify(self.fit)
        (self.fit / 'fit_config.json').write_text(
            '{"production_board_bin_untouched": true}')
        qualify(self.fit, headless=True)
        with self.assertRaisesRegex(ValueError, 'explicit --headless'):
            qualify(self.fit)

    def test_headless_summary_requires_explicit_single_fit_mode_and_keeps_legacy(self):
        (self.fit / 'alta_db/fmax.rpt').write_text(
            'Fmax: 170.000MHz, Clock: pll_inst|clkout0\n')
        (self.fit / 'fit_config.json').write_text(
            '{"production_board_bin_untouched": true}')
        summary = {
            'Status': 'HEADLESS_PASS', 'Headless': True,
            'QualificationMode': 'headless', 'NetlistVerified': True,
            'ExitCode': 0, 'ToolErrors': 0, 'FinalOverflow': 0,
            'FinalConflict': 0, 'SetupSlackNs': 0.25, 'HoldSlackNs': 0.25,
            'BinarySha256': hashlib.sha256(b'qualified binary').hexdigest(),
        }
        summary_path = self.fit / 'summary.json'
        summary_path.write_text(json.dumps(summary))
        self.assertEqual(qualify(self.fit, headless=True)['Name'], 'single')
        with self.assertRaisesRegex(ValueError, 'explicit --headless'):
            qualify(self.fit)

        summary['Status'] = 'PASS'
        summary['Headless'] = False
        summary['QualificationMode'] = 'production'
        summary_path.write_text(json.dumps(summary))
        with self.assertRaisesRegex(ValueError, 'confirm headless qualification'):
            qualify(self.fit, headless=True)

        summary.pop('Headless')
        summary.pop('QualificationMode')
        summary_path.write_text(json.dumps(summary))
        self.assertEqual(qualify(self.fit, headless=True)['Name'], 'single')
        self.assertEqual(main([
            '--fit-directory', str(self.fit), '--headless', '--validate-only'], self.root), 0)

    def test_missing_evidence(self):
        (self.fit / 'console.log').unlink()
        with self.assertRaisesRegex(ValueError, 'log'):
            qualify(self.fit)

    def test_nonfinite_summary(self):
        summary = {'Status': 'PASS', 'NetlistVerified': True, 'ExitCode': 0,
                   'ToolErrors': 0, 'FinalOverflow': 0, 'FinalConflict': 0,
                   'SetupSlackNs': float('nan'), 'HoldSlackNs': 0.25}
        (self.fit / 'summary.json').write_text(json.dumps(summary))
        with self.assertRaisesRegex(ValueError, 'finite'):
            qualify(self.fit, batch=True)


if __name__ == '__main__':
    unittest.main()
