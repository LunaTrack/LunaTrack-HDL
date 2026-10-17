# Timing fit profiles

`scripts/fit_batch.sh` accepts an optional version 1 JSON file through
`--profiles`. Without that option it preserves the original built-in 36-run
matrix. An explicit `--count N` takes the first N entries in the chosen list.
When a JSON file is supplied and `--count` is omitted, every profile in the file
runs.

Batch defaults are 36 built-in profiles, eight concurrent jobs and retry 3.
Use `--count`, `--jobs` and `--retry` to override them for a particular run.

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
scripts/fit_batch.sh --profiles <profile.json> --dry-run
```

`--regression-log` is optional. When supplied, the file must exist and contain
`REGRESSION PASS:`; it is copied and hashed with the batch inputs. When omitted,
no regression file is copied and the manifest records
`RegressionLogProvided: false` and `RegressionLogVerified: false`. Timing fit
success does not establish functional regression qualification. Qualification
requires SYSCLK Fmax >=160 MHz, all three camera PCLK Fmax values >=14 MHz and
nonnegative setup/hold slack. The batch manifest records each selected full
configuration, the exact profile text, and the original profile-file SHA256.

The fit input snapshot takes `board.vqm`, `board.proj`, `board.sdc`,
`board.vex`, `board.asf`, `board.pre.asf`, and `board.post.asf` from the chosen
`--map-directory`. Only generic `af_ip.tcl` and `af_run.tcl` may fall back to
the workspace `logic` directory when absent from that map directory. The full
mapping manifest is retained in batch inputs and hashed provenance.
