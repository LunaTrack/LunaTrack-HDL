# Facial V2 FPGA Project Memory

## Memory writing convention

Write readable full sentences. Separate words and metrics from their units.
Put exact paths, symbols, hashes, and commit IDs in backticks. Do not compress
prose by deleting spaces or joining prose to `PASS`, status values, or commit
IDs. When shortening a checkpoint, remove repetition or use concise sentences;
never delete word boundaries or copy compressed internal handoff shorthand into
this file. Read back every changed section before finishing.

The 2026-10-04 readability repair corrects checkpoint text that was authored
without proper word spacing. Git history confirms this was not an encoding or
newline-conversion problem. Historical results and provenance remain unchanged.

## Verilator/C++ regression migration — 2026-10-01

The current default `scripts/regression.sh` delegates to
`scripts/lib/verilator_runner.py`: six C++20 functional benches plus supported
AGM RAM validation run with Verilator, followed by the short Icarus X/reset/Z
and vendor-derived RAM comparison. SystemC is not used. Simulation source,
wrappers and independent references live in `logic/sim/verilator`; generated
models, binaries, fixtures, logs and instrumentation remain under `logic/build`.
This supersedes older Icarus-default commands/results below. The six large SV
benches and four dedicated legacy shell runners were retired after acceptance;
retrieve them from baseline commit `80b0a821cccfd6ef16d4fbbaf1b46cc38ede59eb`.
The Icarus RAM reference, existing fixture exporters and golden data are retained.

Full native/four-state suites passed seeds 1, 42 and 777, all three MAIN phase
sets at 160/14 MHz and two frames/camera. Each MAIN phase retains 100352
residuals/camera, exact 20146/19814/19886 halfwords, ownership/dependency checks
and complete drain. MED checks 458752 directed vectors; quantizer checks all
65536 pairs. SDK slave/SRAM latency 10 remains sourced from the original SDK
prefix; a mechanically generated sensitivity-list workaround for Verilator
5.050 is documented and source/snapshot hashes are recorded. No SDK source or
synthesizable project RTL was changed. All SRAM words, including untouched
lanes, are compared. Generated-copy bypass/RAM-latency/payload negative controls
passed by failing their intended monitors; FST and coverage smoke tests passed.

Three-run warm execution medians: MAIN phases 550.86 s -> 3.50 s; paired suite
637.46 s -> 4.41 s. These exclude native-only RAM/focused Icarus and compilation.
The initial native complete invocation was 101.734 s; the legacy full baseline
was 693.944 s. After entrypoint retirement/switch, all three seeds passed again;
three complete warm seed-1 invocations had a 12.046 s median, including focused
Icarus. See `docs/verification/verilator_migration_20261001.md` for
measurement details, limitations and generated evidence locations.

Use `scripts/regression.sh --seed N`, `--suite verilator|icarus|all`, `--test NAME`,
`--main-clock-mhz N`, `--trace`, `--coverage`, and existing output/SDK-path options.
An explicit MAIN clock runs only requested settings. Subsets and SDK skip are
diagnostic: only complete successful `all` runs emit `REGRESSION PASS:`.
Reuse the output directory across seeds/clocks/phases to reuse CMake/Ninja models.
Windows runner pins UCRT64 compiler/runtime paths without changing global PATH;
MSYS2 bash is used only for shell entrypoints. FST requires UCRT64 LZ4/zlib;
LZ4 1.10.0-1 was installed on this host. Operational and check-mapping docs are
`docs/VERILATOR_SIMULATION.md` and `docs/VERILATOR_COVERAGE.md`.

No RTL, clock constraint, physical BRAM, MCU production or board-binary changes
were made. No map/fit/promotion/flashing occurred; future physical changes still
require the normal project gates. Historical fit evidence below is not renewed
physical qualification by this simulation migration.

## Repository integration and source cleanup — 2026-09-27

PC/C5/protocol and AG32 transport/XCLK/assertion changes are committed separately on main, then synchronized into experimental/serialized_pipeline before the shared RTL commit. EDA sources and hardware documents are maintained on a branch from the integrated main and merged back; generated EDA artifacts remain local and ignored.

Compact timing evidence is tracked under docs/verification/serialized_pipeline_20260927. The commit cleanup removes trailing whitespace/normalizes line endings in spatial_dpcm.sv; complete sv2v output is byte-identical after newline normalization to the qualified mapping input (rtl_equivalence.json). The retained fit results remain evidence for the unchanged design; no new physical optimization, fit, bitstream promotion or flashing is part of this integration.

The default `ft::app::Application` path intentionally leaves
`TransportService::initialize()` and `TransportService::poll()` disabled;
integration preserves that user-authored state. Portable C5/PC tests and an
AG32 SDK build do not establish hardware transport bring-up.

The MCU migration on `refactor/cpp-migration` now uses direct C++17 `main` with
`ft::app::Application`. Project headers live under `src/include`; the native
protocol implementation is in `src/transport/protocol`, and the transport
service is split across control, GPIO sampling, SPI sending, and orchestration
classes. The default application path still does not initialize or poll the
transport. PlatformIO builds only project `.cpp` sources with GNU C++17,
exceptions and RTTI disabled; SDK C sources remain framework-owned.

Integration validation: the full shared RTL regression passed all three MAIN phase modes (two frames/camera), retaining the 10-clock linebuffer read/write limit. Node, portable C5 C, and Rust protocol tests passed; AG32 debug and release builds passed. EDA source/library/model bytes are preserved, the two FPC library tables use relative paths, and both schematic and PCB native-parser checks pass. See eda/VERSION_CONTROL.md and eda/version_control_checks.json for the source/generated-artifact boundary. Worktree retirement and final original-checkout reconciliation are recorded locally under logic/build/clever_pipeline_20260927/integration_20260927.

### Repository merge policy

Preserve feature branch topology in project history. Prefer an explicit
non-fast-forward merge (`git merge --no-ff`) when integrating a feature branch
into `main`, even when a fast-forward is possible. Do not use `--ff-only` for
planned feature-to-main integration unless the user explicitly requests it;
the merge commit keeps the feature boundary visible for later review and
recovery.

## Headless AG32 bring-up image — 2026-09-29

Branch `feature/headless-test` adds a test-only FPGA image and a separate AG32
bench firmware for the period before cameras, C5 and the interconnect PCB are
available. The test wrapper reuses the generated production `logic/board.v`
pin/MCU wiring but replaces only the `facial_v2` implementation. It bypasses
DVP/DPCM/Rice/bit-packing, synchronizes a GPIO-driven `cam_stabilized` input,
generates three deterministic 1,400-byte streams using small LFSRs, and
writes them through the existing AHB SRAM pipeline. GPIO4/GPIO9 toggles expose
chunk/frame events to the MCU; the bench reads marker words from the normal
SRAM window.

The test image exposes one read-only XCLK diagnostic register through the
AG32-selected `0x60000000` mem_ahb window. Its response captures registered
HRDATA and holds HREADYOUT high, following the supplied AG32 no-wait example.
Because this image has exactly one diagnostic register and the AG32 decoder
has already selected the FPGA window, it intentionally performs no local
address comparison. This test-only assumption must not be copied into a
multi-register production peripheral.

Headless verification on 2026-09-29: host simulation passed XCLK period read,
cam_stabilized gating, three streams, sixteen chunks per stream, SRAM marker
checks and one frame event per stream. Prepare and mapping passed. Seed 777,
retry 1 fit completed with 490 LUTs, 438 registers and one block RAM; final
post-route SYSCLK Fmax was 178.763 MHz with setup +0.656 ns and hold +0.615 ns.
The decompressed `logic/build/headless_test_fit/alta_db/setup.rpt.gz` shows the
worst path inside `xclk_monitor`, not on the MCU AHB diagnostic path. The
generated test `board.bin` and batch remain under the ignored headless output
directory; production `logic/board.bin` was not promoted or flashed.

The production RTL regression is not part of headless-only verification when
no production RTL changes are made. Use `scripts/run_headless_test.ps1`,
`scripts/prepare_headless_logic.ps1`, `scripts/map_headless_logic.ps1` and
`scripts/fit_headless_logic.ps1` for this image. The MCU production debug and
release builds, plus the direct-component `bench` environment, all pass.

`scripts/promote_timing_binary.ps1` supports both the original timing-batch
mode and standalone fit mode. For the headless image, first run
`scripts/promote_timing_binary.ps1 -FitDirectory logic/build/headless_test_fit -ValidateOnly`; this checks `fit_config.json`, the AGM run summary,
`alta_db/fmax.rpt`, SYSCLK Fmax >=160 MHz, nonnegative SYSCLK setup/hold slack,
and `board.bin` while skipping camera PCLK qualification. Add `-Force` only
when the qualified test image is intentionally being copied to the production
`logic/` artifacts. The validation was run without changing the production
`logic/board.bin` hash.

### 32-bit grouped AHB send — 2026-09-30

The shared AHB writer is now `AHB_MEM32_PIPELINE` in
`logic/rtl/ahb_mem32_pipeline.sv`. It groups two consecutive halfwords from
each camera into one 32-bit SRAM write while retaining a halfword write for an
odd-aligned tail or a frame-ending word. The FIFO remains one 256 x 36 M9K;
the grouped record stores two payload halfwords plus camera, frame-end and
single-word metadata. The drain path is now explicitly registered as M9K
output -> fetch -> one-hot stream decode -> address/chunk reservation command
-> AHB transaction. `HREADYOUT` only controls the final `ADDRESS`/`DATA` bus
state machine and does not feed RAM ownership or per-camera counters.
Completion-time chunk/frame toggles, ring wrapping, AHB stalls and reset
behavior remain unchanged. The intentionally non-overlapped bus transaction
and registered RAM ownership sustain one grouped write every three or four
unstalled SYSCLKs; at 160 MHz the four-clock case is 80 Mhalfword/s versus the
42 Mhalfword/s aggregate producer bound.

The direct AHB regression and aligned/staggered MAIN regression pass with the
grouped writer. `scripts/test_ag32_ahb.ps1` additionally runs the writer
against the AG32 SDK `alta_rv32_top.v` model's AHB slave/SRAM behavior,
including its 10-cycle slave latency and halfword lane masks. Because Icarus
does not parse the model's unrelated semaphore/dynamic-array CPU/DMA host
tasks, the script extracts the self-contained AHB slave/SRAM prefix into an
ignored compatibility snapshot; the latency, HREADY handshake and SRAM write
logic remain sourced from the SDK model. The complete active regression passes
MED, quantization, entropy fixtures, direct AHB, the AG32 model, and all three
160/14 MHz MAIN phase alignments with exact 20146/19814/19886 words for two
frames per camera. The direct AHB stress reached 221/256 FIFO occupancy under
its long forced stall; integrated MAIN reached six halfwords.

The original grouped writer's 36-configuration timing batch remains useful as
historical failure evidence: zero timing-qualified fits, with a best result of
105.563 MHz and an AHB RAM-to-address-counter critical path. The timing-first
rewrite was prepared, mapped and fitted with two explicit seeds on 2026-09-30:
seed 1101 reached 149.723 MHz with -0.429 ns setup slack, while seed 1102
reached 160.359 MHz with +0.014 ns setup slack and no routing errors. Seed
1102 packed 1706 logic cells, 1167 LUTs, 1203 registers and all four M9Ks. Its
worst setup path is now inside the entropy bitpacker, from `slot_hot[2]` to
`context_address_stage`; the highest-ranked AHB path has +0.177 ns slack and
registered bus output/state paths have at least +1.266 ns slack. Full reports
are under `logic/build/seed_1101_arch_rewrite_1101/` and
`logic/build/seed_1102_arch_rewrite_1102/`. The seed-1102 fit generated local
`board.bin` and `board_batch.bin` artifacts, but neither was promoted or
flashed. The post-rewrite 36-configuration batch was then run with six
concurrent jobs and retry 3 using the frozen mapped netlist and the passing
`regression_ahb32_low_risk.log` provenance. It produced PASS3, TIMING_FAIL21
and TOOL_ERROR12. The strongest candidate is
`logic/build/timing_batch_ahb32_rewrite_20260930_retry/seed888_basic_aggressive_timing_more_highest/`:
SYSCLK 162.048 MHz, setup +0.079 ns, hold +0.285 ns, zero final routing
overflow/conflict, 1698 logic slices and all reported camera PCLK limits met.
Other clean PASS candidates are `seed123_base` at 160.772 MHz and `seed1_base`
at 160.102 MHz. The batch binaries remain isolated under `logic/build/`; no
candidate was promoted or flashed. The batch CSV is
`logic/build/timing_batch_ahb32_rewrite_20260930_retry/batch_summary.csv`.

## Active shared RTL pipeline - 2026-09-26

This section supersedes the older per-camera RTL architecture below; older timing results remain historical.

### Latest speculative NEAR reconstruction and RAM output FFs - 2026-09-27

This section supersedes the CE restoration timing status below. Current SYSCLK is160 MHz and all four M9Ks remain occupied; NEAR2 math and packed output format are unchanged.

- Bitpacker predecodes camera-specific length>8 in the existing ingress FFs. AHB256x36 RAM enables both internal output FFs and removes35 external snapshot FFs, retaining read delivery, stalls, events and one word/two clocks. Quantizer uses q7+one-hot correction5 ROM, PORTA_OUTREG=yes and five parallel preclamped candidates40 FFs; four stages with aligned metadata. The registered result drives RAM directly, removing redundant WRBACK FFs.
- Equal-rate14 MHz camera CDC spacing is at least11, but arbitration can compress RAM reads to9 clocks. MED samples A one clock after its RAM read; a matching same-edge reconstruction commit must bypass old A. Actual read/write remains10, live CDC use8/10, CDC/write13/15. The monitor now tracks two adjacent-column reads and actual context readiness rather than demanding write completion before every next read. Contract violations remain UB; no backpressure hardware added.
- Unpacked A memory plus write-first bypass caused memory_dff to eliminate8 MED A sample FFs and merge camera select/comparison into one clock. Initial36 batch: PASS2/TIMING_FAIL34/TOOL_ERROR0, best168.634, median149.813 MHz. Fixed packed three A lanes with lane-specific ordinary always_ff restore26 MED sample FFs without new keep or explicit dffeas. Final map969 LUT/1093 FF/4 M9K versus906/1098/4 baseline.
- Final full scripts/run_regression.ps1 passes MED497054, quant65536, Rice27384/packed57292, AHB11000 per camera with wrap/stall/reset/cadence, and all three actual MAIN phase modes160/14 (two frames/camera, exact20146/19814/19886 words). Nine additional phase prefixes pass; a no-bypass negative control catches stale MED context. Original vendor quant/AHB tests and4096-cycle x36 model comparison pass.
- Final same36-settings/jobs6/retry3 batch: PASS24/TIMING_FAIL12/TOOL_ERROR0, best184.230, clean median164.745 MHz. Baseline15/18/3, best173.190/median158.504. Matched clean pairs33, median delta+0.883 MHz; single fit per setting does not establish repeat success probability.
- Bestseed777_basic_default_timing_highest: SYSCLK184.230/setup+0.822/hold+0.285, slices1541/2112, all PCLK14 pass, native exit/errors/final overflow/conflict0. User coverage97.9%, inactive BUSCLK absent. Binary `logic/build/timing_batch_clever_pipeline_fixed_a_20260927/seed777_basic_default_timing_highest/board.bin`, SHA256BE31ED23BBDA6785A1A2230A6B15FB39F4E4CCCF8410BF61C39576DE35C40E7E. Current VQMD8B740A56A64DB48E104236355A19144465535A5D6D3B286361E57354C044CD1 matches all36 final fits; source/settings/netlist/binary audit passes.
- Evidence: logic/build/clever_pipeline_20260927/SUMMARY.md, final/{regression.log,map/,mapping_checks.json,final_audit.json,batch_analysis.json}, timing_batch_clever_pipeline_fixed_a_20260927. Initial failed-stage batch and rejected mapping experiments are preserved separately. Root logic/board.bin remains303A2F095DFC4F2E1B387D8DB0D7A3940002364CBDF3282898BAAF65989A3A71; no promotion/flashing.200 MHz operation is not established.
- Build cleanup on 2026-09-27, authorized by the user: removed 41 older logic/build entries (5.273 GiB). Retained clever_pipeline_20260927 and the complete final timing_batch_clever_pipeline_fixed_a_20260927. Small historical comparison summaries/settings are preserved under clever_pipeline_20260927/final/historical_reports; older build paths in the historical sections below may no longer exist. final_audit.py now uses the preserved baseline settings and passes after deletion. Current RTL/C sources, final netlist, regression log, best-fit binary and root board.bin were unchanged. Deletion inventory/hashes: clever_pipeline_20260927/final/cleanup_manifest.json.

### Latest CE restoration and bitpacker ROM output FF - 2026-09-27

This section supersedes the forced-MUX_REGISTER timing status below. Current RTL retains NEAR=2 quantization and the one-M9K packed bitpacker ROM. SYSCLK is160 MHz; BUSCLK remains removed.

- common.sv now uses LOAD_REGISTER with ordinary always_ff/load semantics. Removed the kept feedback mux/explicit dffeas branch, AGM_MUX_REGISTERS, -MuxRegisters simulation/build options and the now-unused model (archived under before/sim). Mapping may infer CE or data muxes normally. AHB ownership/counters/FIFO behavior is unchanged.
- Bitpacker PORTA/B_OUTREG=yes replaces its existing32-bit external S0 control/context FF capture. Payload/valid/slot stay on the same edge; the three-clock camera recurrence and pipeline latency are unchanged. ROM INIT, compressed C/S addresses, packed halves and quant ROM are preserved. Original vendor RAM and adapter entropy regressions pass. Native bitpacker ROM Clock->DataOut arc falls3.240 ->1.006 ns.
- Area: previous forced1240 LUT/1204 FF/4 M9K -> CE906/1130/4 -> final906/1098/4. First historical ROM application alone reduced bitpacker LUT346 ->262; historical whole-chip Fmax does not isolate ROM effect because AHB changed concurrently and repeated fits varied.
- Completed two same36-setting diverse batches, jobs6/retry3, preserving the original24 rows plus12 alternatives. Previous forced: PASS3/TIMING_FAIL21/TOOL_ERROR12, best163.800 MHz, clean median153.035. CE-only:9/22/5, best167.280, median156.201. Final CE+ROM output FF:15/18/3, best173.190, median158.504. Matched clean-setting median change: CE vs forced+3.4835 MHz/22 pairs, output FF vs CE+3.527 MHz/28 pairs, final vs forced+7.562 MHz/23 pairs. These are descriptive one-fit-per-setting comparisons, not repeated-success probabilities.
- Best final candidate: `logic/build/timing_batch_ce_rom_review_outreg_20260927/seed42_advanced_default/board.bin`, SHA2565BA320C96E550769C4BC6BBF290F91308C747FD41CEF20F84690173C3F0A47F0; seed42/advanced/default HOLDX/timing_more/highest/retry3. SYSCLK173.190/setup+0.476/hold+0.356 ns,1476/2112 slices(69.89%), zero tool errors/warnings/final route0/0, all PCLK14 constraints pass. Global worst is bitpacker ingress1->mailbox payload data. Quant ROM->q+0.691, AHB RAM->snapshot+0.902; actual control-pin path+1.014. clken_ctrl in the clock tree is not proof that enable data logic is critical; all35 AHB snapshot FFs have constant ena1. User timing coverage is97.8% (5589/5715 connections); timing qualification is within the recorded constraint coverage.
- Final scripts/run_regression.ps1 passes MED497054, quant65536 pairs, Rice27384/packed57292, AHB11000 words/camera wrap/stall/reset/cadence, and actual aligned/staggered MAIN160/14 two frames/camera exact20146/19814/19886 words. Physical linebuf read/write10 clocks(limit11), last live CDC-slot use8/10, minimum spacing11, CDC-to-write13/15. Context/ownership diagnostics pass; no overrun/backpressure hardware added.
- Final Prepare/map pass. VQM SHA2565EC7D8D11BC24CCF94165F2528F678E5DFEFCE7B38F0C46842DE607EDC4B0275 exactly matches all36 final fits and the pre-cleanup outputreg experiment. Current source/manifest hashes, source snapshot, all36 settings/netlists and15 passing binaries checked by final_audit.json. Evidence: logic/build/ce_rom_review_20260927/SUMMARY.md, ANALYSIS.md, final/map/, final/rtl_snapshot/, regression_final.log and timing_batch_ce_rom_review_{ce,outreg}_20260927. One isolated cleanup map hit a Tcl stdout error and was excluded; a separate retry and final map succeeded with the same VQM.
- Root logic/board.bin remains SHA256303A2F095DFC4F2E1B387D8DB0D7A3940002364CBDF3282898BAAF65989A3A71. No promotion/flashing. Fifteen saved160 MHz candidates qualify, but fit variation remains;200 MHz is not established.

