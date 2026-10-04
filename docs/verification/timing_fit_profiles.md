# Timing fit profiles

`scripts/fit_batch.sh` accepts an optional version 1 JSON file through
`--profiles`. Without that option it preserves the original built-in 36-run
matrix. An explicit `--count N` takes the first N entries in the chosen list.
When a JSON file is supplied and `--count` is omitted, every profile in the file
runs.

The schema is deliberately strict. The document has exactly `version` and
`profiles`; `version` is the integer `1`. Each non-empty profile array entry has
exactly `name`, `seed`, and `settings`. `name` must be a safe, unique
case-insensitive directory name. `seed` is an integer from 0 through
2147483647; JSON booleans are rejected. `settings` must contain all six Tcl
fields with these allowed values:

| Field | Allowed values |
| --- | --- |
| `Fitting` | `timing`, `timing_more` |
| `Effort` | `high`, `highest` |
| `Skew` | `basic`, `advanced`, `aggressive`, `boosted` |
| `HoldX` | `default`, `aggressive` |
| `Skope` | `all` |
| `Tuning` | `sharpest` |

Unknown or missing fields, duplicate JSON keys, duplicate profile names,
Windows device names, the reserved `inputs` directory name, unsafe names, and
invalid setting values fail before output directories or fit processes are
created.

Run a profile-only preview without a regression log, map directory, or AGM
installation:

```sh
scripts/fit_batch.sh --profiles scripts/profiles/headless_reduced_v1.json --headless --dry-run
```

The committed six-profile file preserves the full Tcl settings from the
selected historical rows: seed 888 basic/aggressive/timing_more, seeds 123 and
1 boosted/aggressive/timing_more, seed 777 basic/default/timing, seed 42
advanced/default/timing_more, and seed 1001 boosted/aggressive/timing_more.
The first three came from the 2026-09-30 AHB32 rewrite batch; the last three
add placement diversity from the 2026-09-27 serialized-pipeline batch. Their
production results ranged from 160.102 MHz to 184.230 MHz SYSCLK with passing
production PCLKs, setup/hold slack, and route counts. Those results document
why the settings were selected; they do not predict headless timing. The
headless design has a different clock set and placement context.

No physical fits were run for this change. The recorded headless baseline was
141.965 MHz SYSCLK with negative setup slack; wait until the current design
clears the requested high-140s/150+ MHz improvement threshold before spending
time on the six-profile headless batch.

For an actual headless batch, keep the mapped-source gates and pass `--headless`
explicitly. `--regression-log` is optional. When supplied, the file must exist
and contain `REGRESSION PASS:`; it is copied and hashed with the batch inputs.
When omitted, no regression file is copied and the manifest records
`RegressionLogProvided: false` and `RegressionLogVerified: false`. Timing fit
success does not establish functional regression qualification. Headless qualification requires
SYSCLK Fmax >=160 MHz and nonnegative setup/hold slack; it skips camera PCLK
checks only in this explicit mode. The batch manifest records `Headless`,
`ProductionBoardBinUntouched`, each selected full configuration, the exact
profile text, and the original profile-file SHA256. Each candidate's
`fit_config.json` carries `production_board_bin_untouched: true`, as required
by the existing single-fit headless promotion guard. Headless candidates use
`HEADLESS_PASS` in summaries, so production batch promotion continues to
require production `PASS` results and all three camera PCLKs. To validate an
individual isolated candidate, use the existing single-fit form with
`--fit-directory ... --headless --validate-only`.

The fit input snapshot takes `board.vqm`, `board.proj`, `board.sdc`,
`board.vex`, `board.asf`, `board.pre.asf`, and `board.post.asf` from the chosen
`--map-directory`. Only generic `af_ip.tcl` and `af_run.tcl` may fall back to
the workspace `logic` directory when absent from that map directory. The full
mapping manifest is retained in batch inputs and hashed provenance.
