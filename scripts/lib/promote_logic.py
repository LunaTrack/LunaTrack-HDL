"""Qualify and promote AGM batch or standalone results without running a fit."""

import argparse
from datetime import datetime, timezone
import hashlib
import json
import math
from pathlib import Path
import re
import shutil
import sys

from fit_timing_batch import normalize_path

ROOT = Path(__file__).resolve().parents[2]
SYSCLK = 'pll_inst|clkout0'
ARTIFACTS = ('board.bin', 'board_batch.bin', 'board.inc', 'board_routed.v')


def sha256(path):
    digest = hashlib.sha256()
    with path.open('rb') as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b''):
            digest.update(block)
    return digest.hexdigest().upper()


def read(path):
    return path.read_text(encoding='utf-8-sig', errors='replace')


def finite(value, label):
    if isinstance(value, bool):
        raise ValueError(f'{label} must be a number')
    try:
        value = float(value)
    except (ValueError, TypeError):
        raise ValueError(f'{label} is missing or invalid') from None
    if not math.isfinite(value):
        raise ValueError(f'{label} is not finite')
    return value


def checked_directory(value, root):
    directory = normalize_path(value, root).resolve()
    build = (root / 'logic/build').resolve()
    if directory == build or not directory.is_relative_to(build):
        raise ValueError(f'result directory must be below logic/build: {directory}')
    if not directory.is_dir():
        raise ValueError(f'result directory not found: {directory}')
    return directory


def qualify(directory, batch=False, headless=False):
    report_path = directory / 'alta_db/fmax.rpt'
    binary = directory / 'board.bin'
    if not report_path.is_file() or not binary.is_file() or binary.stat().st_size == 0:
        raise ValueError('missing timing report or nonempty board.bin')
    report = read(report_path)
    clocks = {}
    for frequency, clock in re.findall(
            r'Fmax:\s*([0-9.]+)MHz,\s*Clock:\s*([^\r\n]+)', report):
        clocks[clock.strip()] = finite(frequency, clock)
    sysclk = clocks.get(SYSCLK)
    if sysclk is None or sysclk < 160:
        raise ValueError('SYSCLK Fmax must be >=160 MHz')
    config_path = directory / 'fit_config.json'
    config = None
    if config_path.is_file():
        config = json.loads(read(config_path))
        if not isinstance(config, dict):
            raise ValueError('fit config must be a JSON object')
    if headless:
        if config is None or config.get('production_board_bin_untouched') is not True:
            raise ValueError('headless fit config must confirm production binary isolation')
    elif config and config.get('production_board_bin_untouched') is True:
        raise ValueError('headless fit requires explicit --headless')
    elif any(clocks.get(f'dvp{camera}_pclk', 0) < 14 for camera in range(3)):
        raise ValueError('all three camera PCLK Fmax values must be >=14 MHz')

    slacks = {}
    for kind in ('setup', 'hold'):
        path = directory / 'alta_db' / f'{kind}_summary.rpt'
        if not path.is_file():
            raise ValueError(f'missing {kind}_summary.rpt')
        text = read(path)
        matches = re.findall(r'Worst\s+' + kind + r':\s*([-+0-9.]+),\s*with clock\s+'
                             + re.escape(SYSCLK) + r'(?=\s|$)', text)
        if not matches:
            raise ValueError(f'missing SYSCLK {kind} slack')
        slacks[kind] = min(finite(item, kind) for item in matches)
        all_slacks = re.findall(r'(?:Slack:|Worst\s+(?:setup|hold):)\s*([-+0-9.]+)', text)
        if any(finite(item, kind) < 0 for item in all_slacks):
            raise ValueError(f'negative {kind} slack')
    logs = [directory / 'alta_logs/run.log', directory / 'console.log',
            directory / 'fit.stdout.log']
    log_path = next((path for path in logs if path.is_file()), None)
    if log_path is None:
        raise ValueError('missing AGM run log')
    log = read(log_path)
    errors = re.findall(r'Total\s+(\d+)\s+fatals,\s*(\d+)\s+errors,\s*(\d+)\s+warnings', log)
    if not errors or any(int(item) != 0 for item in errors[-1][:2]):
        raise ValueError('missing or failing final AGM fatal/error summary')
    routes = re.findall(r'iter\s*=\s*[^\r\n]*?overflow#\s*:\s*(\d+),\s*conflict#\s*:\s*(\d+)', log)
    if not routes or routes[-1] != ('0', '0'):
        raise ValueError('missing or failing final routing overflow/conflict evidence')
    binary_hash = sha256(binary)
    metadata_path = directory / 'summary.json'
    if batch and not metadata_path.is_file():
        raise ValueError('batch candidate is missing summary.json')
    if metadata_path.is_file():
        summary = json.loads(read(metadata_path))
        if not isinstance(summary, dict):
            raise ValueError('summary must be a JSON object')
        allowed_statuses = {'HEADLESS_PASS', 'PASS'} if headless else {'PASS'}
        if summary.get('Status') not in allowed_statuses or summary.get('NetlistVerified') is not True:
            raise ValueError('summary does not qualify status/netlist')
        if headless:
            has_headless_metadata = ('Headless' in summary or
                                     'QualificationMode' in summary)
            if has_headless_metadata and (
                    summary.get('Headless') is not True or
                    summary.get('QualificationMode') != 'headless'):
                raise ValueError('headless summary must confirm headless qualification')
            if summary.get('Status') == 'HEADLESS_PASS' and not has_headless_metadata:
                raise ValueError('headless summary must confirm headless qualification')
        if not headless and summary.get('Headless') is True:
            raise ValueError('headless candidate requires explicit --headless')
        for key in ('ExitCode', 'ToolErrors', 'FinalOverflow', 'FinalConflict'):
            if finite(summary.get(key), key) != 0:
                raise ValueError(f'summary {key} is not zero')
        for key in ('SetupSlackNs', 'HoldSlackNs'):
            if finite(summary.get(key), key) < 0:
                raise ValueError(f'summary {key} is negative')
        if str(summary.get('BinarySha256', '')).upper() != binary_hash:
            raise ValueError('board.bin hash differs from summary')
    return {
        'Name': directory.name, 'Directory': directory, 'SysclkMHz': sysclk,
        'SetupSlackNs': slacks['setup'], 'HoldSlackNs': slacks['hold'],
        'BinarySha256': binary_hash, 'ReportPath': report_path, 'RunLogPath': log_path,
        'CameraQualification': 'headless-explicit' if headless else 'all-three',
    }