### Latest SYSCLK-only cleanup and diverse batch - 2026-09-27

This section supersedes the compatibility-port/legacy-module and timing status below. The diverse36 batch is complete and three current-RTL 160 MHz candidates pass; repeated-fit robustness is not established.

- Removed BUSCLK from board.ve, MAIN, facial_v2 wrapper and camera asynchronous clock groups. Vendor Prepare always emits bus_clock/bus_clk, so scripts/prepare_logic.sh reproducibly removes the unused generated interface. PLL primitive output3 remains an unused physical port. Active SYSCLK stays160 MHz and camera PCLK constraints stay14 MHz; camera XCLK remains PLL output4.
- Archived pre-cleanup files under logic/build/sysclk_cleanup_20260927/before, then removed five retired RTL files and ten dedicated legacy testbenches. Removed inactive per-camera prefixes from spatial_dpcm.sv, rice.sv and bitpacker.sv, QUANT_STRENGTH and PIPELINE3_ACTIVE build guards. Active regression no longer runs retired CDC/AHB/BRAM tests; entropy fixture references remain for format coverage.
- Historical pre-removal run `scripts/run_regression.ps1 -MuxRegisters` passed MED497054, quant65536 pairs, Rice27384/packed57292, AHB11000 words/camera wrap/stall/reset/cadence, and actual MAIN aligned/staggered160/14 with two frames/camera, exact20146/19814/19886 words. The `-MuxRegisters` option and forced-mux branch are no longer part of the active script or RTL.
- Initially ran a reduced eight-setting batch with three concurrent fits/retry3. User explicitly rejected reducing the existing matrix. Restored the original24 configuration rows verbatim, AffinityMask and execution queue, added12 skew/hold/fitting/effort alternatives, defaults36 total/six concurrent/retry3. All fits use private copies of one frozen netlist/configuration and require SYSCLK>=160, all PCLK>=14, nonnegative setup/hold, no tool errors and final routing0/0. Missing inactive BUSCLK is no longer a failure. scripts/promote_timing_binary.sh uses this qualification plus the binary hash; it has not been executed.
- Reduced batch results: one clean PASS seed42/basic160.026 MHz/setup+0.001 ns/hold+0.359 ns, three clean TIMING_FAIL and four TOOL_ERROR. The margin is extremely small. Reports: logic/build/timing_batch_sysclk_cleanup_20260927. Diverse36 batch: logic/build/timing_batch_sysclk_diverse36_20260927; progress log and summary under logic/build/sysclk_cleanup_20260927/{batch36.log,SUMMARY.md}. Root logic/board.bin remains SHA256303A2F095DFC4F2E1B387D8DB0D7A3940002364CBDF3282898BAAF65989A3A71; no promotion/flashing.
- Diverse36 completed: PASS3 / clean TIMING_FAIL21 / TOOL_ERROR12. Best seed777/basic/aggressive HOLDX/timing_more/highest is163.800 MHz, setup+0.145 / hold+0.576 ns,1824/2112 slices (86.36%). Other passes: seed42/basic/aggressive162.999,+0.115/+0.540; original-row seed7/advanced/default161.031,+0.040/+0.285. All pass images have native exit0, zero errors/warnings, final routing0/0, all camera PCLK constraints pass and user coverage98.1%. The earlier same-settings seed42/basic run160.026 versus162.999 demonstrates variation in physical fitting of one fixed netlist, not af-map variation.
- Best current image: logic/build/timing_batch_sysclk_diverse36_20260927/seed777_basic_aggressive_timing_more_highest/board.bin, SHA256A1C6CD6E382CCB9B45D0A0E217D154FE2A0749DEFBEA1A551BE318AF6DBFFE9D. Best SYSCLK path is bitpacker control M9K -> s0[29] FF+0.145 ns; quant ROM -> reconstruction[9]+0.463; linebuf M9K -> C-context+0.532; AHB M9K -> ram_snapshot+0.578. ROM clocks/enables remain constant; clock-tree clken_ctrl names alone do not imply gated FF data enables. Full evidence: batch_summary.csv and each candidate's final alta_db/fmax.rpt, setup/hold reports and console.log; consolidated Korean SUMMARY.md and runs36.json in logic/build/sysclk_cleanup_20260927. Passing saved images have narrow margin, and no hardware validation has been performed.

### Latest one-M9K bitpacker and NEAR=2 Quant-Recon - 2026-09-27

This section supersedes the shift quantizer and ROM proposals below. Functional verification passes; no new 160 MHz timing-qualified image has been obtained.

- Bitpacker control/context now occupy one packed M9K. Two 18-bit read ports access separate256-entry halves in parallel, with independent8-bit address FFs. Address is C4/S4, normal S=min(L,8), flush S9. The control and keep/carry results remain16 bits each; original three-clock camera recurrence and LOW16/HIGH-remainder word format are unchanged. Flush selects S9 directly, avoiding L31 encode/decode on the address path.
- consts::NEAR=2, NEAR_DENOM=5, SQ_SIZE=7, DPCM_QUANT_LATENCY=3. DPCM_QUANT uses a512x18 static ROM with10 useful bits: signed q7 and correction3=r-5*q, range-2..2. Subtract FF -> synchronous ROM -> correction FF reconstructs clamp(original X-correction). X/frame_end/sel/valid metadata is aligned to all three stages. Division/multiply is constant initialization only. Payload has no reset; valid resets. Legacy QUANT_STRENGTH remains only for inactive compatibility modules.
- Quantizer tests exhaust all65,536 X/predictor pairs, compare against decoder-side clamp(P+5*q), verify error<=2, three-stage/tag/bubble/reset/clipping behavior, and pass both the Icarus adapter and original vendor RAM model. The adapter adds PACKEDMODE half-address replacement;512 address pairs match the vendor model and all INIT bits. Bitpacker passes behavioral and actual dffeas mux-register branches plus original vendor RAM simulation:27384 Rice codes/57292 packed words and stored legacy entropy-format fixtures.
- Final full scripts/run_regression.ps1 passes aligned/staggered actual MAIN at160/14 MHz, two frames/camera with exact20146/19814/19886 words. Physical linebuf read-to-write10 clocks (limit11), last live CDC-slot use8/10, minimum CDC spacing11, CDC-to-write13/15. Context/ownership/overrun diagnostics pass. Shared AHB11000 words/camera wrap/stall/reset/cadence passes, max outstanding219. On these three images, packed payload is2.506% smaller than the preceding floor(r/4) codec; this is sample-dependent.
- Prepare LOGIC and final map pass:1240 LUT /1204 FF /4 M9Ks, versus1234/1156/4 before (+6 LUT,+48 FF). BRAM ownership is line buffer1, AHB FIFO1, bitpacker1, quantizer1. Independent VQM inspection checks512 packed control/context entries and512 quant entries, constant ROM clocks/reads, disabled writes, constant ena for all298 forced mux FFs and all51 quantizer FFs. Final VQM SHA25683AFD59A0810FF83DDB35F12EE7A7FBE06E2958909832CF20C5023BB2F9AFEF8; final sources/fitted hashes match.
- Three individually invoked seed777/retry3 native fits, no batch: initial address encode/decode RTL151.630 MHz, setup-0.345/hold+0.511, zero tool errors/final route0/0 (clean timing fail). Final direct-S RTL boosted reports153.492,-0.265/+0.615 but4 earlier routing errors; basic reports145.455,-0.625/+0.615 but2 earlier routing errors. Both final route0/0 and native exit0, yet both are TOOL_ERROR and excluded. Final fits use1833/2112 and1844/2112 slices, coverage98.1%; all PCLK constraints pass and inactive BUSCLK is absent. No additional fit or promotion/flashing was performed. The previous163.827 MHz image uses the old shift quantizer and does not qualify this new NEAR RTL.
- Diagnostic final paths: boosted worst line-buffer M9K -> C-context FF-0.265 ns; bitpacker+0.110, AHB+0.107. Basic worst AHB camera-acceptance -> offset counter-0.625; quant ROM -> reconstruction sign-0.090; bitpacker+0.512. These errored runs are diagnostic only. New quant arithmetic/context and AHB routing still need timing closure before deployment.
- Scalar reference now generates NEAR fixtures and asserts reconstruction bounds; retained codec_reference.js is marked legacy. Receiver reconstruction is clamp(P+5*q); PC currently implements record validation, not image decoding. docs/SHARED_IMAGE_CODEC.md documents the active codec and protocol/README.md links it. Transport envelope/header layout is unchanged. Evidence: logic/build/near2_packed_rom_20260927/{SUMMARY.md,packed_ram_model.log,vendor_quant.log,initial_rtl/,final/}. Final regression SHA2564E5AE025A1F0230855C94976697D7552F195184A99B297EA8AAB4AB0C88465D0. Root logic/board.bin remains unchangedSHA256303A2F095DFC4F2E1B387D8DB0D7A3940002364CBDF3282898BAAF65989A3A71.

### Latest 160 MHz restoration and NEAR ROM feasibility - 2026-09-27

This section supersedes the 200 MHz clock target below. The active RTL is still iter9_ahb_ram_stage; NEAR ROM and bitpacker ROM merging are proposals only.

- board.ve is restored to SYSCLK 160 / BUSCLK 80 MHz, and scripts/run_regression.ps1 defaults to 160 MHz again. Prepare LOGIC and fresh mapping succeed. Mapping remains 1234 LUT / 1156 FF / four M9Ks. The new 160 MHz VQM SHA256 is EFB0318C328C0248A82055CD6B8E1675C71C3D3FD9636C754D6653A5F2D66F44, identical to the preceding qual160 netlist and its retained timing-passing seed777 image. No functional codec RTL changed.
- One fresh native fit, explicit seed777/retry3 with the preceding boosted settings, routes cleanly but fails SYSCLK: Fmax155.473 MHz, setup -0.182 / hold +0.600 ns; zero errors/warnings, routing overflow/conflict0/0, 1786/2112 slices, coverage98.1%. Worst path is Rice zigzag[6] to codeword[12] SyncReset, data5.821 ns/skew-0.053. All camera PCLK constraints pass; BUSCLK is inactive/absent. Previous same-netlist 163.827 MHz passing image remains preserved; this new image is not timing-qualified. No promotion/flashing or extra fit was performed.
- NEAR ROM arithmetic is exhaustively checked for all65,536 X/predictor pairs separately at NEAR0/1/2. The ROM must return quantized residual q and dequantized difference, rather than absolute reconstructed pixel. Signed delta is9 bits, but storing its low8 bits and reusing q's sign bit recovers it exactly for these NEAR values: NEAR2 needs7+8=15 bits, NEAR1 needs8+8=16. Reconstruct with a signed10-bit predictor+delta sum and clamp. NEAR2 keeps existing SQ_SIZE7 and guarantees absolute error<=2 versus current floor(r/4) maximum3; codec golden/receiver reconstruction must change together if implemented.
- No M9K remains free: the two bitpacker ROMs now consume both formerly spare blocks. A proposed merge compresses normal L to min(L,8) and encodes flush as S9, using an8-bit C/S address. The combined32-bit control/context output has160 meaningful combinations and fits one256x36 physical M9K, freeing a block for quantization. All512 original C/L initialization entries are mathematically equivalent after compression; vendor36-bit ROM packing/model, mapping and timing are untested. Proposed three-stage Quant-Recon adds2 clocks, making expected linebuf read-to-write10; a separate clamp FF would make11. Dependency/valid/tag/X/frame ownership must be reverified in simulation when implemented.
- A further NEAR2 encoder optimization stores q7 plus signed correction3, where correction=r-5*q is -2..2. Reconstruct from the delayed original X as clamp(X-correction), algebraically identical to predictor+5*q. The10-bit ROM output and reconstruction equivalence are checked across all65,536 pairs. This removes a general9-bit delta operand from the encoder's reconstruction adder; timing benefit remains unverified. The receiver still needs predictor+5*q because original X is unavailable there.
- Fresh full scripts/run_regression.ps1 passes at160 MHz, including both aligned/staggered actual MAIN, two frames/camera, exact20766/20240/20378 words, MED/entropy/AHB wrap/stall/reset/cadence cases. Physical linebuf read-to-write remains8 clocks; minimum CDC spacing11, last live use8/10 and CDC-to-write11/13. Regression log SHA256 E1B1416DA3E691F22CABD3F4B7BAFE922958918F9ED6AC98C8C42E0E94316F90. Evidence: logic/build/clock160_near_review_20260927/{SUMMARY.md,ROM_PROPOSAL.md,rom_feasibility.json,verify_rom_feasibility.py,regression.log,prepare.log,map_final/,fit_seed777/}. Root logic/board.bin is unchanged.

### Latest 200 MHz target / forced data mux / AHB RAM stage - 2026-09-27

This section supersedes the one-ROM implementation and timing results below. Current source is iter9_ahb_ram_stage; earlier candidates and images are preserved separately.

- board.ve now requests SYSCLK 200 / BUSCLK 100 MHz. BUSCLK is an inactive compatibility port; active MAIN codec/DMA uses SYSCLK. Initial 200/80 Prepare failed the PLL integer-divider condition, so BUSCLK follows SYSCLK/2. Root generated wrapper/settings are 200 MHz. Separate qualification uses an actually prepared 160/80 PLL wrapper/configuration, not a relaxed constraint on a 200 MHz image.
- common.sv adds MUX_REGISTER. The AGM_MUX_REGISTERS branch instantiates kept dffeas cells with ena=1 and a kept D-input feedback mux; resettable controls and unreset payloads are separate. The behavioral branch preserves load/reset semantics. scripts/map_logic.ps1 enables PIPELINE3_ACTIVE + AGM_MUX_REGISTERS and records defines/mapper hashes. dffeas_icarus.sv models the used reset/preset/enable configuration. A ternary self-hold alone can re-infer CE; a clken_ctrl clock-tree name is not evidence of a nonconstant enable path.
- AHB owns registered camera acceptance replicas, current wrap/carry/borrow/chunk flags and split offset 8/3/4-bit increments / chunk 5/3/2-bit decrements. Pointers, held/address/completed payload and valid state use data-input muxes. The completed payload omits 15 unused offset FFs. RAM reads its head every clock; rd_ptr advances on read_pending at result capture. The final ram_snapshot always-running FF isolates M9K output from the holding mux. read_delivery bypasses to a free address stage, or parks in stage_word during stalls. Exclusive ownership is asserted in simulation. One word/two clocks, ring addresses and completion-time interrupt/frame toggles remain unchanged; a new stalled-backlog cadence test passes both FF branches. No backpressure/overrun protection hardware was added.
- Bitpacker uses both formerly free M9Ks: 512x18 control ROM and 512x18 keep/carry ROM, each logically 16 useful bits. INIT_VAL is static and independently checked for all 1024 physical words. L=31 is an internal flush entry; input length stays 1..16. External address FFs and S0 control FFs separate selection, RAM output and prediction. Forecasts start from registered S0, with two input FFs, per-camera early length caches and three rotating count-history FFs. Camera slots remain three clocks and the ordered two-nibble LOW16 emit/HIGH remainder format is preserved. DPCM is unchanged in this turn.
- Final current map is 1234 LUT / 1156 FF / four M9Ks, versus the preceding one-ROM 854 / 964 / three (+380 LUT, +192 FF, +1 M9K). The passing current fit uses 1790/2112 physical slices (84.75%); M9Ks are full. verify_mapping.py confirms ena=1 for all 75 arithmetic counter FFs, 300 explicit mux FFs and every other AHB/bitpacker FF; ROM clocks/reads are constant and writes disabled. Current 200 VQM SHA256 C575E110ACBCFB31FA88AD866838CA6DFE73DD3D7AADE23741B54AD89CA8F1FE; separate 160 VQM EFB0318C328C0248A82055CD6B8E1675C71C3D3FD9636C754D6653A5F2D66F44. Current-source hashes and fitted netlists match.
- Full scripts/run_regression.ps1 -MainClockMHz @(160,200) passes all four actual MAIN aligned/staggered cases, two frames/camera with exact goldens (20766/20240/20378 words), 497054 MED predictions, 27384 Rice codes / 57292 packed words, stored format fixtures and 11000 AHB words/camera wrap/stall/reset recovery (max outstanding 219). Additional AHB cadence cases pass both behavioral and primitive FF branches. Bitpacker/common/Rice are unchanged since the separately passing iter8 primitive entropy run; their source hashes match. Physical linebuf read/write stays 8 clocks; CDC minimum spacing 11/14 at 160/200 MHz, last live use 8/10 and CDC/write 11/13. Dependency/overrun diagnostics pass under the existing equal-PCLK<=14 MHz, SYSCLK>=160 MHz contract.
- Final RTL 160 MHz fits, explicit seed777/retry3: boosted first 163.827 MHz, setup +0.146 / hold +0.615 ns (pass); same boosted/seed repeat 152.462, -0.309/+0.403 (fail); basic skew comparison 161.525, +0.059/+0.567 (pass). All three have routing 0/0 and no errors/warnings; camera PCLK passes, coverage 98.1%, BUSCLK absent/inactive. This is two saved passing images across different skew settings, not robust identical-setting closure.
- Current 200 MHz fits: boosted seed777 164.718 MHz, setup -1.071 / hold +0.536 ns (clean fail); boosted seed666 native exit1 / error8 / no final Fmax; basic seed777 172.444 MHz / -0.799/+0.288 but error2 (excluded). Earlier iter7 reached clean 185.805 MHz against 200 MHz but is different RTL and also fails 200. In all, nine RTL candidates / 28 completed individual fits were examined, all retry3; no outer batch driver. Most settings remain timing_more/highest/aggressive HOLDX/boosted SKEW/all SKOPE/sharpest TUNING, with two final basic-skew diagnostics. Errors or final route overflow/conflict exclude a fit even if native exit0 or setup>=0.
- Passing current boosted 160 MHz path limits: AHB M9K->ram_snapshot +0.146 ns, bitpacker S0 flush/count->ROM address +0.569, DPCM CDC-valid->arbiter +0.653. Same-source repeated fit fails a mailbox flag->payload path (data4.655 ns, skew-1.269 ns); 200 fit fails DPCM sample->MED compare (data3.780, skew-1.526). CE removal is proven but Fmax is not monotonic; routing/clock skew and roughly85% slices remain significant. Do not attribute the fixed-netlist repeated-fit variation specifically to af-map.
- Evidence: logic/build/timing_200_20260927/{SUMMARY.md,FIT_TABLE.md,runs.json,iter9_ahb_ram_stage/}. Current boosted passing 160 image: iter9_ahb_ram_stage/qual160/fit_seed777/board.bin, SHA256 998E9147C4460E2861BE8E8C0C6447DE03BAC84CABAD2FEEB1EE821F0816B6C2. Root logic/board.bin remains SHA256 303A2F095DFC4F2E1B387D8DB0D7A3940002364CBDF3282898BAAF65989A3A71; no promotion/flashing. Current root 200 MHz configuration is not timing-qualified. Final full regression used the pre-cadence AHB test preserved under regression_sources; the later cadence test separately passes the same final RTL in both FF branches.

