"""Build and run the native C++ regression. No writes outside the build tree."""
import argparse
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import time
import uuid

ROOT = Path(__file__).resolve().parents[2]


class ResultArgumentParser(argparse.ArgumentParser):
    def error(self, message):
        # Preserve fail-closed latest status even when typed options cannot be parsed.
        output = str(ROOT / 'logic/build/sim')
        for index, value in enumerate(sys.argv[1:], 1):
            if value in ('--output-dir', '-OutputDir', '-o') and index + 1 < len(sys.argv):
                output = sys.argv[index + 1]
            elif value.startswith('--output-dir='):
                output = value.split('=', 1)[1]
        directory = Path(output).resolve()
        if directory.is_relative_to((ROOT / 'logic/build').resolve()) and directory.is_dir():
            failed = {'status': 'failed', 'qualified': False, 'error': message,
                      'arguments': sys.argv[1:], 'invocation_id': str(uuid.uuid4()),
                      'started_at': datetime.now(timezone.utc).isoformat()}
            (directory / 'verilator_result.json').write_text(json.dumps(failed, indent=2))
        super().error(message)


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
    if explicit:
        path = Path(explicit)
        if not path.is_file():
            raise RuntimeError(f'AG32 SDK model not found: {path}')
        return path.resolve()
    candidates = [explicit, os.getenv('AGRV_RV32_MODEL')]
    home = Path.home()
    candidates += [home / 'Desktop/AGM_MCU/pio/AgRV_pio/packages/tool-agrv_logic/etc/arch/rodinia/alta_rv32_top.v',
                   home / '.platformio/packages/tool-agrv_logic/etc/arch/rodinia/alta_rv32_top.v']
    for candidate in candidates:
        if candidate and Path(candidate).is_file():
            return Path(candidate).resolve()
    raise RuntimeError('AG32 SDK model not found; use --alta-rv32-model-path')


def source_manifest():
    paths = list((ROOT / 'logic/rtl').glob('*.sv'))
    paths += [p for p in (ROOT / 'logic/sim/verilator').iterdir()
              if p.is_file() and (p.suffix in ('.sv', '.cpp', '.hpp', '.vlt') or p.name == 'CMakeLists.txt')]
    paths += [ROOT / 'logic/sim/tb_four_state.sv', Path(__file__), ROOT / 'scripts/regression.sh',
              ROOT / 'scripts/test/test_four_state.sh', ROOT / 'scripts/lib/sim_common.sh',
              ROOT / 'logic/sim/alta_ram9k_icarus.sv',
              ROOT / 'logic/sim/export_pipeline_fixtures.py',
              ROOT / 'logic/sim/export_entropy_fixtures.py']
    paths += [p for p in (ROOT / 'testdata').rglob('*') if p.is_file()]
    return {p.relative_to(ROOT).as_posix(): hashlib.sha256(p.read_bytes()).hexdigest()
            for p in sorted(set(paths))}


