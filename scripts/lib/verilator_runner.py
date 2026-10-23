"""Build and run the native C++ regression. No writes outside the build tree."""
import argparse
from datetime import datetime, timezone
import json
import os
import re
from pathlib import Path
import subprocess
import sys
import time

from tool_discovery import configure_ucrt, discover_bash, discover_tool

ROOT = Path(__file__).resolve().parents[2]


def run(command, cwd=ROOT, timeout=600, env=None, log=None):
    print('[verilator]', ' '.join(map(str, command)), flush=True)
    start = time.perf_counter()
    result = subprocess.run(list(map(str, command)), cwd=cwd, check=False, timeout=timeout,
                            env=env, stdout=subprocess.PIPE if log else None,
                            stderr=subprocess.STDOUT if log else None, text=True)
    if log:
        log.parent.mkdir(parents=True, exist_ok=True)
        log.write_text(result.stdout, encoding='utf-8')
        print(result.stdout, end='', flush=True)
    result.check_returncode()
    return time.perf_counter() - start


def msys_path(path):
    value = Path(path).resolve().as_posix()
    if os.name != 'nt' or value.startswith('//'):
        return value
    return '/' + value[0].lower() + value[2:]


def sdk_path(explicit):
    candidate = explicit or os.getenv('AGRV_RV32_MODEL', '')
    hint = 'pass --alta-rv32-model-path or set AGRV_RV32_MODEL'
    if not candidate:
        raise RuntimeError(f'AG32 SDK model not found; {hint}')
    path = Path(candidate)
    if not path.is_file():
        raise RuntimeError(f'AG32 SDK model not found: {path}; {hint}')
    return path.resolve()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--suite', choices=['all', 'verilator', 'icarus'], default='all')
    parser.add_argument('--test', choices=['med', 'quant', 'entropy', 'ahb', 'ag32',
                                           'main', 'lifecycle', 'packer16_32'])
    parser.add_argument('--seed', type=int, default=1)
    parser.add_argument('--main-clock-mhz', type=int, action='append')
    parser.add_argument('--output-dir', default=str(ROOT / 'logic/build/sim'))
    parser.add_argument('--alta-rv32-model-path')
    parser.add_argument('--rtl-directory', type=Path, default=ROOT / 'logic/rtl')
    parser.add_argument('--trace', action='store_true')
    parser.add_argument('--coverage', action='store_true')
    parser.add_argument('--skip-ag32', action='store_true')
    parser.add_argument('--jobs', type=int, default=4)
    args = parser.parse_args()
    args.rtl_directory = args.rtl_directory.resolve()
    if args.rtl_directory != ROOT / 'logic/rtl' and not args.rtl_directory.is_relative_to(ROOT / 'logic/build'):
        parser.error('alternate RTL must be an isolated copy under logic/build')
    if not 1 <= args.seed <= 0xffffffff or args.jobs < 1:
        parser.error('seed must be nonzero uint32 and jobs must be positive')
    if any(clock <= 0 for clock in args.main_clock_mhz or []):
        parser.error('MAIN clock must be positive')
    if args.test and args.suite == 'icarus':
        parser.error('--test selects a native test; use --suite icarus without --test')
    if args.skip_ag32 and args.test == 'ag32':
        parser.error('--test ag32 conflicts with --skip-ag32')
    out = Path(args.output_dir).resolve()
    if not out.is_relative_to((ROOT / 'logic/build').resolve()):
        parser.error('output directory must stay under logic/build')
    out.mkdir(parents=True, exist_ok=True)
    start = time.perf_counter()
    mode = ('trace' if args.trace else 'normal') + ('_coverage' if args.coverage else '')
    report_path = out / f'result_{args.suite}_{args.test or "all"}_{mode}_seed{args.seed}.json'
    # A failed invocation must not leave a stale successful qualification report.
    report = {'seed': args.seed, 'times': {}, 'tests': [], 'qualified': False,
              'status': 'running',
              'arguments': {key: str(value) if isinstance(value, Path) else value
                            for key, value in vars(args).items()},
              'python': sys.executable, 'logs': {}, 'runtime_bin': None,
              'started_at': datetime.now(timezone.utc).isoformat()}
    report_path.write_text(json.dumps(report, indent=2))
    (out / 'verilator_result.json').write_text(json.dumps(report, indent=2))
    try:
        ucrt = configure_ucrt(os.environ, required=os.name == 'nt' and args.suite != 'icarus')
        report['runtime_bin'] = str(ucrt) if ucrt else None
        execute(args, out, ucrt, report)
    except Exception as error:
        report.update(status='failed', qualified=False, error=str(error))
        raise
    finally:
        report['times']['end_to_end'] = time.perf_counter() - start
        report['finished_at'] = datetime.now(timezone.utc).isoformat()
        report_path.write_text(json.dumps(report, indent=2))
        (out / 'verilator_result.json').write_text(json.dumps(report, indent=2))
    print('REGRESSION PASS: all active shared-pipeline gates completed.' if report['qualified']
          else 'DIAGNOSTIC PASS: requested subset completed; not a qualification regression.')