### Previous bitpacker C/L ROM and counter-enable follow-up - 2026-09-27

- BITPACKER3_PIPELINE now uses one C/L control ROM, logically 512 x 16 / physically one 512 x 18 M9K. Address `{C[3:0], L[4:0]}` yields first/second nibble masks, first/second emit flags and next C. It reads one slot ahead using stage-1 predicted-count forwarding and incoming-length bypass, then stage 0 captures the ROM result alongside the actual issue payload. Runtime size/count arithmetic is removed; the three-clock camera slot, ordered nibble format, stage-2 buffer forwarding and flush/output schedule remain intact. Bundled inferred-RAM rules allow only zero initialization, so final RTL uses alta_ram9k INIT_VAL directly in 18-bit mode; no installed library edits or runtime initialization.
- AHB registers camera-specific accept bits and an unconditional ingress payload before destination reservation, adding one ingress clock. Offset/chunk counters update unconditionally with 0/1 arithmetic and the same wrap/reload conditions; all 75 counter FFs map with constant ena=1. One-hot acceptance also selects offsets. Consecutive same-camera words, stalls, destination/event correspondence and completion-time interrupts remain verified. DPCM is unchanged. Holding AHB pointer/payload/control state remains ownership-sensitive; a simple ternary self-hold rewrite can infer the same CE again. Clock-tree clken_ctrl names alone are not evidence of critical enable data paths.
- Final full scripts/run_regression.ps1 with the existing vendor-derived alta_ram9k model added to entropy/MAIN inputs passes, including 27384 Rice codes / 57292 packed words, stored format fixtures, 11000 AHB words/camera with wrap/stall/reset recovery (maximum outstanding 219), and actual aligned/staggered MAIN at 160/14 MHz with two frames/camera and exact goldens. MAIN maximum occupancy 4; DPCM read-to-write remains 8 clocks, minimum CDC spacing 11, last live use 8/10 and CDC-to-write 11/13 clocks. Dependency monitors pass.
- Prepare LOGIC and accepted map_primitive/ succeed: 854 LUT / 964 FF / three M9Ks, versus 939 / 940 / two previously (-85 LUT / +24 FF / +1 M9K). One M9K remains free. verify_mapping.py independently checks all 512 physical ROM INIT entries, constant ROM read/clock enables, disabled writes and all counter FF enables. Mapped VQM SHA-256: 426281128D4B0FC4108A4DADFC86EE7155141BC2675966E3EC815D2556E4680B; source/fitted hashes verified and RTL snapshot retained.
- Three native explicit-seed fits, all retry 3 with unchanged timing settings: seed666_a 160.979 MHz, setup +0.038 / hold +0.543 ns (pass, 1376/2112 slices); seed666_b 158.629 MHz, -0.054 / +0.507 ns (fail); seed777 133.458 MHz, -1.243 / +0.516 ns (fail). All have zero errors/warnings and routing overflow/conflict 0/0; camera PCLK passes, user coverage 97.5%, BUSCLK inactive/absent. LUT/enable improvement is verified; Fmax gain and repeated-fit robustness are not established. Global worst paths are second-append data selection or ROM output-to-stage-0 FF routing/skew, while the passing run's HREADY/read_issue-related ClkEn path remains near limit at +0.078 ns. AHB and DPCM setup pass in all three fits.
- Reports: logic/build/packer_rom_clken_20260927/SUMMARY.md, regression.log, mapping_checks.json, map_primitive/, rtl_snapshot/ and three fit directories. map_complete/ is the rejected inferred-ROM attempt; inferred_rom_regression.log is an earlier behavioral-array run and is excluded from final qualification. Current passing image: fit_seed666_a/board.bin, SHA-256 BA37136409C9B7000540366EE20B73B2322436D56FE9571BBF452FCFEA533898. Root logic/board.bin remains unchanged; no promotion or flashing.

### Previous fixed-netlist timing follow-up - 2026-09-27 (one of three fits passed)

- AHB FIFO RAM now reads its head every clock; existing read_pending ownership accepts only issued results. Mapped ClkEn1/ReB are constant 1, removing the HREADYOUT-to-M9K-enable path. Logical retirement, stalls, ordering, completion-time interrupts and one-word/two-clock service are preserved. DPCM adds a quantizer input snapshot (data/predictor/tag/X/frame_end) and matching metadata delay, separating camera selection from arithmetic without extending live-slot use. Bitpacker registers a one-hot second-nibble-size decode before its constant masked append; its three-camera slot/forwarding/flush schedule is unchanged. No ROM/backpressure hardware was added.
- Full scripts/run_regression.ps1 passed after final RTL edits, including exhaustive entropy format checks, AHB ring/stall/reset cases, and aligned/staggered actual MAIN at 160/14 MHz with two frames/camera and exact goldens. Line-buffer physical read-to-write is now 8 clocks (limit 11); minimum CDC spacing is 11, last live-slot use remains 8/10 clocks and CDC-to-physical-write is 11/13 clocks. Previous-context readiness and no live-slot overwrite are checked separately and pass; full CDC-to-write latency is not the pixel-period deadline.
- Prepare LOGIC passed; two fresh maps produced identical gen.v and board.vqm SHA-256 values. Mapping is 939 LUT cells / 940 FFs / two M9Ks (+3 LUT / +30 FF over the preceding reservation experiment). All three subsequent fits use one fixed mapped netlist: 5EC2AA8E99678A0693C238AAD41B4C62B834D5DAAA34EB9509BF5647E6439408. These mapping repetitions showed no variation; repeated fitting varies despite fixed netlist/seed, so do not attribute the observed variation specifically to af-map.
- Three explicit native fits, all retry 3 and timing_more/highest/aggressive HOLDX/boosted SKEW/all SKOPE/sharpest TUNING: seed666_a 147.907 MHz, setup -0.511 / hold +0.542 ns (fail); seed666_b 165.207 MHz, setup +0.197 / hold +0.513 ns (pass); seed777 157.704 MHz, setup -0.091 / hold +0.483 ns (fail). All have zero tool errors/warnings and final routing overflow/conflict 0/0; all camera PCLK constraints pass. BUSCLK remains inactive/absent from final Fmax. The passing run uses 1398/2112 physical slices (66.2%) and 97.6% user timing coverage. DPCM setup passes in all three (+0.231/+0.831/+0.324 ns); remaining worst paths are bitpacker slot-to-size selection and packed-output tag-to-AHB reservation-counter clock enable.
- Current-source timing-qualified candidate is logic/build/pipeline_timing_20260927/fit_seed666_b/board.bin, SHA-256 2FB58561D03A6F10E02E16C984078D6AC8AB4250BE9AE2667116033185E833F1. Full evidence: logic/build/pipeline_timing_20260927/SUMMARY.md, regression.log, mapping_repeat.json, map_complete/, map_repeat/ and the three fit directories. Current source/netlist hashes are verified. Root logic/board.bin is unchanged; no promotion or flashing. A single passing saved candidate does not establish consistent repeated-fit closure or hardware validation.

### Previous AHB reservation experiment - 2026-09-27 (timing failed)

- AHB_MEM16_PIPELINE now reserves the per-camera ring offset and chunk boundary when accepting word_in, then enqueues a registered 35-bit record `{offset[14:0], chunk_end, sel[1:0], frame_end, data[15:0]}`. The existing 256 x 36 physical mode still occupies one M9K; whole-board RAM usage remains two M9Ks. Address/data stages consume saved metadata, and chunk/frame toggles still publish only on completed AHB data phases. One enqueue clock was added; input acceptance remains one word/clock and unstalled AHB service one word/two clocks. Overrun remains UB.
- BITPACKER3_PIPELINE and DPCM3_PIPELINE were not changed. Full scripts/run_regression.ps1 passed. New shared-AHB cases exercise consecutive same-camera reservations, forced stalls at chunk/frame boundaries and reset with queued/in-flight work followed by a fresh ring restart. The 11000-word/camera ring/stall test reached 218 outstanding words; aligned/staggered MAIN golden streams and DPCM dependency checks passed unchanged (physical read-to-write 7 clocks; final live use 8/10 clocks).
- Prepare LOGIC and complete mapping passed: 936 LUT cells / 910 FFs / two M9Ks. Exactly one native fit invocation used seed 666, retry 3, timing_more / highest / aggressive HOLDX / boosted SKEW / all SKOPE / sharpest TUNING. Explicit seed records provenance but does not imply bit-identical repeatability. No outer seed batch or extra fit was performed.
- Current-source fit is a timing failure at 160 MHz: SYSCLK Fmax 151.400 MHz, setup -0.355 ns, hold +0.540 ns; physical slices 1387/2112 (65.7%); routing overflow/conflict 0/0; zero tool errors/warnings. All camera PCLK constraints pass. BUSCLK remains inactive/absent from final fmax.rpt. Root logic/board.bin is unchanged and no candidate was promoted.
- The old camera-tag-to-address-reservation path is removed, but the new global worst path remains AHB: rv32 slave_ahb_hreadyout through read_issue control to FIFO M9K ClkEn1, data 8.089 ns and skew +1.734 ns. DPCM tag selection through borrow/decrement to hi_dec[6] is -0.190 ns. Pure bitpacker worst path is s1[6] (bits[0]) through second-append selection to s2[26] (buffer[1]), +0.462 ns, data 4.944 ns and skew -0.053 ns; it is not the global bottleneck in this run. A packer output tag to AHB reservation enable is +0.210 ns and belongs to the producer/AHB boundary.
- Reports/provenance: logic/build/ahb_reserved_20260926/{SUMMARY.md,regression.log,map_complete/,fit_seed666/summary.json,fit_seed666/module_paths.txt}. Directory suffix records the September 26 start; fitting finished September 27. Source and fitted-netlist hashes were verified. Next design discussion should address AHB RAM read-enable/prefetch timing and DPCM quantizer input selection before assuming that a bitpacker control ROM is necessary. No ROM or additional pipeline stage was implemented in this experiment.

### Previous timing-qualified follow-up

- DPCM3_PIPELINE now owns the two aligned border-flag registers beside camera_border; LINEBUF_FETCHER handles only RAM address/valid/tag timing. MED_PREDICTOR adds a raw A/B/C/flag input register, with four matching valid/tag stages. X and frame_end are captured beside the quantizer result, ending live CDC-slot use before WRBACK/res_out. Fixed-index field muxes avoid packed-pixel dynamic-index arithmetic.
- BITPACKER3_PIPELINE has fixed-index camera mailbox updates, a registered pair-final count, and a registered completed context between its second append and camera-specific commit. A next same-camera issue forwards this completed context at the commit edge; flush requests still return from the second-append boundary. The three-clock camera-slot schedule is unchanged, with one extra output clock.
- AHB_MEM16_PIPELINE separates unreset payload FFs from asynchronously reset valid/control FFs. Address payload capture uses addr_free and an explicit selected-offset mux, while per-camera offsets advance only on take_stage. Full stall/interrupt behavior remains verified. Unreset sel_chain in an unconditional posedge-only block is correct; leaving it unassigned during reset inside an asynchronous-reset block can infer a reset-dependent enable.
- Full scripts/run_regression.ps1 passed after the final RTL change: 497054 MED predictions; 27384 Rice codes; 57292 packed words; shared AHB ring/stall tests with 11000 words/camera and an 800-clock stall burst; actual MAIN at 160 MHz SYSCLK / 14 MHz PCLK with aligned and staggered cameras, two frames per camera and exact golden output/interrupt checks.
- The pixel-period deadline applies to live CDC-slot consumption and previous-pixel context dependencies, not the whole camera-to-AHB latency. Minimum measured CDC spacing is 11 clocks. Staggered/aligned worst last-live-use is 8/10 clocks; physical CDC-to-RAM-write is 10/12 clocks; physical RAM read-to-write is 7 clocks in both cases. A/frame/column ownership is checked separately. The aligned old write at edge 12 is safe after the next CDC update at edge 11 because its payload/address were captured at edge 10, and the next pixel reaches RAM/MED later. See logic/build/med_packer_commit_20260926/LATENCY.md.
- Prepare LOGIC and complete mapping passed: 927 LUT cells / 856 FFs / 2 M9Ks. Final individual native fit, seed 666 / retry 0 / timing_more / highest effort: SYSCLK Fmax 162.681 MHz, setup +0.103 ns, hold +0.503 ns; physical slices 1327/2112 (62.8%); final routing overflow/conflict 0/0; zero AGM errors/warnings. All camera PCLK constraints pass. BUSCLK remains inactive and absent from fmax.rpt. The 160 MHz constraint passes this single fit with a small setup margin; 200 MHz and seed robustness are untested.
- Current source hashes match the mapped design, and the fitted VQM matches the mapping manifest. Evidence: logic/build/med_packer_commit_20260926/{SUMMARY.md,regression.log,map_complete/,fit_seed666/summary.json,fit_seed666/alta_db/fmax.rpt}. Five single fits followed different RTL revisions in this follow-up; no seed batch or promotion was performed. Root logic/board.bin remains unchanged and does not contain this candidate.

### Architecture and preceding September 26 iterations

- MAIN now uses three PCLK DVP captures, one SYSCLK DPCM3_PIPELINE, one ENTROPY3_PIPELINE and one AHB_MEM16_PIPELINE. BUSCLK remains a top port for wrapper compatibility; active image processing uses SYSCLK.
- BRAM is one inferred SDP8x1024 line buffer and one inferred 256 x 35 shared DMA FIFO. Mapping confirms two M9Ks total. The FIFO occupies a 256 x 36 physical mode and stores payload, frame_end, a 2-bit camera tag, a 15-bit reserved destination offset and chunk_end together. Read/write ports operate independently. The earlier FIFO records below were 19 bits.
- AHB preserves SRAM base 0x20010000, three 10500-halfword rings, 1400-byte chunk interrupt toggles and final-word frame toggles on completed data phases. Address/data stages hold through HREADYOUT stalls; unstalled service sustains one word per two SYSCLK clocks.
- Camera contract: SYSCLK >=160 MHz, equal camera PCLK <=14 MHz, at least 11 clocks between each camera's pixel updates. Producer overrun remains UB. FIFO capacity is now 256 words pooled across cameras. Explicit PIPELINE3_SIM_CHECKS and ENTROPY3_SIM_CHECKS enable diagnostics only in simulation.
- The new quantizer is floor((X - predictor)/4), with reconstruction clamp(predictor + 4*q) and SQ_SIZE=7. Independent current goldens contain 10383 / 10120 / 10189 words/frame; historical legacy references differ and remain entropy-format fixtures only.
- scripts/regression.sh checks actual MAIN with aligned and staggered 14 MHz camera clocks at 160 MHz SYSCLK, two full frames per camera, all residuals and AHB words against independent goldens, plus MED, entropy, AHB wrap/stall and retained low-level compatibility gates. Latest run passed; new AHB stress includes an 800-clock stall burst and maximum outstanding count 217.
- Fresh complete-board comparison: legacy 1790 LUT cells / 1193 registers / 4 M9Ks; shared pipeline 1094 LUT cells / 799 registers / 2 M9Ks. Source/tool manifests and reports are in logic/build/mapping_pipeline3_20260926/{baseline,pipeline}/ and COMPARISON.md. This includes the whole codec refactor, rather than just AHB changes.
- Mapping uses -DPIPELINE3_ACTIVE to exclude retired codec definitions and writes UTF-8 explicitly. af_map.tcl lowers flattened RAM-wrapper processes before memory_map so context arrays are counted. Packed payload FFs are separate from resettable valid FFs to avoid nonconstant asynchronous-load expansion.
- Prepare LOGIC, mapping and functional regression passed. The first mapping handoff omitted fitting at the user's request.
- Subsequent requested single native fit (seed 666, retry 0, timing_more/highest) routed with zero final overflows/conflicts, but SYSCLK Fmax is 97.248 MHz against 160 MHz; user setup slack -4.033 ns, auto setup slack -4.636 ns, hold +0.512 ns. Physical logic usage is 1396/2112 slices (66.1%). Reports: logic/build/single_fit_pipeline3_20260926_seed666_clean/. An earlier launch in the sibling directory had command quoting errors and is excluded. BUSCLK is absent because it has no active image-processing paths. No batch or promotion was performed.
- Worst user path is lbuf_fetcher.sel_out[1] through camera metadata/border selection to MED s0[21] SyncReset, data delay 10.034 ns. The first-pixel 128 override maps to synchronous reset/load control. Suggested next work is to register aligned border flags in the existing line-buffer fetch pipeline, then simulate and perform another single fit before a batch. No RTL was changed during this fit review. Root board.bin remains unchanged and does not represent this RTL.
- Latest follow-up: reviewed the user's valid/payload FF separation in LINEBUF_FETCHER, MED_PREDICTOR, DPCM_QUANT and WRBACK; no functional error found. DPCM3 now computes X==0 for each fixed camera slot, selects the one-bit border flags with an explicit case mux, and carries them through two unreset LINEBUF_FETCHER payload stages alongside valid/tag/RAM data. No processing cycle was added.
- Latest full regression passed, including aligned and staggered two-frame MAIN runs at SYSCLK=160/PCLK=14 MHz. A new simulation monitor observes physical line-buffer read/write edges and confirms a maximum read-to-writeback interval of 6 clocks against the 11-clock limit.
- Prepare LOGIC regenerates af_map.tcl and removes local edits. scripts/prepare_logic.ps1 now restores the required yosys proc after RAM-wrapper flattening; a rejected first map with unresolved context arrays is excluded. The accepted map in logic/build/border_flags_20260926/map_complete/ uses 1039 LUTs / 799 FFs / 2 M9Ks.
- Latest single fit, same seed 666 / retry 0 / native settings as the preceding accepted run: SYSCLK Fmax 130.395 MHz, setup -1.419 ns, hold +0.548 ns; 1342/2112 logic slices (63.5%), final routing overflow/conflict 0/0. It remains a timing failure at 160 MHz. Worst path is C-context selection followed by MED A<C comparison to s0[3], data 5.748 ns and skew -1.579 ns. BUSCLK remains inactive/absent from Fmax. Reports and provenance: logic/build/border_flags_20260926/SUMMARY.md and fit_seed666/. Next candidate is a MED input register stage separating selection from arithmetic, with latency/alignment rechecked in simulation. No batch or promotion; logic/board.bin unchanged.


Last updated: 2026-09-13 (Asia/Seoul); hardware handoff updated, RTL/timing evidence retains its original dates.

## Purpose and hardware

- Target: AGM AG32VH407VGT6 FPGA SoC, built with AGM/Supra `af.exe` tools.
- Synthesis/mapping: AGM Yosys plus `sv2v` preprocessing.
- Application: three simultaneous DVP cameras for a VR facial tracker (left eye, right eye, lower face).
- Each DVP camera can run at up to 14 MHz PCLK.
- Current clocks in `board.ve`: MCU/AHB SYSCLK = 160 MHz; FPGA image BUSCLK = 80 MHz. They are phase-related PLL outputs at a 2:1 ratio.

## Current repository state

- Current branch is `main`; this memory was refreshed after the PIN-56 timing batch promotion described below.
- The timing/RTL consolidation is in the preceding commit `22dc99d` (`Consolidate timing-optimized facial pipeline`). The old `ahb-skid-cdc-redesign` branch still points to that preceding commit.
- The repository is on `main`, but the working tree currently contains intentional uncommitted RTL, board-map, transport, test, documentation, and helper-script changes from the recent handoff. Generated AGM/build outputs remain local and ignored; do not discard the uncommitted work.
- The cleanup removed 153 files from Git tracking without deleting their local copies. `git ls-files -ci --exclude-standard` currently reports zero tracked files that match `.gitignore`.

## Current data path

Per camera:

```text
DVP capture
  -> JPEG-LS-style MED spatial DPCM + NEAR quantization
  -> 16-bit-limited Rice encoder (RICE_VAR16, including escape coding)
  -> BITPACKER16_VAR16
  -> BUSCLK-to-SYSCLK bundled-data CDC
  -> per-camera M9K-backed 18-bit FIFO (16-bit payload + frame_end)
```