def main():
    parser = ResultArgumentParser()
    parser.add_argument('--suite', choices=['all', 'verilator', 'icarus'], default='all')
    parser.add_argument('--test', choices=['med', 'quant', 'entropy', 'ahb', 'ag32', 'main', 'ram'])
    parser.add_argument('--seed', type=int, default=1)
    parser.add_argument('--main-clock-mhz', '-MainClockMHz', type=int, action='append')
    parser.add_argument('--output-dir', '-OutputDir', '-o', default=str(ROOT / 'logic/build/sim'))
    parser.add_argument('--alta-rv32-model-path', '-AltaRv32ModelPath')
    parser.add_argument('--trace', action='store_true')
    parser.add_argument('--coverage', action='store_true')
    parser.add_argument('--skip-ag32', action='store_true')
    parser.add_argument('--jobs', type=int, default=4)
    args = parser.parse_args()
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
    ucrt = Path(os.environ.get('UCRT64_BIN', 'C:/msys64/ucrt64/bin'))
    if ucrt.is_dir():
        os.environ['PATH'] = str(ucrt) + os.pathsep + os.environ['PATH']
    start = time.perf_counter()
    mode = ('trace' if args.trace else 'normal') + ('_coverage' if args.coverage else '')
    report_path = out / f'result_{args.suite}_{args.test or "all"}_{mode}_seed{args.seed}.json'
    # A failed invocation must not leave a stale successful qualification report.
    report = {'seed': args.seed, 'times': {}, 'tests': [], 'qualified': False,
              'status': 'running', 'arguments': vars(args), 'python': sys.executable, 'logs': {},
              'runtime_bin': str(ucrt), 'invocation_id': str(uuid.uuid4()),
              'started_at': datetime.now(timezone.utc).isoformat()}
    report_path.write_text(json.dumps(report, indent=2))
    (out / 'verilator_result.json').write_text(json.dumps(report, indent=2))
    try:
        if os.name == 'nt' and args.suite != 'icarus' and not ucrt.is_dir():
            raise RuntimeError('UCRT64 runtime directory missing; set UCRT64_BIN explicitly')
        report['input_sha256'] = source_manifest()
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
    mode = ('trace' if args.trace else 'normal') + ('_coverage' if args.coverage else '')
    for name in ['cmake', 'ninja', 'g++', 'verilator_bin']:
        if args.suite == 'icarus':
            continue
        tool = shutil.which(name)
        if args.suite != 'icarus' and not tool:
            raise RuntimeError(f'{name} missing from configured toolchain')
        report[name] = tool
        if os.name == 'nt' and name in ('g++', 'verilator_bin') and Path(tool).parent.resolve() != ucrt.resolve():
            raise RuntimeError(f'{name} resolved outside configured UCRT64: {tool}')
        if tool:
            report[name + '_version'] = subprocess.check_output(
                [tool, '--version'], text=True, timeout=30).splitlines()[0]
    if args.suite != 'icarus':
        selected = [args.test] if args.test else ['ram', 'med', 'quant', 'entropy', 'ahb', 'ag32', 'main']
        if args.skip_ag32:
            selected = [name for name in selected if name != 'ag32']
        build = out / 'verilator' / mode
        build.mkdir(parents=True, exist_ok=True)
        sdk = ''
        if 'ag32' in selected:
            original = sdk_path(args.alta_rv32_model_path)
            sdk_bytes = original.read_bytes()
            source = sdk_bytes.decode('utf-8').replace('\r\n', '\n')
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
            report['sdk_sha256'] = hashlib.sha256(sdk_bytes).hexdigest()
            report['sdk_source'] = str(original)
            report['sdk_snapshot'] = str(snapshot)
            report['sdk_snapshot_sha256'] = hashlib.sha256(snapshot.read_bytes()).hexdigest()
            report['sdk_extraction_boundary'] = marker
        command = [report['cmake'], '-S', ROOT / 'logic/sim/verilator', '-B', build, '-G', 'Ninja',
                   '-DCMAKE_BUILD_TYPE=Release', f'-DCMAKE_CXX_COMPILER={report["g++"]}',
                   f'-DVERILATOR_BIN={report["verilator_bin"]}',
                   f'-DSIM_RTL_DIR={ROOT / "logic/rtl"}',
                   f'-DSIM_RAM_MODEL={ROOT / "logic/sim/verilator/alta_ram9k_verilator.sv"}',
                   f'-DCMAKE_RUNTIME_OUTPUT_DIRECTORY={build}',
                   f'-DCMAKE_RUNTIME_OUTPUT_DIRECTORY_RELEASE={build}', '-DCMAKE_CXX_FLAGS=',
                   f'-DSIM_SDK_MODEL={sdk}', f'-DSIM_TRACE={"ON" if args.trace else "OFF"}',
                   f'-DSIM_COVERAGE={"ON" if args.coverage else "OFF"}']
        if ucrt.is_dir():
            command.append(f'-Dverilator_DIR={ucrt.parent / "share/verilator"}')
        report['times']['configure'] = run(command)
        cache = {}
        for line in (build / 'CMakeCache.txt').read_text().splitlines():
            if '=' in line and ':' in line.split('=', 1)[0]:
                key_type, value = line.split('=', 1)
                cache[key_type.split(':', 1)[0]] = value
        for key, expected in {'SIM_RTL_DIR': ROOT / 'logic/rtl',
                              'SIM_RAM_MODEL': ROOT / 'logic/sim/verilator/alta_ram9k_verilator.sv',
                              'CMAKE_CXX_COMPILER': report['g++']}.items():
            if Path(cache.get(key, '')).resolve() != Path(expected).resolve():
                raise RuntimeError(f'effective CMake configuration mismatch for {key}')
        report['effective_config'] = {key: cache.get(key) for key in (
            'SIM_RTL_DIR', 'SIM_RAM_MODEL', 'SIM_SDK_MODEL', 'CMAKE_CXX_COMPILER',
            'CMAKE_BUILD_TYPE', 'SIM_TRACE', 'SIM_COVERAGE')}
        report['times']['build'] = run([report['cmake'], '--build', build, '--parallel', args.jobs,
                                        '--target', *['test_' + name for name in selected]], timeout=1800)
        fixture = out / 'fixtures'
        report['times']['fixtures'] = run([sys.executable, ROOT / 'logic/sim/export_pipeline_fixtures.py', ROOT, fixture / 'pipeline'])
        report['times']['fixtures'] += run([sys.executable, ROOT / 'logic/sim/export_entropy_fixtures.py', ROOT, fixture / 'entropy'])
        for name in selected:
            for clock in (args.main_clock_mhz or [160]) if name == 'main' else [160]:
                for phase in range(3) if name == 'main' else [0]:
                    label = f'{name}_{clock}_{phase}'
                    executable = build / ('test_' + name + ('.exe' if os.name == 'nt' else ''))
                    directory = fixture / ('entropy' if name == 'entropy' else 'pipeline')
                    report.setdefault('executable_sha256', {})[name] = hashlib.sha256(executable.read_bytes()).hexdigest()
                    command = [executable, '--seed', args.seed, '--fixture-dir', directory,
                               '--main-clock-mhz', clock, '--phase', phase]
                    artifacts = out / 'artifacts' / mode / f'seed{args.seed}'
                    artifacts.mkdir(parents=True, exist_ok=True)
                    if args.trace:
                        command += ['--trace', artifacts / (label + '.fst')]
                    if args.coverage:
                        command += ['--coverage', artifacts / (label + '.coverage.dat')]
                    if args.trace or args.coverage:
                        report.setdefault('artifacts', {})[label] = list(map(str, command[command.index('--trace') if args.trace else command.index('--coverage'):]))
                    log = out / 'logs' / mode / f'{label}_seed{args.seed}.log'
                    report['times'][label] = run(command, log=log)
                    if hashlib.sha256(executable.read_bytes()).hexdigest() != report['executable_sha256'][name]:
                        raise RuntimeError(f'executable changed during execution: {executable}')
                    report['logs'][label] = str(log)
                    report['tests'].append(label)
    if args.suite != 'verilator':
        bash = os.environ.get('MSYS2_BASH') or ('C:/msys64/usr/bin/bash.exe' if os.name == 'nt' else shutil.which('bash'))
        if not bash:
            raise RuntimeError('bash not found; set MSYS2_BASH')
        shell_env = dict(os.environ)
        shell_env['PATH'] = str(Path(bash).parent) + os.pathsep + shell_env['PATH']
        log = out / 'logs' / f'four_state_seed{args.seed}.log'
        report['times']['icarus'] = run([bash, msys_path(ROOT / 'scripts/test/test_four_state.sh'),
                                        '--output-dir', msys_path(out)], env=shell_env, log=log)
        report['logs']['icarus'] = str(log)
    if source_manifest() != report['input_sha256']:
        raise RuntimeError('simulation inputs changed during build/run; repeat the regression')
    if 'sdk_source' in report and hashlib.sha256(Path(report['sdk_source']).read_bytes()).hexdigest() != report['sdk_sha256']:
        raise RuntimeError('SDK source changed during build/run; repeat the regression')
    if 'sdk_snapshot' in report and hashlib.sha256(Path(report['sdk_snapshot']).read_bytes()).hexdigest() != report['sdk_snapshot_sha256']:
        raise RuntimeError('SDK snapshot changed during build/run; repeat the regression')
    report['qualified'] = args.suite == 'all' and not args.test and not args.skip_ag32
    report['rtl_sha256'] = {p.name: hashlib.sha256(p.read_bytes()).hexdigest()
                            for p in sorted((ROOT / 'logic/rtl').glob('*.sv'))}
    report['simulation_sha256'] = {p.name: hashlib.sha256(p.read_bytes()).hexdigest()
                                   for p in sorted((ROOT / 'logic/sim/verilator').iterdir()) if p.is_file()}
    if args.suite != 'icarus':
        report['fixture_sha256'] = {p.relative_to(fixture).as_posix(): hashlib.sha256(p.read_bytes()).hexdigest()
                                    for p in sorted(fixture.rglob('*.hex'))}
    report['status'] = 'passed'



if __name__ == '__main__':
    try:
        main()
    except (RuntimeError, OSError, ValueError, subprocess.CalledProcessError, subprocess.TimeoutExpired) as error:
        print(f'REGRESSION FAIL: {error}', file=sys.stderr)
        sys.exit(1)
