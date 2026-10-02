# Agent Notes

Read `PROJECT_MEMORY.md` before changing RTL, clock settings, BRAM layout, AHB behavior, simulation infrastructure, AGM build scripts, or software source codes. It records the verified architecture, timing caveats, test commands, directory reorganization, and current uncommitted state. basically project's histories and memories.

After any functional RTL optimization, run `scripts/regression.sh`. After any clock, mapping, or physical-layout change, also run `scripts/prepare_logic.sh`, `scripts/map_logic.sh`, and an explicit-seed fit with `scripts/fit_logic.sh`, then inspect SYSCLK and all camera PCLK entries in the generated `fmax.rpt` before treating `board.bin` as usable. AGM placement remains stochastic even with a fixed seed. BUSCLK is intentionally absent from the active design and must not be treated as a required clock.

For the MCU C++ migration, `docs/CPP_STYLE_GUIDE.md` is the canonical source for formatting, naming, header placement, and C/C++ interoperability rules. Keep `src/main.cpp` as the production MCU entry point; `src/example.c` is not a production entry point.

## Windows shell and tool execution

The MSYS2 UCRT64 `bin` directory is on `PATH`. Invoke ordinary tools directly by command name so they resolve from the configured UCRT64 environment. Do not wrap every command in a shell invocation.

Use `bash -lc` only for exceptional cases that require MSYS2/POSIX shell semantics, such as running a `.sh` script, using shell built-ins or POSIX pipelines, or invoking a tool that is available only inside the MSYS2 shell. When using `bash -lc`, use MSYS-style paths such as `/c/path/to/files`; use native Windows paths for ordinary commands and Windows-native tools.

## Git integration

When integrating a feature or refactor branch into `main`, use an explicit
non-fast-forward merge (`git merge --no-ff`) even when fast-forwarding is
possible. Do not use `--ff-only` for planned feature-to-main integration;
preserving the merge commit keeps the branch boundary visible for review and
recovery.

## Codex model and subagent orchestration

When the active agent is a Codex model capable of creating subagents, including
GPT-6.1 Sol, it should generally act as an orchestrator and make active use of
subagents for repository work instead of performing all coding itself. Delegate
well-scoped investigation, implementation, review, testing, or documentation
tasks when parallel work or independent verification will improve the result.
The main agent may still code or modify files directly when the task is complex,
when tight coordination is required, when delegation would add overhead, or
when the change is too small or coupled to split safely.

Conserve quota through appropriate delegation, not by avoiding subagents. Give
workers detailed English directives, explicit boundaries, file ownership and
verification requirements. Use GPT-5.6 Luna or Terra for most work:

- Bounded automation, prescribed checks, evidence collection, log triage and
  mechanical edits: Luna/Terra with Medium effort.
- Ordinary implementation and focused investigation: Luna/Terra with effort
  matched to ambiguity and risk, typically High or Extra High (`xhigh`).
- Substantial coding with a clear design and interface contract: prefer Luna
  with Extra High (`xhigh`) or Max effort before escalating the model. 
  Clear and detailed directives will achieve reasonable code quality with Luna.
  But, If genuinely high intensity code work, GPT-6 Sol or GPT-5.6 Sol
  can be used with Medium to High effort. But keep in in mind that GPT-6
  models are noticably slower than other models.

A large overall refactor alone is not a reason to assign every worker a
frontier model. Split off cheap, well-defined work while the orchestrator owns
the integration; preserve independent verification where it adds value.

The orchestrator should own architecture, integration and acceptance reasoning.
Escalate genuinely complex planning, investigation or verification to GPT-6
Sol, normally with Low/Light or Medium effort; use High occasionally when
warranted. Within that complex category, use GPT-6.1 Sol for the especially
difficult architecture, orchestration or critical logical-verification tasks.
Both Sol models have slow throughput and high quota cost compared with Luna/
Terra; GPT-6.1 Sol is particularly expensive, while GPT-6 Sol is somewhat less
so. Account for both latency and quota, not intelligence alone. Routine
automation and implementation should not default to either Sol model.

Select supported effort names explicitly and do not silently fall back to a
more expensive model if the preferred one is unavailable. Keep internal
coordination and subagent directives in English; match the user's language for
progress updates and handoff.

## Mandatory subagent availability and portability rules

The following rules are mandatory and must be followed without exception:

- `collaboration.spawn_agent` may support GPT-5.6 Luna and GPT-5.6 Terra even
  when the OpenAI scheme does not explicitly list those models as supported.
  Do not infer that Luna or Terra is unsupported merely because it is absent
  from that explicit listing. Use GPT-5.6 Luna or GPT-5.6 Terra when they are
  the appropriate choice.
- If the model selected for a spawn operation is unavailable, STOP THE TASK
  IMMEDIATELY and report the unavailability to the user. Do not substitute a
  different model, silently fall back, retry with another model, or continue
  the requested work with an alternative agent.
- Project-included code MUST NOT contain absolute filesystem paths. Always use
  relative paths, repository-root-relative paths, configuration values, or
  another portable path-resolution mechanism in code that another person may
  execute. Absolute paths are permitted only in scripts used directly and
  locally by the current developer, and must not be copied into reusable
  project code, committed configuration, tests, build logic, or documentation
  intended for other developers.

## Branch naming and shared policy changes

Use `main` as the integration branch, `feature/` for features, `refactor/` for refactors, `bugfix/` for ordinary bug fixes, and `hotfix/` for urgent fixes. Do not use `codex/` as the default branch prefix in this repository. Create production RTL and shared firmware changes on a dedicated feature branch; keep headless-only regression changes on `feature/headless-test`.

Make repository-wide policy changes, including updates to these agent instructions, directly on `main` as separate commits, then merge `main` into affected development branches. Preserve feature integration boundaries with `git merge --no-ff`.