The three SYSCLK streams feed `AHB_MEM16x3_MASTER`, which round-robins complete 16-bit words onto the AG32 AHB-Lite SRAM interface and tolerates arbitrary `HREADYOUT` stalls.

## Clock domains and throughput

- DVP capture begins in each camera PCLK domain.
- DPCM, Rice, and bitpacker run at BUSCLK = 80 MHz.
- Packed words cross to SYSCLK = 160 MHz through `BUS_TO_SYS_WORD_CDC`.
- AHB and the output FIFOs run at SYSCLK.
- Rice output is capped at 16 bits, so the aggregate absolute worst case is about 42 Mwords/s for three 14 MHz cameras. SYSCLK and the BRAM FIFOs provide ample average throughput margin; FIFO storage is retained to absorb unpredictable SRAM/AHB stalls.
- The original DPCM implementation dropped 6,913 of 50,176 pixels at 80 MHz. Merging one MED processing state while retaining the required synchronous-M9K `LOAD` state made it lossless at 80 MHz.
- Do not remove the DPCM `LOAD` state: an experiment doing so changed the compressed stream even at 96 MHz.

## BRAM layout

The active four-M9K physical arrangement is intentionally clock-domain separated:

```text
M9K1: cam2 line buffer
M9K2: cam0 + cam1 line buffers
M9K3: cam2 output FIFO
M9K4: cam0 + cam1 output FIFOs
```

This avoids sharing one physical M9K between BUSCLK DPCM traffic and SYSCLK AHB traffic.

The Icarus-compatible RAM model in `logic/sim/alta_ram9k_icarus.sv` was adapted from AGM's `alta_sim.v`. It is retained as the focused four-state comparison reference; default native M9K/AHB tests use the restricted model in `logic/sim/verilator/alta_ram9k_verilator.sv`.

## AHB design details

- Source: `logic/rtl/ahb_mem16x3_master.sv`.
- SRAM base: `0x20010000`.
- Chunk size: 1,400 bytes by default, 15 chunks per camera region.
- AHB transfer size: 16-bit halfword.
- Address and data phases are registered and held through `HREADYOUT=0` stalls.
- Camera offsets are separate explicit high/low registers to avoid a wide carry chain and indexed read/modify/write muxes.
- FIFO read addresses are registered before enabling the M9K read.
- FIFO `mem_empty` and `mem_full` are registered. The FIFO operation pipeline guarantees at least one cycle between a pointer update and another dependent command, so the registered flags remain functionally safe while removing equality trees from immediate M9K/clock-enable control paths.
- An extra write-address reservation stage was tested and rejected: it slightly improved SYSCLK in one fit but reduced BUSCLK below target and consumed more routing resources.
- `frame_end` is stored in bit 16 of each 18-bit FIFO entry. A completed AHB word with `frame_end` toggles the corresponding `cam_frame_endN` GPIO-visible signal.
- Chunk interrupts are independent toggles generated after each 1,400-byte chunk.

## Functional verification

Run:

```powershell
./scripts/regression.sh
```

Generated simulation products go only to `logic/build/sim/`; `logic/sim/` contains source files only.

Current regression coverage and latest passing results:

- Vendor-M9K layout test: pass.
- AHB randomized held-valid/stall test: pass (11,000 words/camera, including the per-camera address-wrap range).
- Extended AHB wrap/stall stress: pass at 11,000 words/camera.
- Three-camera DVP -> DPCM -> Rice -> bitpacker -> CDC -> M9K FIFO -> AHB test: pass; independent camera streams produced 10,132 / 9,956 / 10,005 words and one frame marker each.
- Exact JavaScript/RTL packed-stream comparison: all three camera streams identical to their independent references.
- 80 MHz DPCM test: 50,176 residuals, 10,132 packed words, no dropped pixels, exact reference match.
- Sustained three-camera AHB stress: pass at PERIOD=16 and PERIOD=12 with registered-M9K modeling, randomized stalls, and a deterministic 64-cycle stall burst.

Reference/test utilities are in `logic/sim/`; real image datasets and golden outputs are in `testdata/`.

## Timing status

Functional correctness is established, but timing closure at 160 MHz is highly placement-sensitive because logic utilization is approximately 96-98% depending on the fit.

- Historical timing results: an earlier route reached SYSCLK 166.113 MHz / BUSCLK 97.561 MHz with +0.230 ns SYSCLK setup slack, and an older main fit reported 157.679 MHz / 99.443 MHz. These results belong to earlier fit/topology states and should not be confused with the current promoted image.
- Do not program or publish a bitstream merely because `af.exe` exits successfully. Inspect `alta_db/fmax.rpt` and require SYSCLK >= 160 MHz and BUSCLK >= 80 MHz.
- Historical final single-clock-buffer verification (2026-09-06): Prepare LOGIC passed, mapping passed, the AG32 firmware build passed, and the then-current regression run reported the expected M9K/AHB/end-to-end results. The historical seed-9 retry-0 fit with affinity `0xF` recognized one XCLK GCLK (`dvp0_xclk_out_data_gclk_outclk`) but failed routing with 81 unresolved overflows. That seed-9 failure and the earlier “no timing-approved image” conclusion preceded the timing batch described below.
- Historical timing-approved candidate for the previous package map (2026-09-06): the controlled parallel batch `logic/build/timing_batch_final_topology_batch1/` produced three passing routes. The selected `seed42_base` result reached SYSCLK Fmax 167.168 MHz, BUSCLK Fmax 83.029 MHz, and SYSCLK setup slack +0.456 ns. Its `board.bin`, `board_batch.bin`, `board.inc`, and `board_routed.v` were promoted into the `logic/` root by `scripts/promote_timing_binary.ps1`. The promoted `board.bin` SHA-256 is `4C622B77CE850D02932D32FA3E00EE4782D1F0A152C7A83448BF9202D4DC96CD`; provenance is in the ignored `logic/board.bin.source.json`.
- The CSN relocation to PIN 56 changes the package map, so the older PIN-38 image is not valid for the current source map. The current map was remapped successfully with `af_map`, then searched with 12 explicit configurations, three concurrent jobs, retry 0, and no affinity restriction.
- Current timing-approved candidate for the PIN-56 map (2026-09-07): `logic/build/timing_batch_csn56_maprerun/seed42_base/` reached SYSCLK Fmax 164.312 MHz / BUSCLK Fmax 91.349 MHz with reported worst setup slack +0.164 ns. Its `board.bin`, `board_batch.bin`, `board.inc`, and `board_routed.v` were promoted into `logic/` by `scripts/promote_timing_binary.ps1`. The promoted `logic/board.bin` SHA-256 is `F43672791DD2F8FCCDB4D8A4E82AC06B9E914C5F050D79975FE83B006696A9B4`; provenance is in the ignored `logic/board.bin.source.json`.
- The current promoted image has a timing-qualified source report for the current PIN-56 map, but it has not yet been revalidated by a fresh full regression or hardware bring-up. Treat it as the current timing candidate, not final deployment approval.

Historical isolated seed results:

| Seed/configuration | SYSCLK Fmax | BUSCLK status |
| --- | ---: | --- |
| seed 1, retry 1 | 138.370 MHz | pass (86.618 MHz) |
| seed 42, retry 1 | 135.501 MHz | pass (90.050 MHz) |
| seed 888, retry 1 | 143.699 MHz | pass (96.172 MHz) |
| seed 666, retry 5 (main run) | 155.909 MHz | pass (82.467 MHz) |
| seed 888, retry 5 | 99.691 MHz | fail (63.091 MHz) |
| seed 9, retry 0, process affinity `0xF`, isolated run 1 | 173.250 MHz | pass (101.616 MHz), setup slack +0.478 ns; historical result |
| seed 9, retry 0, process affinity `0xF`, isolated run 2 | 171.556 MHz | pass (97.962 MHz), setup slack +0.421 ns; historical result |

Previous package-map controlled timing batch (historical):

| Configuration | SYSCLK Fmax | BUSCLK Fmax | Result |
| --- | ---: | ---: | --- |
| `seed42_base` | 167.168 MHz | 83.029 MHz | selected and promoted |
| `seed42_advanced_default` | 161.264 MHz | 86.987 MHz | pass |
| `seed666_base` | 160.875 MHz | 89.166 MHz | pass |

The previous-package-map batch used 12 explicit configurations, three concurrent jobs, retry 0, and no affinity restriction. Nine configurations routed successfully; three met both clock constraints, and the strongest worst-clock margin was `seed42_base` at 3.029 MHz.

Current PIN-56 controlled timing batch (`logic/build/timing_batch_csn56_maprerun/`):

| Configuration | SYSCLK Fmax | BUSCLK Fmax | Result |
| --- | ---: | ---: | --- |
| `seed42_base` | 164.312 MHz | 91.349 MHz | selected and promoted |
| `seed42_advanced_default` | 163.026 MHz | 86.289 MHz | pass |
| `seed9_aggressive_default` | 161.160 MHz | 97.172 MHz | pass |

Nine configurations produced timing reports; three met both clock constraints and three ended in routing/resource failure without an `fmax.rpt`. The no-report cases included unavailable GCLK resources for `sys_resetn` and final routing overflows ranging from 4 to 112. Rerunning `af_map` before this batch improved both route completion and the best timing result compared with the previous PIN-56 batch.

AGM behavior discovered:

- `SEED` is set once with `set_seed_rand $SEED`.
- `--retry N` becomes `place_and_route_design -retry N`; it does not visibly assign another `SEED`, but internal retries perturb the physical solution heavily.
- Explicit seeds, retry 0, isolated result directories, and fixed affinity are useful for documenting comparisons, but they do not guarantee deterministic AGM placement/routing. Repeated current-topology runs with the same seed and affinity produced materially different timing and routing outcomes.
- The old two-pass seed-9/affinity-`0xF` reproducibility result is historical and must not be applied to the modified final topology.
- `logic/af_batch.tcl` uses `JOBS` to launch independent complete fits in parallel and randomly selects values from its configuration lists. This is useful for stochastic timing search, but it is not a deterministic replay mechanism.
- Historical note: `fit_seed_affinity.cmd` used `start /affinity` for an attempted deterministic-fit workflow. It was removed after fixed CPU affinity failed to establish deterministic AGM results.
- All generated timing results now live under the fully ignored `logic/build/` tree. The controlled batch driver records its manifest, per-fit configuration, logs, reports, and summary there.

## Build and utility scripts

Shell entry points call separate Python helpers under `scripts/lib/` and
`eda/archive/lib/`; Python implementations are not embedded in shell heredocs.
Mapping provenance records both the shell entry point and manifest helper
hashes. Windows simulation tools are discovered from explicit environment
overrides or the UCRT64 installation on `PATH`, without a fixed MSYS2 root.

- `scripts/prepare_logic.sh`: PlatformIO Prepare LOGIC; regenerates PLL/top-level board files after editing `board.ve` and reapplies the project-owned generated-file cleanup.
- `scripts/map_logic.sh`: generates `logic/build/gen.v` with `tools/sv2v.exe`, then runs AGM/Yosys mapping through `scripts/map_design.tcl`.
- `scripts/fit_logic.sh --seed N [--result-tag tag] [--retry N]`: isolated explicit-seed trial written under `logic/build/seed_N[_tag]/`; it forwards the result directory using Tcl-safe path separators. Fixed CPU affinity is intentionally unsupported because it did not establish deterministic AGM results.
- `scripts/fit_batch.sh`: controlled stochastic timing search; launches the explicit 36 seed/setting configurations concurrently, defaults to six jobs and retry 3, isolates each result, and writes a CSV summary. The active shell interface intentionally omits fixed CPU affinity because it did not establish deterministic AGM results.
- `scripts/promote_logic.sh`: supports `--batch-directory` for batch selection and `--fit-directory` for a standalone fit. `--validate-only` qualifies the candidate without copying artifacts; replacing production artifacts requires `--force`. Qualification checks SYSCLK, the applicable camera PCLK constraints, setup/hold and tool/routing evidence before copying `board.bin`, `board_batch.bin`, `board.inc`, and `board_routed.v` into `logic/`; writes ignored provenance to `logic/board.bin.source.json`.
- `scripts/regression.sh`: full functional regression, including the AG32 SDK AHB model test.
- `scripts/build_and_test.sh`: regression -> Prepare LOGIC -> map -> timing batch.
- The shell entry points are the only supported script interface. The obsolete `fit_seed_affinity.cmd`, `fit_seed_666.cmd`, and `fit_seed_888.cmd` wrappers were removed; `fit_logic.sh` is the single seed-fit interface.

PlatformIO may need permission to write its `platforms.lock` file under the configured PlatformIO home. A sandboxed agent must run Prepare LOGIC with appropriate external permission; this is an environment restriction, not a project failure.

## Repository organization

```text
logic/rtl/        synthesizable SystemVerilog
logic/sim/        testbench/model/reference source files only
logic/build/      generated sv2v, simulation, and isolated seed products
scripts/          build, map, fit, regression, and test entry points
scripts/test/     focused four-state entrypoint, negative controls and benchmark helpers
tools/            sv2v executable and pin-map HTML
testdata/         source images, PGM/HEX data, and golden streams
```

The root `.gitignore` excludes PlatformIO state, Node dependencies, all generated AGM/build products under `logic/build/`, root board products, simulation outputs, local captures, `sv2v.exe`, and timestamped pin-map backups.

Approved legacy cleanup already performed:

- Deleted root `conv.js`, `test.js`, `cat110.jpg`, `cat_96.png`, `image.hex`, `out.bin`, and `test.webp`.
- Deleted obsolete `dvp_input.sv`, `ahbdma_input.sv`, `sim_main.sv`, old AHB DMA/legacy sources, old bitpacker, and old generated simulator files.
- Moved RTL from `logic/src` to `logic/rtl` and removed the empty old directory.
- Removed all previously tracked files matching `.gitignore` in commit `1afd3b0`; local copies of generated outputs and dependencies were retained.

## Important cautions and next work

### 2026-09-13 routed-PCB review handoff

- Start at [hardware/PCB_COMPONENT_AND_SIGNAL_DECISIONS.md](hardware/PCB_COMPONENT_AND_SIGNAL_DECISIONS.md)
  for all current component, power, stackup, routing and bring-up decisions;
  [hardware/PREORDER_REVIEW.md](hardware/PREORDER_REVIEW.md) records unresolved
  release items. The source is `eda/main_pcb.kicad_sch` plus `eda/main_pcb.kicad_pcb`.
- One six-layer PCB retained. User rejected custom-stackup cost and implemented
  In2.Cu GND beneath In3.Cu USB/DVP/QIO, with power routed around it. Subsequent
  data/clock/USB/VSYNC/XCLK stitching is closed on the final reviewed snapshot:
  190 GND vias, same 4 D2 cutout DRC errors / 20 intentional silk warnings,
  zero unconnected/parity items. Do not continue blanket via additions or revive
  the obsolete four-via trial/custom-stackup suggestion.
- Exact review: `eda/analysis/return_path_final_20260913/REVIEW.md`, PCB SHA-256
  `a31298936a15066acad571a383bf75a1b6abe73670f2d3f1f9593e4071d7ed0c`.
  A newer PCB save existed at documentation time (hash in the decision record);
  compare source before applying that review to a release candidate.
- GC0308 is a Chinese single-2.8 V module with user-known pin map, but incomplete
  IO/current/timing/physical evidence. SCCB pull-ups are now +2V8.
- Three LN2115 boost channels remain current. Four series XL-3216HIRC-850 per
  eye, nominal 10 mA/string from 25 Ω sense; normal operation has eyes on with
  device power. CE is not a physical disconnect. The older independent/default-off
  eye requirement and provisional 4 mA assumption are superseded; startup,
  passive current and optical qualification remain open.
- C35/C37/C39/C41/C49/C51 are now 22 µF nominal, still 0603. Effective bias
  capacitance, OVP voltage margin and final MPN/footprints remain open.
- PCLK DNP shunts C46/C47/C57 were deliberately removed; do not restore the
  earlier mandatory tuning-footprint rule. X1 is CL=9 pF, with two 12 pF loads
  as a plausible starting point; actual oscillator qualification remains open.
- GPIO28 C5 recovery access was agreed but remains unrouted in source. SWD can
  keep its routing with conservative-speed bring-up and exclusive probe/C5
  ownership. Dedicated USB normal use and PC debug/update need separate budgets.
- L1 remains ZNR6045ST6R8M / C42429262, 6.8 µH, 3.3 A thermal / 4.3 A saturation;
  L2–L4 remain ZEMS252012-4R7M / C42388657, 4.7 µH, 1.8 A / 2.4 A candidates.
  Land patterns, actual power/thermal budgets and final procurement remain open.
- Full review and dated follow-ups are indexed in the decision record. Old
  analyzer/thermal/lifecycle scores do not establish electrical or manufacturing
  readiness. Use `eda/AG32VH407VGT6_Pinout.csv` for AG32 physical pin identity,
  `board.ve` for application mapping, and native schematic notes for intent.

- The current branch is `main` with intentional uncommitted work; do not use `git reset`, `git checkout --`, or otherwise discard it.
- Continue timing search with `scripts/fit_timing_batch.sh` when more margin is needed. Treat AGM results as stochastic; promote only a complete candidate whose own `fmax.rpt` meets SYSCLK and all camera PCLK constraints, then run the full regression before deployment.
- Keep generated AGM outputs, board products, simulation captures, and local dependencies untracked. If a generated artifact is needed for handoff, record its source/configuration and timing report rather than bypassing `.gitignore`.
- The retained Windows PowerShell version of `scripts/run_regression.ps1` historically had a `>`/UTF-16LE and stale-`.vvp` reliability hazard. The active `scripts/run_regression.sh` writes native `sv2v` output as raw UTF-8-compatible bytes and removes generated outputs before recompilation; preserve explicit exit-status checks in future script changes.
- The recurring SYSCLK critical paths have moved among AHB channel-offset rollover logic and FIFO pointer/full/empty/M9K control. Further RTL optimization should target the reported path for a fixed mapped netlist rather than assuming one permanent bottleneck.
- Some comments in `bitpacker.sv` still mention the old 96 MHz clock. Treat `board.ve` and this memory as authoritative; clean those comments during the next RTL documentation pass.
- External transport to ESP32-C5 is implemented on the AG32 side as described below. ESP32-C5 firmware and final PCB clock-buffer routing remain separate bring-up work.

## AG32 ↔ ESP32-C5 transport

