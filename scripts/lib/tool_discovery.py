"""Discover a process-local MSYS2/UCRT64 toolchain without installation defaults."""

import os
from pathlib import Path
import shutil


def _msys_root(bash):
    path = Path(bash).resolve()
    if (path.is_file() and path.parent.name.lower() == 'bin'
            and path.parent.parent.name.lower() == 'usr'):
        return path.parents[2]
    return None


def _explicit_bash(environment):
    value = environment.get('MSYS2_BASH')
    if not value:
        return None
    found = shutil.which(value, path=environment.get('PATH', ''))
    if not found:
        raise RuntimeError(f'MSYS2_BASH executable not found: {value}')
    if os.name == 'nt' and _msys_root(found) is None:
        raise RuntimeError(f'MSYS2_BASH must select MSYS2 usr/bin/bash, not WSL: {found}')
    return Path(found).resolve()


def configure_ucrt(environment, required=False):
    """Prepend the selected runtime to this environment; return its bin or None.

    Explicit UCRT64_BIN wins. Otherwise infer from an explicit MSYS2_BASH,
    then use UCRT64 installations discovered on PATH, prioritizing Verilator.
    Inferred directories must have the UCRT64 layout to avoid mixing MinGW ABIs.
    """
    explicit = environment.get('UCRT64_BIN')
    bash = _explicit_bash(environment)
    candidates = []
    if explicit:
        directory = Path(explicit).resolve()
        if not directory.is_dir():
            raise RuntimeError(f'UCRT64_BIN directory not found: {explicit}')
        candidates.append(directory)
    else:
        if bash and _msys_root(bash):
            candidates.append(_msys_root(bash) / 'ucrt64/bin')
        for name in ('verilator', 'verilator_bin', 'g++', 'cmake', 'ninja', 'bash'):
            found = shutil.which(name, path=environment.get('PATH', ''))
            if found:
                directory = Path(found).resolve().parent
                if directory.name.lower() == 'bin' and directory.parent.name.lower() == 'ucrt64':
                    candidates.append(directory)
                root = _msys_root(found) if name == 'bash' else None
                if root:
                    candidates.append(root / 'ucrt64/bin')
        # Inspect all entries: the first tool may belong to a different ABI.
        for entry in environment.get('PATH', '').split(os.pathsep):
            if entry:
                directory = Path(entry).resolve()
                if directory.name.lower() == 'bin' and directory.parent.name.lower() == 'ucrt64':
                    candidates.append(directory)
    directory = next((path for path in candidates if path.is_dir()), None)
    if directory:
        if os.name == 'nt' and bash and _msys_root(bash) != directory.parent.parent:
            raise RuntimeError('MSYS2_BASH and UCRT64_BIN select different MSYS2 installations')
        environment['PATH'] = str(directory) + os.pathsep + environment.get('PATH', '')
    elif required:
        raise RuntimeError('UCRT64 runtime not found; set UCRT64_BIN or add UCRT64 tools to PATH')
    return directory


def discover_bash(environment, ucrt=None):
    """Use an override, the selected UCRT64 installation's sibling bash or PATH."""
    explicit = _explicit_bash(environment)
    if explicit:
        if os.name == 'nt' and ucrt and _msys_root(explicit) != ucrt.parent.parent:
            raise RuntimeError('MSYS2_BASH and UCRT64_BIN select different MSYS2 installations')
        return str(explicit)
    candidates = []
    if ucrt:
        candidates.append(ucrt.parent.parent / 'usr/bin/bash.exe')
    found = shutil.which('bash', path=environment.get('PATH', ''))
    if found:
        candidates.append(Path(found).resolve())
    for entry in environment.get('PATH', '').split(os.pathsep):
        if entry:
            candidates.append(Path(entry) / 'bash.exe')
    for candidate in candidates:
        if not candidate.is_file():
            continue
        root = _msys_root(candidate)
        if os.name == 'nt' and (root is None or (ucrt and root != ucrt.parent.parent)):
            continue
        return str(candidate.resolve())
    raise RuntimeError('MSYS2 bash not found; set MSYS2_BASH or add MSYS2 tools to PATH')


def discover_tool(name, environment, ucrt=None):
    tool = shutil.which(name, path=environment.get('PATH', ''))
    if not tool:
        raise RuntimeError(f'{name} missing from configured toolchain')
    if os.name == 'nt' and name in ('g++', 'verilator_bin'):
        if ucrt is None or Path(tool).resolve().parent != ucrt.resolve():
            raise RuntimeError(f'{name} resolved outside configured UCRT64: {tool}')
    return tool
