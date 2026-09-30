# Agent Notes

Read `PROJECT_MEMORY.md` before changing RTL, clock settings, BRAM layout, AHB behavior, simulation infrastructure, or AGM build scripts. It records the verified architecture, timing caveats, test commands, directory reorganization, and current uncommitted state.

After any functional RTL optimization, run `scripts/run_regression.ps1`. After any clock, mapping, or physical-layout change, also run Prepare LOGIC, mapping, and a deterministic explicit-seed fit, then inspect both SYSCLK and BUSCLK in the generated `fmax.rpt` before treating `board.bin` as usable.

For the MCU C++ migration, `docs/CPP_STYLE_GUIDE.md` is the canonical source for formatting, naming, header placement, and C/C++ interoperability rules. Keep `src/main.cpp` as the production MCU entry point; `src/example.c` is not a production entry point.

## Windows shell and tool execution

The MSYS2 UCRT64 `bin` directory is on `PATH`. Invoke ordinary tools directly by command name so they resolve from the configured UCRT64 environment. Do not wrap every command in a shell invocation.

Use `bash -lc` only for exceptional cases that require MSYS2/POSIX shell semantics, such as running a `.sh` script, using shell built-ins or POSIX pipelines, or invoking a tool that is available only inside the MSYS2 shell. When using `bash -lc`, use MSYS-style paths such as `/d/_esp32/facial_v2_hdl`; use native Windows paths for ordinary commands and Windows-native tools.