- The transport uses the AG32 FlashSPI1 hard peripheral as a 20 MHz QIO master (`SYSCLK / 8`). Do not add FPGA SPI logic; the FPGA continues to fill the existing three 15-chunk, 1,400-byte SRAM rings and emit `cambuf_intN` toggles.
- Each SPI record is exactly 1,420 bytes: a 20-byte little-endian v1 header followed by the unmodified 1,400-byte FPGA chunk. Header fields are magic `0xC532`, version, stream ID, capture epoch, flags, sequence, payload length, frame ID, frame flags, and CRC-32/ISO-HDLC. The frame ID identifies the frame at the start of the chunk; frame flags report an end toggle or capture start. Because GPIO does not reveal the byte offset of an end, the decoder—not the MCU—assigns any remainder of that chunk to the next frame and derives frame-relative chunk ordinals. See `docs/AG32_ESP32C5_TRANSPORT.md`, `src/include/transport/transport_types.hpp`, and `src/include/transport/protocol/protocol_codec.hpp` for the authoritative wire format.
- AG32 sends C5 SPI Slave HD QIO `Wrdma` command `0xA3`, a required zero address byte, five QIO header phases, and one final QIO DMA phase sourced directly from the FPGA-written SRAM payload. It then issues `WR_DONE` command `0x07`. The payload is never copied into an AG32 staging buffer.
- `src/transport/transport_service.cpp` owns orchestration and lifecycle state; `control/control_channel.cpp`, `io/gpio_event_sampler.cpp`, and `io/spi_chunk_sender.cpp` own the corresponding UART, GPIO, and SPI/DMA responsibilities. `src/main.cpp` is the production MCU entry point and retains the minimal initialization path.
- CRC implementation status: keep the current software CRC-32/IEEE implementation in `src/transport/protocol/protocol_codec.cpp`; it remains the protocol reference and must not be removed or changed while the hardware path is evaluated. The AG32 has a programmable CRC0 peripheral at `0x41002000` with CRC-32 polynomial, initial value, input/output reversal, and DMA support exposed by the installed SDK. A future optimization may feed the 16-byte metadata followed by the 1,400-byte FPGA-ring payload into CRC0 using a DMA channel separate from the SPI DMA channel, then apply the software-required final XOR `0xFFFFFFFF`. Before switching, validate hardware CRC-32/IEEE against the software implementation with `123456789 -> 0xCBF43926`, zero-length data, and arbitrary binary vectors; also verify 32-bit DMA byte ordering on the actual AG32. Treat the SDK's `CRC_CR_ENDIAN` setting as provisional because the public reference manual marks the upper CRC control bits reserved. Do not use the single CRC peripheral concurrently from data-plane and control-plane code.
- C5 is the supervisor: use ESP-IDF SPI Slave Half Duplex QIO on SPI2, an initial pool of eight word-aligned 1,420-byte DMA receive buffers, and active-high READY only when at least two usable descriptors remain. Forward valid records to the PC as one UDP payload with custom pbufs; one internal Wi-Fi TX copy is accepted. C5/PC code lives outside this repository.
- UART1 is 921600 baud, 8-N-1, COBS-framed with CRC-16/CCITT-FALSE. Supported phase-1 commands are HELLO, STATUS, CONFIGURE_CAPTURE, START, STOP, and RESTART. A PC sequence loss must cause reliable UDP `RESTART_CAPTURE`, C5 READY deassertion, a new capture epoch, and decoder reset; do not silently continue a variable-length compressed stream after loss.
- FlashSPI1 uses GPIO0_4..7 for IO0..3, GPIO4_7 for SCK, and GPIO5_0 for CSN. The current package map keeps IO0..3 on PIN_51..PIN_54, SCK and CSN on PIN_55/PIN_56, UART1 TX/RX on PIN_40/PIN_42, and active-high C5 READY on GPIO3_0/PIN_44. The six SPI signals are intentionally contiguous to simplify the PCB escape and controlled-impedance routing at 20 MHz QIO.
- PCB SI guidance for the contiguous SPI block: use a solid ground reference, keep SCK/IO0..IO3 closely length-matched, add optional AG32-end source damping (22--33 ohm for SCK/QIO and 22--47 ohm for CSN), and keep the bus away from camera clocks. Place the external camera XCLK buffer close to PIN_88 and route its three outputs with a continuous reference and approximately matched lengths.
- GPIO4 is reserved for `cambuf_int0..2` on bits 1..3. GPIO9 carries `cam_frame_end0..2` on bits 0..2 and `cam_stabilized` on bit 3; GPIO4.4..6 are unused and GPIO4.7 remains reserved for FlashSPI1 SCK. The frame-end toggles retain the existing MCU-side frame ID/flag behavior.
- `PLL_CLKOUT4` drives only `dvp0_xclk` on package pin 88 as the input to a PCB clock buffer; `dvp1_xclk` and `dvp2_xclk` are unassigned in the FPGA map. There is no RTL XCLK fanout. The external buffer drives all three camera XCLK inputs, while the runtime PLL_CLKOUT4 divider logic in `src/clock/xclk_controller.cpp` (called by `src/app/application.cpp`) remains authoritative. PARLIO package assignments and RTL ports were removed.
- `src/clock/xclk_controller.cpp` derives the effective PLL/VCO source from the live `CLKOUT0_HIGH/LOW` SYSCLK divider read through FCB, then encodes CLKOUT4 using the same high/low, trim, bypass, and `/512` limits as `gen_vlog.get_pll_div()`. The current 160 MHz SYSCLK / 20 MHz XCLK case therefore remains `CLKOUT4_HIGH/LOW = 7`.
- Final RTL/wrapper state: `logic/rtl/main.sv` has no XCLK or PARLIO ports/fanout. The ignored generated wrapper `logic/facial_v2.v` matches `logic/facial_v2_tmpl.v` and connects only `dvp0_xclk_out_data/en` to the single `dvp0_xclk` package pin; the external PCB buffer is responsible for fanout to all cameras.
- `TRANSPORT_C5_BOARD_PINMAP_READY` is enabled for the current `board.ve` map, and `TransportService` reads GPIO3_0 directly when its service is enabled. No FPGA SPI logic or compression algorithm was added.
- Firmware-wide assertions are provided by `src/include/assertions/assertion_handler.hpp` and `src/assertions/assertion_handler.cpp`: `ASSERT`, `ASSERT_MSG`, and `PANIC` remain active in release builds, while `DEBUG_ASSERT` variants are debug-only. The native service API is `ft::transport::TransportService`; only the SDK-required `GPIO4_isr` and `GPIO9_isr` use C linkage.
- The target remains at least 40 Mbps sustained lossless AG32→C5 payload. Acceptance requires protocol vectors, C5 descriptor/ownership and Wi-Fi-backpressure tests, deliberate UDP-loss epoch recovery, and an extended three-camera hardware run at 1/5/10/20 MHz with logic-analyzer traces. After any pin/mapping change, run Prepare LOGIC, mapping, a deterministic timing fit, and inspect both SYSCLK and BUSCLK Fmax before using `board.bin`. The current PIN-56 image is timing-qualified and promoted, but still requires a fresh full regression and hardware bring-up acceptance; the previous PIN-38 timing image must not be reused.


## 2026-10-03 Capture lifecycle and headless transport regression handoff

- Current branch: `feature/headless-test`. Shared implementation is committed on `feature/capture-transport-lifecycle` (`9f465e8`) and merged with `--no-ff`. `main` received only the `AGENTS.md` policy commit `b9cc51f`; production integration remains pending.
- Shared RTL changes: GPIO4.4 `capture_stopped`; registered capture-local reset; two-cycle AHB drain before writer reset; orphan-halfword discard; PCLK reset-release synchronization; retained DPCM row RAM; and chunk-only frame-end snapshot. Production has no AHB diagnostic registers.
- Shared transport changes: immutable descriptors; 14 outstanding records per stream with a 16-entry power-of-two SPSC backing; atomic publication; short GPIO4 ISR; nonblocking CRC/WRDMA/WR_DONE; IRQ-preserving critical sections; latched FAULT and explicit RESTART recovery. CRC0 uses DMA channel 1; SPI uses DMA channel 0. Production `Application` still leaves transport disabled.
- Common test assertion fixes are `82c317f` on the headless branch. These two test files should also be carried to the common feature before its eventual main integration.
- Full production `scripts/regression.sh` passed and was qualified (`true`): `logic/build/capture_lifecycle_regression/verilator_result.json`. It includes the SDK `alta_rv32_top`, lifecycle, dirty-row DPCM restart, stalled AHB STOP, orphan reset, MAIN clock phases, and four-state RAM comparison.
- Actual SDK PlatformIO debug, release, and bench builds passed. Latest bench log: `logic/build/capture_lifecycle_stage/pio_bench_verified.log`. The bench reserves the upper 64 KiB SRAM via `linker/bench_flash_rodata.ld` and uses the common service/backend.
- The headless suite implements deterministic payload/CRC fixtures; low-rate full-byte checks; frames 701/1400/1399; 38/40 Mbps balanced and 2:1:1 profiles with 300-second defaults; 60 Mbps bursts averaging 38 Mbps; exploratory 48/60 Mbps; READY/fault/restart cases; and 100 repetitions. These are implemented, not hardware-qualified.
- Host headless independent AHB32 payload/address/frame/stall/ring/restart simulation passed. The latest rerun after timestamp compaction may still be running; inspect `logic/build/capture_lifecycle_stage/headless_final_sim.log` and `logic/build/headless_test_sim/vvp.stdout.log` before claiming the final rerun. The prior narrowed-counter version passed.
- XCLK 16-bit monitor wrap/disable focused Icarus probe passed (70,000 SYSCLK edges). Evidence: `logic/build/capture_lifecycle_stage/tb_xclk_wrap.sv` and `xclk.vvp`.
- Production prepare/map passed, but all four fitted candidates failed 160 MHz SYSCLK: seeds 1015=150.852, 777=139.159, 888=147.514, and 1102=127.065 MHz. Camera PCLKs passed; no candidate was promoted or flashed. Reports are under `logic/build/seed_<seed>_capture_lifecycle/alta_db`.
- The first headless fit failed packing (540 slices unpacked). Counter-width reduction lowered mapping LUTs from 2401 to 1950; seed 1017 still failed packing (164 slices unpacked). Final compaction uses 16-bit XCLK interval storage and 24-bit event timestamps with masked differences. Mapping passed at `logic/build/headless_lifecycle_compact`; explicit seed 1018 fit was launched at `logic/build/headless_lifecycle_compact_fit` and may still be running. Inspect `fit.stdout.log`, `fit.stderr.log`, and `alta_db/fmax.rpt`. It is not qualified until packing, routing, >=160 MHz SYSCLK, and setup/hold all pass.
- Diagnostic widths: frame length 16 bits; per-stream chunk/frame counts 20 bits; burst durations 22 bits; rejected writes 8 bits; event timestamps 24 bits; global SYSCLK 32 bits. Counters cover agreed profiles, not unlimited soak. Latest timestamp differences mask `0x00FFFFFF`.
- Remaining work: headless packing/timing closure (possibly more read-mux/counter reduction); production timing batch; actual CRC CPU-vs-DMA/endian qualification; real FlashSPI/DMA 300-second load acceptance; and coverage gaps such as forced epoch/sequence wrap and true mid-SPI error injection. Do not infer C5 reception from AG32_LOCAL completion. C5/QIO electrical, UDP, camera, and SCCB acceptance remain board-only.
- Scripts now use MSYS2 `.sh` headless helpers; old headless PowerShell helpers were removed. Map always regenerates source; fit removes known stale binaries/reports and restricts output below `logic/build`. The MSYS `cmd /d /c` path-conversion bug was fixed in shared `script_run_agm`.
- Host invocation caveat: native PATH `bash` may be WSL. Local successful runs used installed MSYS2 bash with sandbox escalation; PlatformIO needs permission for its global `platforms.lock`. Do not encode machine-specific tool paths in project code.
- Original state remains recoverable in `stash@{0}` (capture lifecycle pre-implementation snapshot) and ignored `logic/build/capture_lifecycle_backup/{index.patch,worktree.patch,AGENTS.before.md}`. `.vscode/launch.json` was restored with its original staged/unstaged distinction and remains local/uncommitted. Keep this stash and backup. PIO can regenerate `launch.json`; restore from the stash after builds if needed.
- The user requested saving and stopping near quota exhaustion; real MCU flashing and throughput execution have not been performed.
- Final handoff update: compact headless simulation rerun also passed (`headless_final_sim.log`). Headless implementation was saved as `53fea8c`. Seed 1018 compact fit was still running at handoff; no qualified binary existed. Only preserved local `.vscode/launch.json` index/worktree changes and generated `logic/af_map.tcl` normalization remained outside the commits.

## 2026-10-03 Quota-reset resume checkpoint

- Quota monitoring resumed; latest 5-hour usage was 15%, weekly usage 32%. Check account usage at major build/fit milestones and save before exhaustion.
- All four production `setup.rpt.gz` files were analyzed, not only `fmax.rpt`. Evidence: `logic/build/capture_lifecycle_stage/production_timing_analysis.md`. Distinct negative setup families are DPCM RAM/context, bitpacker ROM/decode, AHB offset arithmetic, and routed cross-module reset/enable packing. All four hold summaries are positive. Unchanged random fit retries are deferred pending structural improvements.
- The seed 1018 compact headless fit was confirmed to have failed packing, with 95 slices unpacked. No qualified headless binary, flash, or actual CRC/DMA throughput qualification was performed.
- The common feature auxiliary worktree is `logic/build/capture_lifecycle_common_resume`, attached to `feature/capture-transport-lifecycle`. Shared test correction `82c317f` was carried there as `0cafa7f`. Common discard/sequence-wrap fixes were committed as `6195fcb` and no-ff merged into headless as `792e661`.
- Normal STOP discards use `on_record_discarded`, not error completion. `CAPTURE_START` is epoch-local even after uint32 sequence wrap. Host service/protocol tests and the actual SDK debug build passed; tests cover CRC STOP, in-flight SPI STOP, FAULT/restart, timeout, duplicate STOP, narrow UART, and epoch/sequence boundaries.
- Headless accounting fixes were committed as `a1221e1`: compare per-epoch completed counters, retain suite totals, synchronize an epoch that stops before its first IRQ, and count normal discarded records separately. Portable `scripts/test/test_bench_observer.sh` passed for 100 epochs with independent payload/CRC and 24-bit timestamp wrap. The actual SDK bench build passed at 121188 flash/13888 RAM; log: `logic/build/capture_lifecycle_stage/pio_bench_resume.log`.
- Work in progress: headless diagnostic word-address/read-mux area reduction; common AHB constant-advance arithmetic optimization and regression in the auxiliary feature worktree; and bench logical SPI completion error injection. These were not yet accepted or timing-qualified.
- The original pre-implementation snapshot is now `stash@{1}`; `stash@{0}` is debugger-only temporary merge preservation, reapplied with `--index`. Keep both plus `capture_lifecycle_backup`. The debugger remains staged locally and excluded from source commits. No main integration.

### Resume checkpoint: structural timing and packing work

- Quota snapshot: 56% used in the 5-hour window and 38% weekly. Reserve remaining budget for final fits/evidence/checkpoint; do not run an unchanged seed sweep.
- Common AHB constant-advance candidate `a8577ed` was no-ff integrated into headless as `0214a84`. Full AUX regression was qualified (`true`, 11 tests): `logic/build/capture_lifecycle_common_resume/logic/build/ahb_constant_advance_regression/full/verilator_result.json`.
- Production fresh-worktree mapping initially used an SDK stub and therefore lacked MAIN. Canonical wrapper generation with tracked `logic/facial_v2_body.vh` and a map guard was fixed, committed as `a69d594`, and no-ff merged. Four focused wrapper tests passed. Actual production Prepare/map passed (1200 `lcell_comb`, 1226 FF, 4 M9K). Do not use invalid stub-only mapping as resource evidence.
- The actual production constant-advance fit, seed 1015 retry 0, completed with 0 tool errors but failed timing: SYSCLK 146.908 MHz, setup -0.557 ns, hold +0.285 ns; all camera PCLKs passed. The worst full-setup path is `address_offset1[13]` through wrap compare and selection to `address_offset1[2]`. Evidence: `AUX/logic/build/seed_1015_constant_advance/alta_db`. It was not promoted or flashed.
- Next common candidate (uncommitted, agent-owned AUX): 6 registered single/pair wrap lookahead flags. Existing command ownership guarantees a bubble between reservations; simulation asserts non-adjacent `dispatch_to_command`. Focused SDK test passed; full regression was still running at `AUX/logic/build/lookahead_wrap_regression/full`.
- Seed 1102 LUT-mask analysis confirms a real AHB selector/valid/hold-enable cone. `packed_out[1]` is `sel[1]`, not payload. DPCM/writeback labels are co-located physical FF names; they do not prove DPCM.Q data feeds the cone. No false-path exception was added. Evidence: `logic/build/capture_lifecycle_stage/seed1102_lut_sensitivity.md`.
- Headless rate GCD normalization was committed as `5701156`. At 160 MHz, required exact fractions are 38 Mbps = 7/19, 40 Mbps = 0/1, 48 Mbps = 1/3, and 60 Mbps = 2/3. Native fraction/observer tests and SDK bench build passed (`pio_bench_rate16.log`). Latest common-AHB plus rate-16 focused simulation passed at `headless_combined_rate16_sim`.
- Combined headless mapping reported 1816 `lcell_comb`/1157 FF. Seed 1018 retry 0 fit failed packing by 47 slices (`headless_rate16_combined_fit`), down from 95. Solver/Touch logs are internal packing attempts, not proof of packing success.
- Further headless-only candidate (uncommitted): 16-bit producer `chunk_index`, finite chunk limit, and frame counts; independent completion counters remain 20 bits, timestamps 24 bits, and global cycles 32 bits. Mapping reported 1758 logic cells/1129 FF; focused simulation passed at `headless_test_sim_narrow_counters`. The default 300-second frame workload is 15833 frames, with the hottest stream below 24000 frames. Low-rate boundary and 60-second exploratory profiles fit 16 bits. Continuous index wrap preserves the low 5-bit payload pattern. Producer-only forced-counter-wrap/finite-limit proof was being added.
- Bench source `4093a63` adds logical SPI completion error separately from start failure and timeout, and adds WR_DONE latency. Physical SPI error injection remains unqualified; the delegate reaches terminal before injected completion ERROR. Normal STOP-discard and epoch-accounting fixes were saved as `a1221e1`. The integrated SDK bench build passed at 121916 flash/13984 RAM before the final rate-reporting addition; the latest bench-rate build also passed.
- A pending fit automation agent will run one fixed-seed production/headless fit only after root accepts and commits the new candidates. No hardware CRC, real SPI load, or flashing has happened.
- Original pre-implementation stash stable object: `9121f9323b6ca0e04875c2cca8e0a993e06c870b` (find it by the message “capture lifecycle pre-implementation snapshot”; stash indices changed due debugger-only merge snapshots). Keep all snapshots and `capture_lifecycle_backup`. Debugger remains locally staged and excluded from source commits.

### Resume checkpoint: first production timing pass

- Common registered-wrap candidate `33a5f10` was no-ff merged into headless as `6d0fc01`. Full regression was qualified (`true`, 11 tests), including the SDK AHB slave model and reservation-bubble assertion: `logic/build/capture_lifecycle_common_resume/logic/build/lookahead_wrap_regression/full/verilator_result.json`.
- Production Prepare/map/explicit seed 1015 retry 0 fit passed at `AUX/logic/build/seed_1015_lookahead_wrap`. SYSCLK was 160.849 MHz, setup +0.033 ns, hold +0.603 ns; camera PCLK0/1/2 were 134.246/116.754/191.351 MHz. Full compressed setup/hold reports were inspected. Binary SHA256: `E9E7DC3F9C6A9D4CB36C35C23800806639B8DF481CD0052A32EAEAE0BCF76B17`. One seed with 33 ps margin is not robust batch qualification; the binary has not been promoted or flashed.
- Headless counter-16 combined simulation passed. Seed 1018 retry 0 fit `headless_lookahead_counter16_fit` failed actual packing by 2 slices; there is no timing report or binary. Evidence: `logic/build/capture_lifecycle_stage/fit_validation.md`.
- Bench forced producer counter-wrap coverage was committed as `f574ce4`. Final error-delta acceptance/reporting was committed as `247f7d2`; SDK bench build passed at `logic/build/capture_lifecycle_stage/pio_bench_error_metrics.log`. Hardware CRC byte ordering, real SPI/DMA, and mandatory throughput remain unqualified.
- The AG32 alignment contract is applied in headless diagnostic word-index decode: HADDR[7:2], with no redundant low-bit alignment check. Production retains no AHB diagnostic slave.
- The final headless-only area candidate narrows produced-halfword state from 32 to 30 bits, with unchanged zero-extended 32-bit MMIO. The mandatory 300-second/40-Mbps workload counts 750,000,000 halfwords, below 2^30. Custom longer profiles must handle modulo 2^30. Wrap probe and final isolated simulation/map/fit were pending.
- Quota was latest 66% primary and 40% weekly. Preserve a checkpoint before exhaustion. Original snapshot stable stash object is `9121f9323b6ca0e04875c2cca8e0a993e06c870b`; debugger-only stash indices are unstable. Locally staged `.vscode/launch.json` is excluded from commits. No main integration or hardware programming.

