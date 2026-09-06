# Agent Notes

Read `PROJECT_MEMORY.md` before changing RTL, clock settings, BRAM layout, AHB behavior, simulation infrastructure, or AGM build scripts. It records the verified architecture, timing caveats, test commands, directory reorganization, and current uncommitted state.

After any functional RTL optimization, run `scripts/run_regression.ps1`. After any clock, mapping, or physical-layout change, also run Prepare LOGIC, mapping, and a deterministic explicit-seed fit, then inspect both SYSCLK and BUSCLK in the generated `fmax.rpt` before treating `board.bin` as usable.