def main(argv=None, root=ROOT):
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument('--batch-directory', '-BatchDirectory')
    mode.add_argument('--fit-directory', '-FitDirectory')
    parser.add_argument('--candidate-name', '-CandidateName', default='')
    parser.add_argument('--force', '-Force', action='store_true')
    parser.add_argument('--validate-only', '-ValidateOnly', action='store_true')
    parser.add_argument('--headless', action='store_true')
    args = parser.parse_args(argv)
    if args.fit_directory and args.candidate_name:
        parser.error('--candidate-name is batch-only')
    if args.headless and not args.fit_directory:
        parser.error('--headless is single-fit only')
    directory = checked_directory(args.fit_directory or args.batch_directory, root)
    candidates = []
    if args.fit_directory:
        candidates.append(qualify(directory, headless=args.headless))
    else:
        rejected = []
        for candidate in sorted(directory.iterdir()):
            if not candidate.is_dir() or (args.candidate_name and candidate.name != args.candidate_name):
                continue
            try:
                candidate = checked_directory(str(candidate), root)
                candidates.append(qualify(candidate, batch=True))
            except (ValueError, OSError, KeyError, TypeError) as error:
                rejected.append(f'{candidate.name}: {error}')
        if not candidates:
            raise ValueError('no qualified batch candidate; ' + '; '.join(rejected))
    selected = max(candidates, key=lambda item: item['SysclkMHz'])
    print(f"Validation PASS: {selected['Directory']}; SYSCLK {selected['SysclkMHz']:.3f} MHz; "
          f"setup {selected['SetupSlackNs']:.3f} ns; hold {selected['HoldSlackNs']:.3f} ns")
    if args.validate_only:
        return 0
    logic = root / 'logic'
    destination = logic / 'board.bin'
    if not args.force and any((logic / name).exists() for name in ARTIFACTS):
        raise ValueError('destination artifacts already exist; use --force to replace')
    if sha256(selected['Directory'] / 'board.bin') != selected['BinarySha256']:
        raise ValueError('selected board.bin changed after validation')
    copied = []
    for name in ARTIFACTS:
        source = selected['Directory'] / name
        if source.is_file():
            shutil.copy2(source, logic / name)
            copied.append(name)
        else:
            print(f'WARNING: optional artifact missing: {source}', file=sys.stderr)
    manifest = {key: str(value) if isinstance(value, Path) else value
                for key, value in selected.items()}
    manifest.update({
        'PromotionMode': 'single_fit' if args.fit_directory else 'batch',
        'PromotedAtUtc': datetime.now(timezone.utc).isoformat(),
        'SourceFitDirectory': str(directory) if args.fit_directory else None,
        'SourceBatch': str(directory) if args.batch_directory else None,
        'SourceCandidate': selected['Name'], 'SourceBinary': str(selected['Directory'] / 'board.bin'),
        'SourceFmaxReport': str(selected['ReportPath']), 'Destination': str(destination),
        'CopiedArtifacts': copied, 'Sha256': sha256(destination),
    })
    (logic / 'board.bin.source.json').write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf-8')
    print(f'Promoted: {destination}')
    return 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (ValueError, OSError, KeyError, TypeError) as error:
        print(f'ERROR: {error}', file=sys.stderr)
        sys.exit(1)