### Resume checkpoint: reduce headless congestion before further fits

- The user accepts the production single-seed timing pass as a candidate; margin/seed batch qualification is later. Headless priority is structural area/timing optimization, not repeated fits. LFSR removal or a reduced diagnostic register bank are acceptable directions; continue single fits only after meaningful changes.
- Produced-word-30 candidate `02c47ec`: exact integrated simulation passed at `headless_produced30_sim`; full regression was qualified (`true`) at `produced30_full_regression/verilator_result.json`. Single seed 1018 retry 0 fit `headless_produced30_fit` passed packing and reached routing but was unresolved at the checkpoint. Do not claim a usable binary or timing pass.
- Next candidate `875cdf4` removes unused diagnostic read cones at byte offsets 0x38/0x58/0x5C/0x60, which now read as reserved zero. Producer ports/state remain simulation observables and synthesis removes the unused 78 counter FFs. MCU did not consume these values. Retained per-stream completion counters/timestamps still prove ISR event accounting/delay. LFSR payload and fixed CRC fixtures are unchanged.
- Exact diagnostic-prune mapping passed: 1748 -> 1626 `cycloneive_lcell_comb`, 1133 -> 1055 `dffeas` (122 logic/78 FF saved), ABC 1196 -> 1121. Evidence `logic/build/headless_diag_prune_map/build/mapping_manifest.json` records pre-commit `89d195f` plus exact dirty-source hashes; accepted source was subsequently committed as `875cdf4`.
- Diagnostic-prune headless simulation passed at `logic/build/headless_diag_prune_sim`; producer forced-wrap passed at `lfsr_wrap_sim_diag_prune`; native observer 100 epochs with independent CRC/timestamp wrap passed at `headless_diag_prune_bench_observer`. Full regression rerun was in progress at `diag_prune_full_regression_ucrt`; inspect `capture_lifecycle_stage/diag_prune_regression_ucrt.log`. The initial `diag_prune_full_regression` attempt failed tool configuration using old host CMake, not RTL; the UCRT64-first PATH rerun is authoritative.
- No fit had been run on `875cdf4`. Inspect prior produced-30 full setup/hold gzip if routing finishes, then decide on another optimization or one fixed-seed fit on the pruned candidate. No unchanged seed sweep. No `board.bin` promotion or flash.
- Read-only deployment preparation: bench CMSIS-DAP/OpenOCD with SRST; COM3 UART at 115200 was present. Temporary ignored PlatformIO config can select qualified isolated `logic_dir` with a trailing `-` to skip regeneration. Verify selected image/provenance before `logic` then `upload` targets. Avoid `batch_upload` for routine bench deployment because logic-inclusive batch can erase the entire flash and includes option bytes. No programming or batch generation was performed.
- Quota was 79% used at the latest checkpoint; no further optional tasks. Keep original snapshot/debugger state and all isolated evidence.

- Final update: diagnostic-prune full regression passed (exit 0, all gates); authoritative result is `logic/build/diag_prune_full_regression_ucrt/verilator_result.json`. The prior produced-30 fit failed routing after 1500 iterations with 122 unresolved overflows; it produced no reports or binary. The structurally smaller `875cdf4` candidate was assigned one seed 1018 retry 0 fit, using `headless_diag_prune_map` as input and targeting `headless_diag_prune_fit`. This was not an unchanged retry. See `capture_lifecycle_stage/fit_validation.md` for latest completion/provenance. No additional seeds or batch were authorized in this run.

## 2026-10-03 Headless input-boundary timing resume

- The quota reset was confirmed at 1% primary usage; the latest reading was 64% used. Save before exhaustion. Do not run unchanged-seed retries or a batch in this phase.
- A detailed packed-cone investigation (Terra) found that producer `turn[1:0]` drives a pending-valid/data 3:1 selection cone in shared AHB, ending at local `alta_clkenctrl` X10014/Y10004. `turn[1]` had 102 direct packed consumers. The 201 `alta_clkenctrl` instances are local enables, distinct from the 5 global roots. Do not infer a derived-clock global-resource shortage from 5/5 GCLK utilization, and do not add false paths. Evidence: `logic/build/capture_lifecycle_stage/headless_enable_analysis.md`.
- Headless-only source `f07bdcc` adds an unconditional 20-bit packed-word boundary register containing payload, stream, valid, and frame-end fields. It has asynchronous capture-local reset clear and advances source state on `raw_word`. It adds 1 SYSCLK of fixed source latency while preserving payload order and steady intervals. STOP clears queued valid data before writer drain; completion timestamps remain actual AHB completion times. Shared production RTL is unchanged.
- The same candidate narrows fraction remainder, denominator, and phase from 16 to 8 bits, and the sum from 17 to 9 bits, preserving the MMIO 32-bit address and read format. The MCU rejects a reduced denominator greater than 255 before writes. Exact fractions for 38/40/48/60 Mbps remain 7/19, 0/1, 1/3, and 2/3. LFSR payload and fixed CRC fixtures are unchanged.
- Boundary-only forced-wrap, reset, and alignment tests and the independent full headless simulation passed (`headless_boundary_sim` and `headless_boundary_lfsr_wrap_sim`). The final combined rate-8 headless simulation passed at `headless_boundary_rate8_sim`; forced wrap passed at `headless_boundary_rate8_wrap`; the native observer and fraction tests over 100 epochs passed at `headless_boundary_rate8_native`; and the SDK bench build passed.
- Full `scripts/regression.sh` passed with `qualified=true` at `logic/build/headless_boundary_full_regression/verilator_result.json`. Shared production inputs were unchanged; the combined simulation above provided the final headless-specific functional coverage.
- Final Prepare/map passed at `headless_boundary_rate8_map`: 1561 `cycloneive_lcell_comb`, 1051 `dffeas`, 1 BRAM, and 2826 mapped cells. Compared with the pruned baseline of 1626/1055, this saves 65 comb cells and 4 FFs despite adding a 20-FF input register. The mapping manifest records pre-commit `11b1642` plus dirty-input hashes; root verified that every source SHA256 matches accepted commit `f07bdcc`. The manifest includes the `af_map` policy hash. PIO pre-logic may regenerate/remove the existing three-line `postflattenproc` policy; the current policy was restored and preserved, not committed as a feature change.
- One seed 1018 retry 0 fit was assigned at `headless_boundary_rate8_fit` and was pending. Inspect the final actual-route gate and full compressed setup/hold reports before using any binary. No headless-qualified binary, promotion, or flash yet. Production timing candidate `33a5f10` is unchanged; margin batch work is later.
- Independent area options were map-only and not selected: counter-derived payload removes 89 comb cells/48 FFs; rate 8 alone removes 63 comb cells/24 FFs. These independent deltas are not additive. Source `875cdf4` shadow copies and evidence are at `capture_lifecycle_stage/headless_area_options.md`.
- The CRC readiness review (`logic/build/crc_readiness_review.md`) found that startup qualification `DMAC_WaitChannel` has an unbounded wait outside the worker's 1 ms timeout. Fix this before hardware tests with safe DMA ownership/cleanup. CPU-fed CRC0 versus DMA and zero-vector coverage still require explicit qualification. Current worker peripheral ownership and the channel 0 SPI/channel 1 CRC wire contract are unchanged. SPI wire ordering requires C5 and logic-analyzer board acceptance; AG32-local completion cannot prove it.
- The locally staged `.vscode/launch.json` is preserved. The shared feature remains separate from `main`; no main integration or hardware programming has occurred.

### Headless static-schedule checkpoint (2026-10-03)

- The earlier `f07bdcc` seed 1018 retry 0 fit at `headless_boundary_rate8_fit` completed packing and routing but failed timing: SYSCLK 80.600 MHz, setup -6.157 ns, hold +0.434 ns. Packing was 1895/2112. Binary SHA256 `DA6FC271F42AF15D8321BAC296629A25DC892D33AAA04338A854A00FC6C9479F` is not usable at 160 MHz; no promotion or flash occurred.
- The full setup report has 555 negative SYSCLK paths. Worst paths were `turn[1]` to `frame_word0[15]` (-6.157 ns), diagnostic address/read mux to HRDATA (-5.283 ns), and `turn[1]` to LFSR (-5.064 ns). Local `clken` instances are not global clocks. Evidence: `logic/build/capture_lifecycle_stage/fit_validation.md`.
- Headless candidate `2964b95` uses a four-slot one-hot schedule and constant-index per-stream state updates, preserving 012/0120 ordering and LFSR fixtures. The diagnostic slave captures the aligned address and inserts one read wait state; directed coverage checks write data-phase ownership and unselected accesses. Production RTL is unchanged.
- Producer `chunk_index` and finite `max_chunks` are now 8 bits. A finite limit is 255 per stream; zero means continuous. The low 5-bit payload pattern survives a 256 wrap. Frame state remains 16 bits; independent completion counters (20 bits) and timestamps (24 bits) are unchanged.
- Native observer/fraction fixtures, forced chunk/frame wrap and reset, and the complete independent headless payload/address/frame simulation passed. Final Prepare/map at `logic/build/headless_static_chunk8_map` reported 1671 comb, 1046 FF, 1 BRAM, and 0 Yosys issues. All mapping-manifest input hashes were verified against accepted source `2964b95`; the manifest records earlier HEAD `633da7f` plus dirty-source hashes.
- The full regression was assigned to `headless_static_full_regression`. Only after it passed was one explicit seed 1018 retry 0 fit assigned to `headless_static_chunk8_fit`. Inspect actual routed setup/hold gzip reports and Fmax; no retries or batch. A pending fit is not a qualified image.
- Quota was 79% used at the checkpoint. The original snapshot and debugger are preserved; `.vscode/launch.json` remains locally staged outside source commits. There was no main integration or hardware programming. Startup CRC qualification still had an unbounded DMA wait, which must be fixed with safe ownership before hardware tests.

- Final source `2964b95` full regression passed with `qualified=true` at `headless_static_full_regression/verilator_result.json`. The single seed 1018 retry 0 fit at `headless_static_chunk8_fit` completed packing/routing with 0 tool errors but failed timing: SYSCLK 92.302 MHz, setup -4.584 ns, hold +0.494 ns. Packing was 1897/2112, with 1737 LUT, 1046 FF, and 2748 nets. Binary SHA256 `2FCEB4233804AA9EBF37C38C3C398DA2A3B947AA392D5E56BEC2B2FAAC23785F` is not qualified; map manifest SHA256: `EDF9239457C28FE45DF0E2AE563380CBC04322D55765925FA494DB013F2F1331`.
- Full `setup.gz` triage found negative SYSCLK paths reduced from 555 to 277; the prior turn-to-frame worst path was removed. Remaining worst paths were diagnostic `burst_active_cycles[0]` to local `clken` (-4.584/-4.415 ns), and `rate_remainder[1]` to cadence bits 15/7/8 (-4.250/-4.247 ns). The next structural optimization should register or pipeline burst-active and fraction/cadence control cones rather than retry a seed or blindly delete the LFSR. Preserve exact cadence/burst boundary behavior with independent fixtures. Details: `logic/build/capture_lifecycle_stage/fit_validation.md`.
- Final quota was 82% primary and 13% weekly; the checkpoint was saved before further expensive work. All agents, tests, and fits finished; no background process remained. Only the local debugger remained staged. There was no promotion, flash, or main integration. The production 160.849 MHz candidate is unchanged. Hardware CRC qualification and mandatory real-peripheral workloads remain pending after headless timing closure.

### 2026-10-03 Agent-policy history rewrite handoff

- Current `AGENTS.md` was read for delegation decisions: GPT-6.1 Sol root normally uses Medium; Low is for already-decomposed dispatch, monitoring, or objective checks. Prefer fresh-context High/xhigh Sol specialists for isolated difficult problems. Root High is for consistently difficult orchestration/integration; Max is exceptional. Other worker routing, fallback, context, verification, and portability rules remain unchanged.
- The Medium-root paragraph was incorporated into the original unpushed policy commit, not a corrective commit: `df02111` -> `f7cf645`. Its existing headless merge was rewritten from `0df9bc9` to `2913d15`, and the lifecycle merge from `783f74b` to `66d6552`. Both original first parents and merge topology are preserved. Use the new IDs when referring to policy history; RTL/source qualification commits and binary provenance were not rewritten.
- Verified there are no unresolved merge entries, `AGENTS.md` is identical on `main` and both active feature branches, and only the requested paragraph differs from prior tips. No remote is configured and nothing was pushed. The user authorized removal of the three temporary `backup/policy-medium-*` branches; they are removed. Older capture/debugger recovery stashes and snapshots remain untouched.

## 2026-10-04 Control-cone and CRC safety resume

- New `AGENTS.md` policy was read. Quota reset to 0%; latest primary usage was 20%. Fresh-context GPT-6 Luna Max workers were requested for headless control and common CRC work; the runtime tool exposes task/status but not resolved model metadata. An extra verification worker was blocked by the agent-thread limit, so root owns the gates.
- Headless `debaba1` precomputes period reloads/fraction shadows and burst terminals during reset, and registers active control. The new independent cycle model and wrap suite passed; full headless 6 epochs passed; full shared regression was qualified at `headless_controls_full_regression`. Prepare/map reported 1732 comb/1141 FF (+61/+95); input hashes were verified. One seed 1018 retry 0 fit at `headless_controls_fit` failed routing with 46 overflows after 1500 iterations; there is no final timing report or binary. Do not retry unchanged.
- The follow-up uncommitted worker-owned headless candidate replaces duplicate raw/shadow settings with reversible diagnostic terminal/reload storage and 1-bit `extra_hold`. It keeps MMIO raw readback, period 0/1/FFFF, and all 22-bit burst values. Preserve independent cycle-fixture expectations. No fit/map yet; wait for worker SOURCESTABLE and focused/integrated PASS before gates.
- Common CRC safety was committed as `b2596dc` and no-ff merged into headless as `7b927e1`. It removes qualification `DMAC_WaitChannel`; CPU-fed CRC0 versus DMA runs before the software oracle. It uses persistent aligned 256-byte staging, a <=16384-byte limit, 100 ms qualification/1 ms HALT deadlines, and an exclusive CRC0/DMA1 lease/quarantine. HALT waits for ACTIVE to clear and then disables; late inactive/enabled leases are safely reaped. Record ownership is retained while DMA is busy. Host-stub tests against the actual SDK backend passed, as did the common SDK debug build. There is no real-peripheral qualification yet.
- Headless `18d694a` adds a 257-byte all-zero vector and documents qualification limits. Integrated SDK bench build passed at 125220 flash/14392 RAM; portable `test_sdk_crc_qualification.sh` passed. Staging tests do not prove unaligned DMA sources or the 4092 single-transfer boundary. There is no API change, production transport enablement, promotion, or flash.
- Production `logic/board.bin` is unchanged; SHA256 `16A90EB8317AC3943F45CFE78616E8DB016980190D96E96807EC29EF61208A64`. The staged debugger and original snapshots are preserved. The auxiliary common checkout still has pre-existing AGM-generated files marked modified; leave them alone.

- Compact-control candidate `c27016c`: full headless 6 epochs and cycle/wrap tests passed; full regression was qualified at `headless_compact_controls_regression`. Prepare/map reported 1752 comb/1051 FF, 0 issues, and verified input-manifest hashes. One seed 1018 retry 0 fit at `headless_compact_controls_fit` passed routing but failed timing: SYSCLK 110.693 MHz, setup -2.784 ns, hold +0.416 ns. Packing was 1999/2112 (94.6%), with 2892 nets. Binary SHA256 `A22CCE23E6EC0FDFBB878D0A2A28C0C97D3A70B1B4B30D63747354BBD50B1EC1` is not usable at 160 MHz and was not promoted or flashed.
- Full `setup.gz` has 301 negative SYSCLK paths. Worst paths: `max_chunks[5]` to local `clken` (-2.784 ns); burst-active-last readback to HRDATA (-2.717 ns); captured-address high decode to `clken` (-2.717 ns); and registered word select to writer `clken` (-2.673 ns), with -2.235 ns skew. Burst/rate worst cones improved. The next optimization needs finite-limit prediction, diagnostic decode/readback depth, and area. A fresh GPT-6.1 Sol High read-only specialist was assigned a bounded next-design review. Avoid same-candidate retries/batch.

- The user confirms AG32 SoC memory-mapped access selection occurs upstream; the headless slave now ignores upper HADDR and captures HADDR[7:2] only (aliases modulo 256). It retains `HREADY && HTRANS[1]` acceptance because the SDK memory port exposes no HSEL. No new pin was added. IDLE/BUSY suppression and alias tests passed.
- Headless `da31ceb` removes 48 LFSR FFs with counter payload: seed(stream) XOR (pattern << 8) XOR offset after 3 markers. Independent SV/C++/Python zlib fixtures were regenerated. Predictive finite-allow flags consume the last chunk only at word 699; full 255-chunk balanced/skew producer runs passed for 178500 words/lane. Integrated headless 7 epochs and native 100 epochs passed; the full regression was qualified. SDK bench passed at 125044 flash/14400 RAM.
- Prepare/map at `headless_counter_offset_map` reported 1666 comb/986 FF, 0 issues, with input hashes verified. The single seed 1018 retry 0 fit at `headless_counter_offset_fit` passed routing at 116.252 MHz, setup -2.352 ns, hold +0.414 ns, packing 1884/2112 (89.2%), and 190 negative paths. Binary SHA256 `74FF30A198513A1DFB8EAECFF9A42F4595BDB639D249B53C5D3BAECA3170ABEF` is not qualified for 160 MHz. No promotion or flash.
- Remaining worst path was reset controller -> `allow_chunkD`. Root requested a bounded Sol review of redundant nRST tick gating, fraction-borrow reuse, and a 2-wait encoded-read pipeline. Follow the review before implementation; no unchanged retry. Quota was 42% at last check; save before 80%. Debugger status AM after PIO line-ending rewrite has no text diff and the original index is preserved. Production binary SHA is unchanged.

- Headless `5f31bbb` removes only redundant nRST from tick (all asynchronous state/output resets remain), shares explicitly 10-bit phase subtraction/borrow, and splits diagnostic reads into encoded snapshot plus reconstruction with 2 wait states. Exhaustive 130816 arithmetic combinations, full 255-chunk balanced/skew wrap, and whole-headless 7 epochs with read/write pairing, alias, IDLE/BUSY, and dynamic snapshot passed. Full regression was qualified at `headless_readsplit_regression/verilator_result.json`. Tests are at `headless_readstage_phase_opt/focused` and `headless_final`; there are no C++ changes.
- Prepare/map at `headless_readsplit_map` reported 1664 comb/1022 FF, 0 issues; all manifest input hashes match accepted source. One seed 1018 retry 0 fit at `headless_readsplit_fit` passed routing but failed timing: SYSCLK 116.239 MHz, setup -2.353 ns, hold +0.285 ns, packing 1932/2112 (91.5%). Binary SHA256 `172DD2FC111DFA8F7684CEE96F702082929432A9B4DDC288980D582B2258A317` is not usable at 160 MHz. No promotion/flash; production binary is unchanged.
- Full `setup.gz` had 243 negative SYSCLK paths. The prior reset-to-`allow_chunk` cone was removed. New worst paths: diagnostic `transfer_offset[5]` -> `read_encoded_data[5]`, data 8.095 ns/skew -0.053; `capture_stopped` -> local `clken` -2.111 ns; producer `word_out[2]` -> writer `clken` -1.679 ns with -1.993 ns skew; and `rv32` -> `burst_window_last` write -1.617 ns. Full `hold.gz` minimum was +0.285 ns, with 0 negative paths. Next bounded review: address-phase registered read selects with shallow mask/OR mux, retaining the 2-wait dynamic snapshot and write pairing; no unchanged fit retry.

