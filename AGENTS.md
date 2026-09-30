# Agent Notes

Read `PROJECT_MEMORY.md` before changing RTL, clock settings, BRAM layout, AHB behavior, simulation infrastructure, or AGM build scripts. It records the verified architecture, timing caveats, test commands, directory reorganization, and current uncommitted state.

After any functional RTL optimization, run `scripts/regression.sh`. After any clock, mapping, or physical-layout change, also run `scripts/prepare_logic.sh`, `scripts/map_logic.sh`, and an explicit-seed fit with `scripts/fit_logic.sh`, then inspect SYSCLK and all camera PCLK entries in the generated `fmax.rpt` before treating `board.bin` as usable. AGM placement remains stochastic even with a fixed seed. BUSCLK is intentionally absent from the active design and must not be treated as a required clock.

For the MCU C++ migration, `docs/CPP_STYLE_GUIDE.md` is the canonical source for formatting, naming, header placement, and C/C++ interoperability rules. Keep `src/main.cpp` as the production MCU entry point; `src/example.c` is not a production entry point.

## Windows shell and tool execution

The MSYS2 UCRT64 `bin` directory is on `PATH`. Invoke ordinary tools directly by command name so they resolve from the configured UCRT64 environment. Do not wrap every command in a shell invocation.

Use `bash -lc` only for exceptional cases that require MSYS2/POSIX shell semantics, such as running a `.sh` script, using shell built-ins or POSIX pipelines, or invoking a tool that is available only inside the MSYS2 shell. When using `bash -lc`, use MSYS-style paths such as `/d/_esp32/facial_v2_hdl`; use native Windows paths for ordinary commands and Windows-native tools.

## Git integration

When integrating a feature or refactor branch into `main`, use an explicit
non-fast-forward merge (`git merge --no-ff`) even when fast-forwarding is
possible. Do not use `--ff-only` for planned feature-to-main integration;
preserving the merge commit keeps the branch boundary visible for review and
recovery.
