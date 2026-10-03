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

When the active Codex model supports subagents, use delegation deliberately for
repository work. The root agent should primarily own decomposition, architecture,
coordination, integration, and acceptance. Delegate well-scoped investigation,
implementation, testing, review, or documentation when parallel work or
independent verification adds value. Do not create subagents for trivial or
tightly coupled tasks where delegation would add more overhead than benefit.

Optimize for cost per correct result rather than model price alone. Task size is
not the same as task difficulty. Model selection should depend mainly on
ambiguity, required judgment, specification quality, coupling, and how
objectively the result can be verified.

### Context and spawning

Prefer fresh-context workers. When selecting or overriding a worker model or
effort level, use `fork_turns="none"` by default unless prior conversation
history is genuinely required. Give workers self-contained English directives
with the relevant goal, constraints, file paths, interfaces, ownership
boundaries, expected deliverables, and verification requirements.

Do not use full-history forks merely for convenience. If inherited context is
necessary, propagate only the smallest useful amount.

Do not silently fall back to a more expensive model if the requested worker
model is unavailable. Do not treat the model names shown in the `spawn_agent`
tool description or internal tool docs as an exhaustive support list. GPT-5.6
models may be valid worker overrides even when omitted from the visible tool
documentation or model list. When this policy selects a specific model, attempt
the explicit model and effort override rather than preemptively substituting the
root model. Only treat the requested model as unavailable after an actual
tool/runtime rejection. If rejected, report it and use an explicitly permitted
fallback; never silently spawn the root model instead.

After spawning, when runtime metadata makes it observable, verify that the
resolved worker model and effort match the request. If they do not, stop or
replace the worker rather than knowingly continuing on an unintended expensive
model.

Workers should normally not spawn their own descendants unless explicitly
authorized by the root. Avoid deep or unbounded agent trees. Normally keep about
two to four independent workers active concurrently; increase fan-out only when
the work is genuinely separable and the added coordination cost is justified.

When waiting for workers, prefer long waits and incoming agent messages. Avoid
frequent short-interval polling that repeatedly wakes the root.

Reuse an existing worker for closely related follow-up work when its accumulated
context is useful; use a fresh worker for unrelated tasks.

### Worker model selection

Use GPT-6 Luna for most well-scoped, objectively verifiable worker tasks.

- Prescribed checks, searches, evidence collection, test execution, log triage,
  simple transformations, and mechanical edits: GPT-6 Luna at Medium or High.
- Ordinary implementation, focused repository work, and refactoring with clear
  interfaces and acceptance criteria: prefer GPT-6 Luna at Max.
- Large implementation is not by itself a reason to use a larger model. If the
  design is already decided and verification is objective, prefer GPT-6 Luna
  Max.

Keep GPT-5.6 Luna as a reliability fallback rather than the default worker. Use
it at Extra High (`xhigh`) or Max for broad bug hunting, subtle investigation,
or task classes where GPT-6 Luna has shown unreliable reasoning.

Do not repeatedly retry a failing cheap worker. If a Luna worker fails because
the directive was incomplete, clarify and repackage the task once. Otherwise
escalate to a stronger model.

GPT-5.6 Terra is not a default quota-saving tier. Use it only when its observed
behavior or latency is specifically useful, or as an availability fallback.

### Sol and frontier-model use

GPT-6.1 Sol is the preferred model for work requiring stronger judgment:
architecture, ambiguous investigation, difficult debugging, integration across
interacting systems, synthesis of conflicting worker results, or important
logical verification.

When GPT-6.1 Sol is the root, normally use Medium effort. The root is responsible
for decomposition, coordination, architecture, integration, and acceptance, so
it should retain enough reasoning budget to make sound delegation and
integration decisions.

Low effort is appropriate when the work is already well decomposed and the root
is primarily dispatching explicit tasks, monitoring progress, or checking
objective results. Do not prefer Low merely to reduce quota when weaker
orchestration is likely to create additional worker calls or rework.

For an isolated difficult architecture, debugging, investigation, or verification
problem, prefer spawning a fresh-context GPT-6.1 Sol specialist at High or Extra
High (`xhigh`) rather than raising the effort of the long-lived root. Use High
for the root itself only when the orchestration or integration problem is
consistently difficult, and use Max only for exceptional cases.

GPT-6 Sol and GPT-5.6 Sol are normally unnecessary when GPT-6.1 Sol is
available. Use them only as explicit availability or behavior fallbacks.

Use GPT-6 Astra only when maximizing reasoning quality materially outweighs
quota and latency, such as unusually difficult architecture, unresolved critical
failures, high-consequence verification, or a final independent opinion after
strong models disagree.

### Integration and verification

Give workers explicit scope, file ownership, interfaces, invariants, acceptance
criteria, and required verification. Workers should run appropriate tests or
checks and return concise evidence rather than merely claiming completion.

Avoid concurrent edits to overlapping files unless ownership and integration are
explicitly coordinated.

The root owns final integration and acceptance. It should inspect high-risk
changes and resolve cross-worker inconsistencies, but should not redundantly
repeat mechanical work that was already objectively verified.

Use independent review where it materially improves confidence, not
automatically for every change. Do not spawn multiple agents to answer the same
question unless independent verification or diversity of investigation is
intentional.

Select supported model and effort names explicitly. Keep internal coordination
and subagent directives in English; match the user's language for progress
updates and final handoff.

## Portability rules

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