- Headless `073f817` captures 21 one-hot selectors from HADDR[7:2] at accepted address. A shared masked-OR read mux and individual write-select bits replace the 6-bit offset. Live STOPPED permission remains at write commit. Defined MMIO readbacks, reserved 0x0E and 0x16..0x3F, public address sweep, contiguous different-register writes, and headless 7 epochs passed at `headless_selector_onehot/full`. Full regression was qualified at `headless_onehot_regression/verilator_result.json`. Prepare/map at `headless_onehot_map` reported 1664 comb/1037 FF, 0 issues, with all input hashes matching.
- One seed 1018 retry 0 fit at `headless_onehot_fit` passed routing; packing was 1930/2112 (91.4%), SYSCLK 119.976 MHz, setup -2.085 ns, SYSCLK hold +0.401 ns (all-hold minimum +0.353 ns, 0 negative). Binary SHA256 `DF9B911C6C0FA1BA23015EBE65C254C5CC728B4B28A9327595A2CBA2FE61F779` is not qualified for 160 MHz; no promotion/flash. Full `setup.gz` had 177 negative SYSCLK paths; the prior offset-read worst path improved. New worst path: `rv32.mem_ahb_hwdata[9]` -> `cadence_reload_short[11]`, data 11.397 ns/skew +3.465, a zero-test/mux plus 16-bit carry chain. Shared writer `word_out[2]` -> `clken` was -1.939 ns (data 6.586/skew -1.513); `frame_words2[0]` -> `word_out[2]` was -1.719 ns; `read_stage2_pending` -> `clken` was -1.681 ns. Next bounded review examines buffered headless MMIO writes, preferably reusing the 32-bit read buffer without bank duplication; no implementation/fit until edge-accurate contract review. Quota was 66% used; checkpoint before 80%. Production binary/debugger unchanged.

### 2026-10-04 Area-first headless ABI2 checkpoint

- The user explicitly permits sensible test-only architecture changes and removal of caller-guaranteed checks to reduce LE/routing pressure. Prioritize measured packed-area relief, not repeated identical fits. Keep the production interface/RTL unchanged and do not remove lifecycle safety merely because diagnostic throughput is low.
- Accepted source `bc92b91`: headless ABI signature is now 0x484C0002. MCU and FPGA must be paired; previous 0001 firmware/images fail validation. `HeadlessDiagnostics` enum names are `CADENCE_RELOAD`, `BURST_WINDOW_LAST`, and `BURST_ACTIVE_LAST` at unchanged 0x10/0x2C/0x30. MCU supplies max(period,1)-1 and (burst-1)&0x3FFFFF; RTL stores/readbacks encoded values directly. Raw period 0/1 both become reload 0; burst 0 becomes the all-ones sentinel. Runtime ISR deadline uses reload+1. All diagnostic 16/22-bit inverse arithmetic, period-zero flag, and conversion metadata were removed. Producer cadence/payload contract is unchanged; STOPPED guard/rejection counter is retained.
- The same candidate shares the existing 32-bit data buffer for reads and writes. Both use 2 wait states: stage 1 captures a read snapshot or raw write data; stage 2 publishes read data or signals write-response readiness. Writes commit/reject only when `write_response_pending && aggregateHREADY`, using live STOPPED permission. External stalls retain the pending response; reset aborts without commit/rejection. The next accepted address can overlap prior write completion via old-value NBA semantics.
- ABI2 focused diagnostic write tests passed: external HREADY stall, no early commit, permission change, exactly-once rejection, reset in every phase, adjacent writes/write-read, and encoding endpoints. Whole-headless 7 epochs passed at `headless_buffered_write_abi2`. Full regression was qualified at `headless_preload_regression/verilator_result.json`. Native observer 100 epochs plus encoder endpoints/old ABI rejection passed at `headless_preload_native`; SDK bench build passed at 125148 flash/14400 RAM. The older buffered-only map hit a TCL stdout bad-file-number error after synthesis statistics; it is not accepted mapping evidence and no fit was attempted on it.
- Final Prepare/map passed at `headless_preload_map`: 1552 comb/1034 FF versus 1664/1037 before offload, saving 112 comb/3 FF. All manifest inputs were verified against `bc92b91`; mapping manifest SHA256 `2BA41B8FAB2C784DBA95B2023CDD8F8B2E911A80E7EE5ED7DF5EBF90797AC74E`. Final one seed 1018 retry 0 fit at `headless_preload_fit` passed routing, packing 1860/2112 (88.1%) versus 1930 (91.4%), but failed timing: SYSCLK 118.878 MHz, setup -2.162 ns, hold +0.285 ns. Full `setup.gz` had 157 negative SYSCLK paths versus 177; full `hold.gz` had 0 negative paths. Area improved, worst timing did not. Do not claim 160 MHz closure or infer routing randomness will solve it.
- Exact new worst path: `transfer_stage2_pending` -> HREADYOUT combinational output -> RV32 `mem_ahb_hreadyout`-to-`mem_ahb_hready` feedback -> buffered-write/selection enable -> local `clken`, data 7.413 ns/skew -0.332. This is a SoC ready roundtrip, not simply an HRDATA enable path. Other top paths were producer `word_out[2]` -> writer `clken` -2.105 (data 6.750/skew -1.515) and selector[1] -> `read_encoded_data[1]` -2.045 (data 7.900). Next review should analyze the actual SoC selected-slave HREADY contract before altering response/commit logic; never remove external-stall correctness or add false paths without evidence. Additional caller encoding of frame terminal values/lower-priority diagnostic read cones are area candidates requiring source/acceptance review, not implemented promises.
- Isolated provenance/software binaries are preserved at `headless_preload_acceptance/provenance.json`, `bench.bin`, and `bench.elf` (Prepare can delete `.pio` build outputs). FPGA SHA256 `8499415FAC7962EF7C1434676B602097652C70408437C66E6A248054049EB6E2`; MCU SHA256 `C833F8523D513EF2DEF2D7428FCF20B92A90336D56BD22807E9762E2DBE70CC1`. No promotion, flash, or main integration. Hardware CRC/peripheral workloads and 160 MHz headless qualification remain pending; production 160.849 MHz candidate is unchanged.
- Quota was 84% used at the final checkpoint. All tests, fits, and worker tasks finished; no background fit remained. Source is committed; only the original local debugger is staged/line-ending-modified (AM, no unstaged text diff). Original recovery stashes/snapshots and the new ignored `headless_preload_checkpoint` snapshot are preserved. Production `board.bin` SHA256 remains `16A90EB8317AC3943F45CFE78616E8DB016980190D96E96807EC29EF61208A64`.

### 2026-10-04 Staged diagnostic ABI3 and simulation timebase repair

- The user requests continued timing work and permits a coherent timing-first redesign if incremental changes stop helping. The new headless candidate registers `HREADYOUT`, snapshots `HADDR[7:2]` without a wide acceptance enable, and decodes the address in a local stage. Two-wait writes latch live STOPPED permission on the actual aggregate-HREADY completion edge, then apply or reject exactly once on the following edge. Adjacent address/data ownership uses the old shared buffer and selector. Three-wait reads snapshot a 32-bit wide bank and a 16-bit narrow bank simultaneously, then publish the merged result. External-stall correctness is retained; no false paths or production RTL changes were introduced.
- A headless-only producer admission register holds reset through acknowledged configuration application and a cache-refresh cycle. It releases synchronously and clears asynchronously on capture STOP. Directed captures verify ACK/START coincidence with changed burst and finite-limit settings, plus STOP during admission. The shared lifecycle, AHB writer, PLL and clock constraints are unchanged.
- ABI3 signature is `0x484C0003`. Frame offsets `0x20/0x24/0x28` are now `FRAME_LAST0/1/2`, storing `(raw_halfword_count - 1) & 0xFFFF`. The MCU keeps raw lengths of 700 through 65535 for validation and the independent observer; the producer compares stored terminals directly. Previous ABI1/ABI2 images or firmware are rejected. Cadence and burst preload meanings remain unchanged.
- The new edge tests exposed an existing simulation infrastructure defect: sv2v removes timescale directives. Converted headless simulation previously compiled with `.timescale 0 0`; `#0.2` rounded to zero and `#3.125` did not preserve the intended clock. The headless and producer runners now prepend `1ns/1ps`. The integrated bench measures the fractional settle delay and the 6.25 ns SYSCLK period; an independent negative control removes the generated directive and must fail with `headless simulation time precision lost`. Its log is `headless_abi3_timebase_negative/run.log`. This is a simulator timebase/observation issue, not a discovered RTL ready defect; shared Verilator qualification is separate.
- Test observations now use the actual producer reset and compare post-NBA output against the raw bundle sampled before the same clock edge. Admission capture fixtures explicitly restore valid frame lengths before START; raw frame length 99 remains confined to STOPPED alias/readback checks. Every capture fixture preserves at most one frame end per chunk.
- Functional gates passed: focused AHB transfer tests at `headless_abi3_diagnostic`; full headless payload/address/frame/lifecycle checks with seven standard epochs and additional admission cases at `headless_arch_candidate/headless`; balanced/skew full 255-chunk producer runs and cadence/burst tests at `headless_arch_candidate/lfsr_wrap`; native observer/ABI encoder tests at `headless_abi3_native`; and all 11 shared regression tests with `qualified=true` at `headless_abi3_regression/verilator_result.json`. Script syntax and `git diff --check` passed. The SDK bench build passed with 125196 bytes of Flash and 14400 bytes of RAM.
- Prepare/map passed at `headless_staged_abi3_map`, with 1584 comb and 1078 FF versus ABI2's 1552/1034. This is a pipeline cost, not an area reduction. All mapped input hashes match the final RTL; the mapping manifest was generated while the candidate was uncommitted, so use verified input hashes and the subsequent source commit for provenance. No new fit result exists at this source checkpoint; the next gate is one seed 1018, retry 0 isolated fit and full setup/hold analysis.
- MCU artifacts and a core-source snapshot are preserved under `headless_staged_abi3_acceptance`. MCU binary SHA256 is `F3A2D29E781D724E38FB8EE0385F05340925F2B281BA2ECAFBD7173D9FFF7843`; ELF SHA256 is `E8D4C7DE0AACF26047B12EE7C5E853473D31C6BD0FF0C0B32CBE1786214F73F7`. There is no promotion, flash, main integration, hardware CRC qualification, or real-peripheral throughput acceptance. Production `logic/board.bin` is unchanged, and the original staged debugger remains separate. Quota was last checked at 45% used before the fit gate.

- Accepted headless source is `0861f3938542d86f1d457e10cd9ad0f8e9449777`. Its one seed 1018, retry 0 fit at `headless_staged_abi3_fit` completed routing with zero final violations/overflows. Packed logic was 1858/2112, with 1648 LUTs and 1078 FFs. SYSCLK improved from 118.878 to 127.894 MHz; setup improved from -2.162 to -1.569 ns; hold minimum was +0.298 ns. Full setup reports contain 90 negative paths out of 8087, down from 157/7736; full hold reports contain no negative paths. The candidate still fails 160 MHz and is not qualified for programming.
- The previous ready/control bottleneck is removed: paths mentioning registered `HREADYOUT` have minimum +1.192 ns slack; transfer-stage paths are also nonnegative (minimum +0.021 ns). Read-selector snapshot worst slack improves from -2.045 to -0.713 ns. Remaining worst path is producer `schedule[1]` to `allow_chunk[1]`, data 7.424 ns/skew -0.053 ns/slack -1.569 ns. Other important failures are frame-terminal compare to output (-1.105 ns), dynamic cycle-counter read snapshot (-1.086 ns), and writer parity to local clock enable (-0.958 ns). Do not retry the unchanged candidate; prioritize producer state/fanout and packed-area relief.
- Exact post-route analysis is saved in `headless_staged_abi3_fit_review.md` and copied into `headless_staged_abi3_acceptance/fit_review.md`. Provenance JSON records the accepted source, the original manifest base `2f4e69e`, and verified matching input hashes. Map manifest SHA256 is `7CDB27B871824BF09CB935C7112940D2DAA270172EE27BED29B9F60B5B309E1E`; FPGA SHA256 is `1616BC02FD17A95D60B47115BFDBD594342C695C33799DA914D15448A690219D`. No production image or branch was changed, and no flash or promotion occurred.
- Next bounded investigation is a timing-first RAM-backed synthetic producer: use the available approximately 42 SYSCLK cycles per word at the maximum real 60 Mbps profile to sequence stream-state work. Verify actual RAM primitive/model support, minimum-cadence caller contract, reset ownership, payload/frame/rate invariants and area before implementation. The design is not yet implemented or measured. Quota was checked at 55% used after fit analysis; source and artifacts are saved before further work.

### 2026-10-04 RAM producer prototype checkpoint

- The next timing-first architecture is now a saved, unintegrated prototype in `logic/test/rtl/ram_test_producer.sv`. It uses one additional x36 M9K for three padded 34-bit records and a shared working register. The existing `HEADLESS_MAIN`, headless source lists, MCU configuration guard and mapped image still use the accepted `0861f39` implementation. Do not confuse prototype source with a qualified integrated candidate.
- The supported request cadence is at least eight SYSCLK cycles. E0 requests the currently scheduled stream, E1 captures its frame terminal, E2 publishes RAM data, E3 captures the old record and flags, E4 emits the old-record payload and advances state, and E5 writes the new record. STOP invalidates local ownership/slot validity and gates writes without clearing RAM. Burst activity qualifies requests, so a final active-window request may publish four edges later.
- A focused independent Sol review found no ownership/cadence defect. It found that `ifndef SYNTHESIS` assertions survive sv2v because Prepare does not define that macro. The prototype now uses positive `RAM_PRODUCER_SIM_CHECKS`; the new unit runner defines it before conversion. Root separately verified synthesis conversion contains no monitor calls. The cadence decrement also uses the registered due predicate, with a simulation invariant against the countdown.
- The new runner and independent scalar reference are `scripts/test/test_ram_producer.sh` and `logic/test/sim/tb_ram_test_producer.sv`. Reference defects were corrected before qualification: fractional delay was initially counted twice, and reference validity was not committed at the predicted E5 write edge. These were test defects, not established DUT failures. Preserve the first detailed failure logs and distinguish partial evidence from final acceptance.
- The first long unit run reached balanced full 255-chunk completion and reset cancellation fixtures, then failed its wrong-latency negative control at 43.665867 ms because that control did not inject a changed observation. That log is retained as `headless_ram_producer_unit/TB_RAM_TEST_PRODUCER.positive_scenarios_then_negative_failure.log`. The bounded repair retains all normal structural assertions and tests the same oracle predicate against the previous cycle's actual public sample. This is a comparator self-test, not a deliberately mutated DUT run; the broken validity-bypass tail was removed.
- Final unit execution passed at `logic/build/headless_ram_producer_checkpoint/TB_RAM_TEST_PRODUCER.vvp.stdout.log`, including all 4.3 million balanced finite-255 cycles (no `SKIP_FULL255`), shorter balanced/skew fraction/burst cases, frame terminal endpoints, poisoned records, index/pattern wraps, E0..E5 reset cancellation and the labeled oracle self-test. Conversion and compilation logs are empty. Full skewed 255-chunk, finite 1/2 limits, deliberate DUT-mutation negative controls and explicit diagnostic counter/fraction/burst wrap coverage remain acceptance gaps; the unit PASS does not waive them or qualify integration.
- Full common `scripts/regression.sh` passed with `qualified=true` at `logic/build/headless_ram_prototype_regression/verilator_result.json`. This qualifies the unchanged shared production paths; it does not exercise the uninstantiated new producer. No new Prepare/map/fit, hardware qualification, programming, promotion or main integration was performed. Production binary SHA256 remains `16A90EB8317AC3943F45CFE78616E8DB016980190D96E96807EC29EF61208A64`.
- Detailed ignored reports are `logic/build/headless_ram_producer_design.md`, `headless_ram_producer_review.md` and `headless_ram_integration_plan.md`. The portable architecture/next-gate summary is retained in `docs/HEADLESS_TRANSPORT_REGRESSION.md`. Keep old producer benches as legacy/reference coverage. After completing new unit acceptance, replace only headless instantiation/source lists, migrate private lane-state checks to public output or legitimate RAM fixtures, enforce the MCU cadence minimum, run integrated headless plus full shared regression, and measure map area before one explicit-seed fit. Do not retry unchanged timing candidates.
- Quota was checked at 82% used before the final unit run. All workers were stopped or completed before the checkpoint commit; no fit or test remained active. Preserve the original staged debugger and recovery stash; commit only explicit prototype/test/documentation paths. Final source hashes and remaining gates are recorded in the isolated checkpoint provenance.

### 2026-10-04 RAM producer integration and area measurement

- After the quota reset, the headless wrapper and prepare/map/simulation source lists now use `RAM_TEST_PRODUCER`. Production writer, lifecycle, clock constraints and production application remain unchanged. Simulation enables `RAM_PRODUCER_SIM_CHECKS` before sv2v; synthesis uses no simulation define. The existing admission fence is preserved. Legacy LFSR benches remain reference coverage.
- Integrated private lane-counter assertions were replaced by public payload/write/completion quiet-period checks. The raw-to-output register check remains a structural assertion; independent request-plus-four-edge timing is checked by the producer unit oracle. Full integrated headless simulation passed all seven epochs and admission cases at `logic/build/headless_ram_integrated_sim`; the native observer test passed there as well.
- MCU configuration now validates the original 64-bit calculated period with a shared constexpr predicate accepting only 8 through 65535 cycles. Boundary tests include zero, seven, eight, 65535, 65536 and a value above 2^32. ABI3 preload encoding is unchanged. SDK bench build passed with 125260 bytes of Flash and 14400 bytes of RAM; actual peripherals are not qualified.
- Full shared regression passed with `qualified=true` at `logic/build/headless_ram_integrated_regression/verilator_result.json`. The bounded extended producer run also passed finite limits one and two for both schedules, including no output after exhaustion. Full balanced/skewed finite-255, additional wrap and deliberate mutation coverage were still being extended at this source checkpoint; do not infer their final result from the integrated regression.
- Prepare/map passed at `logic/build/headless_ram_integrated_map`: 1457 comb and 1048 FF versus the previous 1584/1078, saving 127 comb and 30 FF. Both writer FIFO and producer state RAM are present, and CHECK reports zero problems. All 12 mapping input hashes match the final functional sources; the manifest was generated against base commit `39cb033` with uncommitted integration changes. Preserve that original manifest and record the subsequent accepted source commit separately. The project map policy SHA remains `287285CDB378BDBB0B2A120E9776C00A08B9AE86712EB89EEB075EBA9E977DBB`.
- These measured structural savings justify one isolated seed 1018, retry zero fit at `logic/build/headless_ram_integrated_fit`. That fit was not yet started at this source checkpoint. Inspect actual final route status plus full compressed setup/hold paths and SYSCLK before claiming 160 MHz closure. BUSCLK is not required; camera PCLKs are absent from the headless image. No production binary promotion, programming, main integration or push was performed.