def execute(args, out, ucrt, report):
    sysclk = int(re.search(r'(?m)^SYSCLK\s+(\d+)', (ROOT / 'board.ve').read_text()).group(1))
    pclk_period = float(re.search(r'create_clock -name dvp0_pclk -period\s+([\d.]+)',
                                 (ROOT / 'logic/board.sdc').read_text()).group(1))
    camera_clock = 1000 / pclk_period
    mode = ('trace' if args.trace else 'normal') + ('_coverage' if args.coverage else '')
    for name in ['cmake', 'ninja', 'g++', 'verilator_bin']:
        if args.suite == 'icarus':
            continue
        tool = discover_tool(name, os.environ, ucrt)
        report[name] = tool
        if tool:
            report[name + '_version'] = subprocess.check_output(
                [tool, '--version'], text=True, timeout=30).splitlines()[0]
    if args.suite != 'icarus':
        selected = [args.test] if args.test else [
            'med', 'quant', 'entropy', 'packer16_32', 'ahb', 'ag32', 'lifecycle', 'main'
        ]
        if args.skip_ag32:
            selected = [name for name in selected if name != 'ag32']
        build = out / 'verilator' / mode
        build.mkdir(parents=True, exist_ok=True)
        sdk = ''
        if 'ag32' in selected:
            original = sdk_path(args.alta_rv32_model_path)
            source = original.read_bytes().decode('utf-8').replace('\r\n', '\n')
            marker = 'semaphore mem_ahb_sem = new(1);'
            if source.count(marker) != 1:
                raise RuntimeError('unsupported SDK host-task boundary')
            snapshot = build / 'alta_rv32_top_ahb_slave.sv'
            prefix = source.split(marker)[0] + 'endmodule\n'
            # Verilator 5.050 turns the delayed always @(*) SRAM process into
            # a coroutine with no wait at idle. Spell out the same read set
            # to retain event suspension; SRAM expressions/#1 stay SDK-owned.
            sensitivity = 'always @ (*) begin'
            if prefix.count(sensitivity) != 1:
                raise RuntimeError('unsupported SDK SRAM sensitivity boundary')
            prefix = prefix.replace(sensitivity,
                'always @(slave_ahb_hreadyout or slave_haddr or slave_hsize or slave_ahb_hwrite or '
                'slave_ahb_hwdata or slave_mask or slave_sram_rd) begin')
            if not snapshot.exists() or snapshot.read_text() != prefix:
                snapshot.write_text(prefix)
            sdk = str(snapshot)
            report['sdk_source'] = str(original)
            report['sdk_snapshot'] = str(snapshot)
            report['sdk_extraction_boundary'] = marker
        command = [report['cmake'], '-S', ROOT / 'logic/sim/verilator', '-B', build, '-G', 'Ninja',
                   '-DCMAKE_BUILD_TYPE=Release', f'-DCMAKE_CXX_COMPILER={report["g++"]}',
                   f'-DVERILATOR_BIN={report["verilator_bin"]}',
                   f'-DSIM_RTL_DIR={args.rtl_directory}',
                   f'-DSIM_RAM_MODEL={ROOT / "logic/sim/verilator/alta_ram9k_verilator.sv"}',
                   f'-DCMAKE_RUNTIME_OUTPUT_DIRECTORY={build}',
                   f'-DCMAKE_RUNTIME_OUTPUT_DIRECTORY_RELEASE={build}', '-DCMAKE_CXX_FLAGS=',
                   f'-DSIM_SDK_MODEL={sdk}', f'-DSIM_TRACE={"ON" if args.trace else "OFF"}',
                   f'-DSIM_COVERAGE={"ON" if args.coverage else "OFF"}']
        if ucrt:
            command.append(f'-Dverilator_DIR={ucrt.parent / "share/verilator"}')
        report['times']['configure'] = run(command)
        report['times']['build'] = run([report['cmake'], '--build', build, '--parallel', args.jobs,
                                        '--target', *['test_' + name for name in selected]], timeout=1800)
        for name in selected:
            test_binary = build / ('test_' + name + ('.exe' if os.name == 'nt' else ''))
            clocks = (args.main_clock_mhz or [sysclk]) if name == 'main' else [sysclk]
            phases = range(3) if name == 'main' else [0]
            for clock in clocks:
                for phase in phases:
                    label = f'{name}_{clock}_{phase}'
                    command = [test_binary, '--seed', args.seed]
                    if name == 'main':
                        command += ['--fixture-dir', ROOT / 'testdata/pgm']
                    command += ['--main-clock-mhz', clock, '--camera-clock-mhz', camera_clock,
                                '--phase', phase]
                    artifacts = out / 'artifacts' / mode / f'seed{args.seed}'
                    artifacts.mkdir(parents=True, exist_ok=True)
                    if args.trace:
                        command += ['--trace', artifacts / (label + '.fst')]
                    if args.coverage:
                        command += ['--coverage', artifacts / (label + '.coverage.dat')]
                    log = out / 'logs' / mode / f'{label}_seed{args.seed}.log'
                    report['times'][label] = run(command, log=log)
                    report['logs'][label] = str(log)
                    report['tests'].append(label)
    if args.suite != 'verilator':
        bash = discover_bash(os.environ, ucrt)
        shell_env = dict(os.environ)
        shell_env['PATH'] = str(Path(bash).parent) + os.pathsep + shell_env['PATH']
        log = out / 'logs' / f'four_state_seed{args.seed}.log'
        report['times']['icarus'] = run([bash, msys_path(ROOT / 'scripts/test/test_four_state.sh'),
                                        '--output-dir', msys_path(out)], env=shell_env, log=log)
        report['logs']['icarus'] = str(log)
    report['qualified'] = (args.suite == 'all' and not args.test and not args.skip_ag32
                           and args.rtl_directory == ROOT / 'logic/rtl')
    report['status'] = 'passed'


if __name__ == '__main__':
    try:
        main()
    except (RuntimeError, OSError, ValueError, subprocess.CalledProcessError, subprocess.TimeoutExpired) as error:
        print(f'REGRESSION FAIL: {error}', file=sys.stderr)
        sys.exit(1)