- Accepted integration source is `0d86946`. The single seed 1018, retry zero fit completed routing with zero final violations/overflows and reached 141.965 MHz SYSCLK, setup -0.794 ns and hold +0.439 ns. Packed logic fell from 1858 to 1780/2112; LUTs fell from 1648 to 1521; FFs fell from 1078 to 1048; RAM usage is 2/4. This is meaningful progress but still fails 160 MHz. The FPGA candidate is not qualified for programming or promotion.
- Full compressed reports contain 8129 setup paths and 8129 hold paths, with 40 negative SYSCLK setup paths and zero negative hold paths. Producer schedule, cadence and RAM families are nonnegative (minimum +0.665, +0.590 and +0.435 ns respectively). The worst path is the producer stream-selector output to a writer local clock enable, data 6.622 ns/skew -0.332 ns. Named pending-data D/LutOut hops are packed combinational control LUTs, not sequential intermediate registers. Remaining families include burst counter update, fractional extra-cycle calculation and diagnostic narrow read snapshots. A bounded independent Sol review is analyzing the exact mapped control cone before the next structural change; do not retry this unchanged candidate.
- Extended RAM unit coverage passed full balanced and skewed 255-chunk epochs at `logic/build/headless_ram_full255`, with exactly 535500 outputs each and no post-exhaustion output. Finite limits one and two passed under both schedules. Explicit produced-counter, all frame-counter and high-terminal burst-cycle wrap fixtures passed. The full positive flattened source SHA256 is `61BD8C5F7FE29477AF1464C9C331D35467985E36B119C4B55F69D862B75DBE82`.
- Final isolated negative controls passed at `logic/build/headless_ram_controls`: delayed output fails the independent four-edge public-output oracle; bypassed invalid-slot protection fails the E3 record oracle on poisoned RAM; cadence below eight fails its explicit unsupported-input assertion. The diagnostic run uses `--skip-full255` only for its positive portion. Comparing its positive flattened source with the preceding full run shows only removal of the obsolete comparator self-test; all scenarios and strict assertions are unchanged, and fault-injection code is excluded from normal conversion. Its positive SHA256 is `7F48BAD3A7CD9E68F7A6B898B6CCFF338D18FC6ECF68B0A44D42EC1C40034529`. Synthesizable producer remains SHA256 `45D6B20B54CC2F7DBA2BC1D0B67B42B249FC2DF3A77C294F3AD4AB5E7736FD1D`.
- SDK firmware binaries are copied to `logic/build/headless_ram_integrated_acceptance` before further Prepare work can remove `.pio` outputs. Quota was checked at 17% used after this fit. Hardware CRC/SPI/DMA and mandatory real-MCU workload acceptance remain pending; this source/test progress does not establish those results.

### 2026-10-04 Reduced fit profiles and rejected MINCE experiment

- The complete RAM-integrated setup/hold review is retained at `logic/build/headless_ram_fit_review.md`. The worst selector-to-writer capture-enable path has 6.622 ns data delay, including 5.550 ns routing, with -0.332 ns skew and -0.794 ns slack. Packed pending-data D/LutOut arcs are combinational control LUTs, not intermediate register crossings. The accepted single-fit baseline remains 141.965 MHz SYSCLK; do not repeat this unchanged fit.
- An isolated `MINCE {18 10 10}` map-only experiment is retained at `logic/build/headless_ram_mince18_map`, with review at `headless_ram_mince18_map_review.md`. All 51 targeted pending-bank FF enables became constant; 48 payload feedback paths were reabsorbed into SyncLoad. CHECK found zero problems and both RAMs remained, but comb increased from 1457 to 1521 while FF stayed 1048. This moves the original predicate without demonstrating a shorter physical path and fails the area gate. No fit was run; do not use this rejected experiment as the next batch input. Its copied baseline mapping manifest is historical, and its separate experiment provenance records the override and actual new output hashes.
- The next smallest RTL proposal is per-lane pending capture predicates in the common writer, developed on `feature/capture-transport-lifecycle` before normal headless integration. Preserve the production-identical writer, four-state behavior, invalid-tag suppression, STOP/drain semantics and all ownership/stall/frame/chunk checks. Mapping-policy overrides and retaining an idle selector do not establish closure by themselves.
- The user permits a reduced batch only after a meaningful structural change reaches the high 140s or at least 150 MHz in a single fit. Current 141.965 MHz does not meet that gate. Six settings were selected from clean historical production PASS results: seeds 888, 123 and 1 from the recent AHB32 batch, then 777, 42 and 1001 for older placement diversity. The exact settings and provenance are retained in `logic/build/headless_reduced_seed_evidence.md`; historical production success does not predict headless timing. Quota was checked at 47% used while the JSON batch feature was being verified.
- JSON batch selection was implemented from `main` on `feature/configurable-fit-profiles`, commit `8071147`, then integrated into headless with `--no-ff` merge `43e3e0a`. `scripts/fit_batch.sh --profiles scripts/profiles/headless_reduced_v1.json --headless --dry-run` previews the six settings without requiring regression, mapping or AGM. Without `--profiles`, the original 36-run matrix remains. An explicit `--count` selects a prefix; omitted count with JSON selects all entries. A future reduced run can use two jobs and retry zero, after the single-fit timing gate is met.
- Profile validation rejects malformed/unknown fields, duplicate JSON keys, unsafe names and Tcl settings, boolean seeds, case-insensitive duplicate names and the reserved `inputs` directory. Batch provenance retains original JSON text/SHA and resolved settings. All design fit inputs now come from the selected mapping directory; only generic Tcl files may fall back to `logic`. This fixes the old batch copying loop that overwrote the chosen VQM with the production VQM. Empty mapping input manifests are rejected.
- Explicit headless batches require SYSCLK 160 MHz and clean setup/hold/route results, emit `HEADLESS_PASS`, and retain the production-binary isolation marker. Production still requires all three camera PCLKs and rejects headless candidates. Existing single-fit `--headless` validation accepts the new status and retains legacy `PASS` compatibility with its isolation marker; batch promotion was not expanded. Eight profile tests and seven promotion tests passed, along with Python compilation, diff checks, independent review and the actual shell dry-run after merge. No physical batch was executed, and no functional RTL changed in this tool feature.
- Test temporary directories now live under ignored `logic/build` and clean up normally. Fourteen test-created root directories from earlier Windows sandbox runs were removed through verified native PowerShell paths. The local staged debugger was temporarily stashed for merge and restored with `--index`; its working and index contents were checked against the saved object. Preserve the pre-existing debugger and older recovery stashes. Production binary remains SHA256 `16A90EB8317AC3943F45CFE78616E8DB016980190D96E96807EC29EF61208A64`; no main integration, promotion, programming or push occurred.
- At the user's request, feature commit `545842a` makes `fit_batch.sh --regression-log` optional. Omission allows a timing batch without regression evidence; the batch manifest explicitly records `RegressionLogProvided: false` and `RegressionLogVerified: false`, and no regression file is copied or hashed. An explicitly supplied log must still exist and contain `REGRESSION PASS:`. Current Verilator runner emits that marker only for the fully qualified suite; partial/diagnostic runs do not qualify. Mapped-source, route and timing checks remain unchanged. Sixteen focused batch/promotion tests passed, including an actual mocked main-loop batch without a regression argument, supplied-log provenance and invalid supplied logs. The change was merged with `--no-ff` into headless; no physical fit, binary promotion or push was performed.

### 2026-10-04 User batch analysis and localized writer experiment

- User-run `logic/build/timing_batch_headless_batch_1` completed all six profiles with clean routes and hold but failed SYSCLK 160 MHz. Best seed 42 advanced/default reached 146.349 MHz, setup -0.583 ns and hold +0.368 ns. Other profiles reached 129.836 through 136.575 MHz. Complete setup/hold reports contain 8108 through 8162 entries per fit; negative SYSCLK setup counts are 22 through 67, with zero negative hold entries. Full path inventories and source-hash checks are retained in `logic/build/headless_batch1_path_inventory.md` and `headless_batch1_timing_review.md`. Data-path extraction excludes clock-tree arcs; do not count capture-clock LUTs as data logic delay.
- Pending capture/control fails in all six placements and is the worst family in three. Best seed 42 instead has HREADYOUT to writer `frame_phase` completion at -0.583 ns, then diagnostic shared-buffer to cadence configuration at -0.561 ns, and eight pending-control failures led by selected parity at -0.418 ns. `frame_phase` is the writer frame-end toggle, not a configuration register. Both stream-input and AHB completion cones require attention; changing seeds does not eliminate the repeated families.
- Common feature commit `318d9ee` localizes writer pending single-word predicates to each lane and removes a redundant legal-tag comparison only inside explicit known-tag cases. It preserves the procedural X/Z branch behavior, grouping, cycle latency, STOP/drain, stalls and ownership. Only shared RTL and the focused four-state bench were committed on `feature/capture-transport-lifecycle`; merge `5fe230d` integrates them into headless. Full AUX regression at `logic/build/capture_lifecycle_common_resume/logic/build/pending_local_regression` passed `qualified=true`, all 11 workloads with the real SDK AHB model and 65536 four-state vectors. An isolated Boolean-flattening mutation fails the oracle. Integrated headless simulation passed seven epochs at `logic/build/headless_pending_local_sim`.
- Headless Prepare/map at `logic/build/headless_pending_local_map` passed CHECK with 1459 comb, 1048 FF and two RAMs, versus previous 1457/1048/two. A single seed 42 fit used exactly the user batch's advanced/default/timing_more/highest settings and retry zero through a one-entry profile. It is retained at `logic/build/timing_batch_headless_pending_local42`: 134.626 MHz, setup -1.178 ns, hold +0.380 ns, packed 1780, clean route, no tool errors. Full setup/hold each contain 8105 paths; 148 SYSCLK setup entries are negative, and hold is clean. The image is rejected as timing improvement, not promoted or programmed. Its binary SHA256 is `25069D493120B34E706F19751E4113C2197A757C18B32AE54D8C9C8FBF886603`.
- Final-netlist review confirms all three pending capture enables now use their own lane parity/pending-valid, tag equality and local frame/valid/STOP/reset conditions; the cross-lane selected-parity/group-single dependency is removed. The new global worst is writer reset to fetch/dispatch capture enable at -1.178 ns; capture-reset families account for 84 negative entries. Structurally localized pending control is functionally qualified, but neither its single headless fit nor the production fit demonstrates timing acceptance. Keep it experimental on the feature branches, preserve the earlier best candidates, and do not repeat unchanged fits. The next priority is writer reset/ownership control fanout and its capture-enable factoring, with AHB completion event predecode and headless diagnostic/producer cones as distinct remaining work.
- Production Prepare/map and one seed 1015, retry zero fit were also run in the common worktree. Result `logic/build/capture_lifecycle_common_resume/logic/build/seed_1015_pending_local` reaches SYSCLK 147.016 MHz, setup -0.552 ns and hold +0.285 ns, with camera PCLKs 173.251/147.907/153.586 MHz, clean route and no errors. Its worst path is lifecycle writer reset to fetch capture enable. Full reports contain 7913 setup and hold entries, 23 negative setup entries and zero negative hold entries. All pre-existing eleven dirty generated files were byte-backed up and restored with hashes verified. Evidence and immutable map snapshot are retained beside the fit; the production binary candidate SHA256 is `3B2052EDFDA3BBB247DB189210378CCFB15E007A9331C0D1D8C6AA8837BA3BBB` and is unpromoted.
- Source, map and binary provenance is saved at `logic/build/headless_pending_local_acceptance/provenance.json`; all headless mapped input hashes match current source. Production `logic/board.bin` remains unchanged at SHA256 `16A90EB8317AC3943F45CFE78616E8DB016980190D96E96807EC29EF61208A64`. Local staged debugger was preserved through merge and restored with its index/working contents verified. No main integration, push, promotion, programming or hardware qualification occurred. Quota was checked at 86% used before recording final reports; no further RTL change should start before this checkpoint is preserved.

### 2026-10-04 Lean headless controls and removal of XCLK measurement

- The user explicitly removes headless ABI compatibility and XCLK detection, while retaining XCLK generation. The test-only AHB interface now contains nine configuration/clear writes at 0x00 through 0x20 and three independent 20-bit completion reads at 0x24 through 0x2C. Configuration readback, signature/version, global cycles, timestamps, lifecycle registers, reserved-address behavior and rejected-write guards are removed. The compact map and caller obligations are documented in `docs/HEADLESS_TRANSPORT_REGRESSION.md`; prior ABI notes above are historical.
- The MCU supplies valid aligned accesses, writes only after GPIO STOP acknowledgement, and waits for write completion before START. Local address enables capture selected HWDATA fields directly, with two wait states allowing producer caches to refresh before acknowledgement. No shared write-data buffer or AHB-to-producer reset admission cone remains. Shared production writer/lifecycle and RAM producer source are unchanged by this optimization.
- Completion counters survive STOP drain and writer reset, suppress reset-toggle artifacts and clear explicitly before each epoch. The bench backend performs the clear and RISC-V I/O fence before every START GPIO write, including automatic RESTART. ISR observer MMIO is removed. A stable pre-STOP counter/descriptor comparison checks RUNNING loss; intentionally discarded STOPPING drain is reported separately. FPGA completion-to-ISR latency is explicitly unmeasured; MCU cycle-based ISR metrics remain.
- Final integrated simulation passed seven epochs and the counter fixture at `logic/build/lean_headless_acceptance_sim/vvp.stdout.log`. Coverage includes exact payload/address/frame/ring behavior, immediate START after acknowledged configuration, stalled STOP, coherent concurrent snapshots, held responses, independent increments, 20-bit wrap, reset-edge suppression and deliberate lost IRQ detection. The obsolete separate diagnostic bench was removed because it asserted retired ABI/permission behavior; its applicable protocol checks are now integrated.
- Native observer tests and the SDK bench build passed (123868 bytes Flash, 14376 bytes RAM). The saved MCU binary at `logic/build/headless_lean_acceptance/facial_v2.bin` has SHA256 `272DFB470C643060061A0CC7CD29B55A7DDC489A06B81299A65C5FFA88224B81`. The full shared regression and subsequent isolated Prepare/map/single seed 42 timing gates are pending at this functional-source checkpoint. No hardware qualification, promotion, programming or push has occurred. Preserve the staged debugger and prior recovery stash.
- Accepted lean source is `cd5c667`. The full shared regression passed with `qualified=true` at `logic/build/headless_lean_regression/verilator_result.json`, including the real SDK AHB model and 65536 four-state pending-control vectors. Prepare/map at `logic/build/headless_lean_map` reports 1042 comb, 807 FF and two RAMs, versus 1459/1048/two previously. CHECK reports zero problems; all 11 mapping inputs match their recorded hashes.
- The single seed 42 advanced/default/timing_more/highest fit at `logic/build/timing_batch_headless_lean42` has clean route and hold but fails 160 MHz: SYSCLK 139.140 MHz, setup -0.937 ns, hold +0.367 ns. Packed slices fall from 1780 to 1373. Full setup/hold reports each contain 6579 paths, including 2193 SYSCLK paths. Only six SYSCLK setup entries are negative, versus 148 in the pending-local run; no hold entry is negative. No diagnostic or capture-reset path remains negative. This source is materially smaller but is not timing-qualified.
- Remaining negatives are producer RAM output to frame-end comparison (-0.937 and -0.716 ns), producer work-record to payload output (-0.551), writer dispatch to command payload (-0.430), writer command-valid to address-offset (-0.085), and writer reset to a diagnostic counter clock enable (-0.030). The last path traverses diagnostic previous-writer-active/chunk tracking, not the former shared writer fetch/dispatch enable. The next review prioritizes splitting RAM validity/initial-value selection from frame comparison and payload generation. Shared writer changes require their dedicated feature branch; do not repeat unchanged fits or infer closure from area alone.
- The full path inventory is `logic/build/timing_batch_headless_lean42/full_path_inventory.json`; source/map/MCU/FPGA provenance is `logic/build/headless_lean_acceptance/provenance.json`. Candidate FPGA SHA256 is `8D807D08848EC3BA6B743F006AD1D522AF0BAF9DBEFD49BC61D7522A7D49FE8A`. Production `logic/board.bin` remains SHA256 `16A90EB8317AC3943F45CFE78616E8DB016980190D96E96807EC29EF61208A64`. No programming, promotion, main integration or push occurred.

### 2026-10-04 Timing-first producer pipeline split

- Full setup analysis justified separating the producer RAM/invalid-slot selection from frame comparison. E3 now captures only the record into the existing 34-bit work bank. E4 registers frame/chunk/finite flags and three marker selectors. E5 emits the complete registered packet and advances the record; E6 writes back and releases ownership. Output latency is five SYSCLK edges instead of four. Minimum cadence remains eight; workload rate, fraction, payload and scheduling are unchanged. No second record bank, shared production change or MCU change was added.
- The independent request-based oracle now checks exactly five edges, and reset cancellation covers every E0 through E6 phase. Full balanced and skewed 255-chunk unit runs each produced exactly 535500 outputs; poisoned records, finite limits one/two, counter/frame/burst wraps and post-exhaustion quiet checks remain. The complete unit and three deliberate negative controls passed at `logic/build/lean_producer_pipeline_unit`: delayed output, invalid-slot bypass and unsupported cadence all fail their intended oracle/assertion. This is actual DUT mutation coverage, not comparator self-testing.
- Integrated headless simulation passed seven epochs at `logic/build/lean_producer_pipeline_integrated/vvp.stdout.log`, preserving exact payload/address/frame/ring, immediate START, stalled STOP, counter snapshots and lost IRQ tests. Full shared regression was rerun after the source change with `qualified=true`; it reused the existing build cache, and the preceding result JSON is preserved as `logic/build/headless_lean_acceptance/lean_controls_regression_result.json`. The next gates are isolated Prepare/map and one seed 42 fit of the new pipeline. No physical timing acceptance is claimed yet.

### 2026-10-05 Pipeline physical result and next architecture boundary

- Accepted pipeline source is `d99e540`; producer SHA256 is `9234AA49B655960C5671E86E3BA1EA37204688594101DC0CB2BD89D3A1B71EBD`. Prepare/map at `logic/build/headless_lean_pipeline_map` passes CHECK with 1059 comb, 811 FF and two RAMs; all 11 input hashes match. The same seed 42 advanced/default/timing_more/highest, retry zero fit at `logic/build/timing_batch_headless_lean_pipeline42` reaches 146.113 MHz, setup -0.594 ns and hold +0.285 ns, with 1382 packed slices and zero route overflow/conflicts/tool errors. This improves the preceding lean single fit but still fails 160 MHz and does not exceed the older user batch's 146.349 MHz best. Do not start an unchanged retry or claim stochastic variation is closure.
- Full setup and hold reports each contain 6588 entries, including 2196 SYSCLK entries. There are 34 negative SYSCLK setup entries and zero negative hold entries. The split producer RAM family is clean (34 entries, minimum +2.617 ns), frame flags are clean (+0.395 ns minimum), and marker flags are clean (+1.257 ns minimum). Remaining failures are burst terminal to producer counter (22), diagnostic completion counter carry (7), writer chunk command (1), writer completion (2) and producer capture reset to output (2). The worst is chunk_remaining2 to command_word.chunk_end at -0.594 ns. Family counts use actual destinations; the 22 burst paths launch at diagnostic configuration but belong to producer control.
- The next smallest shared proposal is six continuously registered per-lane remaining-one/remaining-two predicates, refreshed during the existing reservation bubble like address-wrap flags. Assert predicate coherence at every reservation and retain the no-adjacent-reservation invariant. This removes wide equality from command capture without changing latency. A separate optional completion predecode stores per-stream frame/chunk masks at command-to-bus and holds them through address/data stalls, retaining the original frame snapshot ternary for X semantics. These are proposals only and must be implemented/tested on `feature/capture-transport-lifecycle` before a no-ff headless merge; no shared RTL changed this iteration.
- Optional headless follow-up is a coherent split 10+10 completion counter with registered carry, preserving consecutive events, clear and modulo-20-bit wrap. Burst control and redundant raw-word reset qualification need independent review rather than removing safety by analogy. Detailed next-step analysis is at `logic/build/lean_pipeline_next_architecture.md`; producer pipeline architecture and unit evidence are at `logic/build/lean_shared_reset_architecture.md` and `lean_producer_pipeline_unit/worker_provenance.json`.
- Final physical/source/test provenance is `logic/build/headless_lean_pipeline_acceptance/provenance.json`. FPGA candidate SHA256 is `4B70683B784459B3DAB70B9B1513C9B2EFE8A4F7F3A36957B819105ED34908FA`; the saved bench MCU binary is unchanged from lean controls. Production `logic/board.bin` remains SHA256 `16A90EB8317AC3943F45CFE78616E8DB016980190D96E96807EC29EF61208A64`. Both required single fits have finished. No flash, promotion, main integration, push or hardware qualification occurred. Quota was checked at 46% used; preserve the original staged debugger and recovery stash.
