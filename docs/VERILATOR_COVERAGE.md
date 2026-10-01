# Verilator regression coverage map

Source review: 2026-10-01. This document maps the checks in the six historical SystemVerilog benches to the native C++ benches and describes implemented checks and their limits. It is not a replacement for the runner's suite-selection and SDK qualification rules. See the [operational guide](VERILATOR_SIMULATION.md) for commands and artifact locations.

The comparison baseline is the six SV files verified in Git commit `80b0a821cccfd6ef16d4fbbaf1b46cc38ede59eb`, rather than historical prediction counts or timing reports. After functional, negative-control and performance gates passed, the six old benches and four dedicated legacy runners were retired from the working tree. Their filenames below are historical references, intentionally not links to current source files. Retrieve an original from actual Git history, for example:

```text
git show 80b0a821cccfd6ef16d4fbbaf1b46cc38ede59eb:logic/sim/tb_med_predictor.sv
```

The post-retirement suite consists of the six native benches plus RAM validation and the focused Icarus four-state suite. The wrappers instantiate the actual project RTL; C++ owns stimulus, clocks, reference models, and assertions. The FPGA RAM primitive is supplied by the simulation-only model described below. The SDK test uses the extracted SDK slave/SRAM prefix, not a substitute ready generator.

### Execution status

Full native runs with strict Verilator warnings passed seeds 1, 42 and 777, including RAM and MAIN phases 0, 1 and 2 at 160/14 MHz. The focused Icarus suite passed with each full invocation. A separate original SDK RAM comparison also passed. Generated-copy negative controls at seed 777 failed specifically for removed context bypass, changed RAM output latency and corrupted AHB payload, after their unmodified controls passed. FST, coverage and combined instrumentation smoke tests passed. Migration performance and final entrypoint acceptance are recorded in the [verification summary](verification/verilator_migration_20261001.md); monitor implementation alone is not evidence of execution.

## Bench inventory and observation points

| Historical original bench and filename | Native bench and wrapper top | Observation boundary |
| --- | --- | --- |
| `TB_MED_PREDICTOR`, `logic/sim/tb_med_predictor.sv` | [test_med.cpp](../logic/sim/verilator/test_med.cpp), `med_wrapper` | Four-stage predictor output after rising evaluation |
| `TB_DPCM_QUANT`, `logic/sim/tb_dpcm_quant.sv` | [test_quant.cpp](../logic/sim/verilator/test_quant.cpp), `quant_wrapper` | Quantized residual, reconstruction, validity and tag after rising evaluation |
| `TB_ENTROPY3_PIPELINE`, `logic/sim/tb_entropy3_pipeline.sv` | [test_entropy.cpp](../logic/sim/verilator/test_entropy.cpp), `entropy_wrapper` | Packer input before rising evaluation; Rice and packed output afterward |
| `TB_AHB_PIPELINE`, `logic/sim/tb_ahb_pipeline.sv` | [test_ahb.cpp](../logic/sim/verilator/test_ahb.cpp), `ahb_wrapper` | AHB address/data acceptance before rising evaluation; event toggles afterward |
| `TB_AHB_PIPELINE_AG32`, `logic/sim/tb_ahb_pipeline_ag32.sv` | [test_ag32.cpp](../logic/sim/verilator/test_ag32.cpp), `ag32_wrapper` | Real SDK ready/latency and AHB phases before rising evaluation; toggles afterward; SRAM after falling evaluation |
| `TB_MAIN_PIPELINE`, `logic/sim/tb_main_pipeline.sv` | [test_main.cpp](../logic/sim/verilator/test_main.cpp), `main_wrapper` | Five monitors before SYSCLK rising evaluation; sixth monitor at SYSCLK rising time + 100 ps |

The common [sim_support.hpp](../logic/sim/verilator/sim_support.hpp) exposes object members `context` and `model`. `tick(pre, post)` evaluates settled stimulus, advances 3125 ps, invokes `pre`, evaluates the rising clock, invokes `post`, advances another 3125 ps, and evaluates the falling clock. `reset()` holds `nrst=0` for five ticks, then evaluates its release. MAIN and RAM schedule their own clocks using `advance_to()` and `eval()`.

`sim::Random` and the Verilated context use the requested seed. C++ and SystemVerilog random streams are different: identical seed numbers do not reproduce identical old/new random vectors or occupancy measurements. Directed stimulus and the golden data comparisons are the basis of the coverage mapping.

## 1. MED predictor

Reference: `codec::med()` in [codec_reference.hpp](../logic/sim/verilator/codec_reference.hpp), using canonical MED arithmetic and explicit border selection rather than the RTL's internal stages.

| Original check or stimulus group | Native check | Mapping and limits |
| --- | --- | --- |
| Every A/B pair, with C at 0, 255, A, B, midpoint, below minimum and above maximum | `MedBench::run()` runs the same 256 x 256 x 7 grid; `send()` checks each prediction | Preserved; additionally asserts exactly 458752 directed outputs after draining |
| First pixel predicts 128; first row uses A; first column uses B, across all 256 selected-neighbor values | Initial directed border sends and the 256-value loop, checked through `codec::med()` | Selected values preserved; unused neighbors vary as binary data in C++ |
| Unknown unused neighbors must not contaminate a valid border output | C++ varies unused neighbors; `FOUR_STATE_MED` separately supplies X neighbors | Split coverage. Verilator cannot establish X propagation; focused Icarus border values are a subset, not the original full 256-value X sweep |
| Exact four-clock validity latency and camera tag alignment, including bubbles | Four-entry `pipeline`, valid comparison every tick, data/tag comparison for expected valid outputs | Preserved, including tags rotating through cameras 0, 1 and 2 |
| Asynchronous reset with transactions in flight; no stale output after release | `reset()` checks output validity immediately after evaluating reset, clears reference work, resets and drains; run moves reset through phases 1 through 4 | Expanded reset placement, including live output validity |
| 50000 mixed random border/interior vectors, one-quarter bubbles, unknown idle data, final drain and minimum directed count | 50000 seeded mixed vectors, changing binary invalid payload, `drain()` and exact directed-count assertion | Functional bubbles and drain preserved. Random sequence and checked total vary with seed; unknown idle payload semantics remain four-state coverage |

## 2. DPCM quantizer

Reference: `codec::quantize()` calculates signed residual rounding, decoder-side `predictor + q * (2*NEAR+1)`, and clipping independently of the encoder's correction ROM.

| Original check or stimulus group | Native check | Mapping and limits |
| --- | --- | --- |
| All 65536 X/predictor pairs and exact final checked count | Exhaustive nested loops and `checked - exhaustive_start == 65536` | Preserved; reset probes do not inflate the exhaustive count |
| Signed q, clipped reconstruction and camera tag match the independent reference | `send()` compares sign-extended `quantized`, reconstruction and tag against its delayed `Expected` record | Preserved; wrapper explicitly sign-extends the residual to 32 bits |
| Absolute reconstruction error <= NEAR | Post-edge error-bound assertion for every valid output | Preserved; additionally records both clipping extremes and every correction in [-NEAR, +NEAR] |
| Declared pipeline latency, validity bubbles when `(pixel+predictor)%31 == 0`, no outputs after drain | Pipeline sized from wrapper latency; checked against authoritative latency 4; same directed bubble positions and drain | Preserved; also checks NEAR denominator and supported residual width |
| Reset discards pending low/high clamped pixels | Reset tests move through all four pipeline positions with alternating low/high clamp inputs; immediate valid-clear, release and drain checks | Expanded; output payload itself remains unreset and is meaningful only when valid |

## 3. Rice and bitpacker

References: `codec::rice()` independently implements zigzag, unary/escape selection and codeword length; `codec::Bitpacker` consumes low nibbles in order, emits low 16 bits at each crossing, keeps high bits, and flushes frame tails. It does not append the whole codeword as one operation.

| Original check or stimulus group | Native check | Mapping and limits |
| --- | --- | --- |
| Starting bit counts 0..15 x lengths 1..16, ending words, all cameras, both append-stage crossing/flush cases | Directed raw grid in `run()`, scalar bitpacker oracle, `raw_coverage[cam][count][length-1][end]` | Preserved and expanded: requires both ending and non-ending variants for every camera/count/length |
| Rice's exact two-clock valid latency and complete codeword/length/frame/tag agreement | Two-entry `rice_pipeline` and post-edge comparisons in `tick()` | Preserved; additionally checks the packer wiring/input fields before the edge |
| Full signed residual domain with camera rotation and moving frame endings | Same -64..63 sweep; per-camera `residual_coverage` must contain every residual | Preserved with explicit coverage completeness; SQ_SIZE=7 and K=2 are checked |
| 6000 worst-case escape bursts and 3000 random bursts, 11/12-clock producer periods and rotation among three issue slots | Same burst counts, periods and frame schedules through `rice_burst()` | Preserved as a schedule/domain check. The random samples differ from SV |
| Packed output camera validity; no unexpected outputs; exact data and frame marker for every word | Per-camera `expected` queues and output comparisons in `tick()` | Preserved; rejects output without expected work and checks per-camera ordering |
| Reference queue overflow guard, drain completeness and maximum pending reporting | C++ deque replaces fixed SV storage; `drain()` requires every queue empty and Rice valid pipeline empty; `max_pending` is reported | Hardware loss/drain checks preserved. The SV reference-only 32768-entry overflow guard has no equivalent fixed deque bound; fixture output bounds remain explicit |
| Reset discards unfinished mailbox/append work | Thirteen raw-mode reset placements, reset/release validity checks, cleared reference queues and clean subsequent bursts | Expanded; also separately resets each position of the two-stage Rice path |
| Stored image codeword/packed/count fixtures, 50176 pixels/camera, exact packed words and one frame per camera | `run_fixtures()` loads the same exporter output with exact file lengths and compares every output with both the scalar oracle and stored words | Preserved when `--fixture-dir` is supplied. Also checks positive bounded counts, code width, excess output and empty final bit context |
| Invalid/bubble payloads must not create valid outputs | `idle()` deliberately varies invalid raw and residual payload, lengths, frame flags and tags | Expanded binary stimulus; no general X propagation proof |

The historical SV entropy bench allowed image fixtures to be omitted; the native entropy binary likewise allows omission when invoked without its fixture argument. The normal runner supplies them. A standalone entropy PASS without the `IMAGE STREAM PASS` path does not demonstrate stored-image coverage. The native stress segment asserts 27384 Rice outputs before the additional reset probes; its final report includes those extra probes, so its final total need not equal 27384. Packed output counts also depend on random samples and extra directed cases.

## 4. Direct AHB writer

| Original check or stimulus group | Native check | Mapping and limits |
| --- | --- | --- |
| Three streams, 11000 halfwords/camera, payload `(index*17) ^ (cam*0x5555)`, 16 consecutive same-camera words initially | Same stimulus in `run()`/`send()`, acceptance counted before rising evaluation | Preserved; `require_drained()` requires all sent words received and an idle bus |
| Independent camera address sequence and 10500-halfword ring wrap | Range/alignment checks in `accept_address()`, camera-local received index modulo ring size | Preserved; additionally requires exactly three wrap observations, one per camera through the checked sequences |
| 32-bit grouped payload order; low/high halfword payload; HSIZE 1/2, HBURST SINGLE, HWRITE and HSEL; aligned grouped address | `accept_address()` and `complete()` check controls, address and whole 32-bit HWDATA | Preserved and strengthened: unused halfword bus lane must be zero; requires grouping and both halfword lanes to occur |
| HADDR/HWDATA/HTRANS stability through stalls | `BusFields` saved before each edge and compared after every previously stalled cycle | Expanded to include HSIZE, HBURST, HWRITE and HSEL; also checks HREADY feedback |
| Random stalls, forced cycles 1800..2599, stalls near chunk/frame ending input indices 699 and 996; occupancy measurement | Same long interval and boundary-triggered stalls, seeded ready selection and occupancy accounting | Preserved schedules; explicitly asserts 800 long-stall cycles and nonzero boundary-stall coverage. Exact seed-dependent occupancy is a measurement, not an asserted capacity proof |
| Chunk toggle every 700 completed halfwords; frame toggle every 997 completed halfwords; no early event during stall | `after_rising()` checks both toggle vectors against completed counts every tick | Preserved; reference changes only on accepted data completion |
| Reset with queued/in-flight frame-ending words; interrupts/frame bits, pointers and enqueue validity clear | Forced ready-low queue, requires an in-flight selected transfer, resets, checks `reset_clean`, pointers and enqueue | Preserved and expanded to all resettable pending/fetch/dispatch/command ownership flags exposed by the wrapper |
| Fresh ring restart, 32 halfwords on camera 0 after reset; three/four-clock grouped cadence after releasing backlog | Same stalled restart and release; `complete()` checks every interval after the first group; exactly 15 intervals required | Preserved with explicit interval coverage. Final received/sent equality rejects stale queued work |

This bench models readiness, not SRAM storage. Its address and bus-lane checks cannot establish that a downstream SRAM applies write masks correctly; that is the SDK bench's role. Capacity overrun remains outside the supported design contract. The RTL simulation assertion checks FIFO ownership when enabled; reported outstanding halfwords are not the physical FIFO group count.

## 5. SDK AHB slave/SRAM

| Original check or stimulus group | Native check | Mapping and limits |
| --- | --- | --- |
| Actual `alta_rv32_top` slave, SLAVE_AHB_LATENCY=10, independent SDK reset release before traffic | Same SDK prefix/parameter in `ag32_wrapper`; bounded wait for `sdk_resetn` while writer is held reset | Preserved. CMake requests `--timing`; the prefix retains SDK initialization, latency, delayed SRAM writes and masks |
| 2100 halfwords/camera, interleaved cameras, odd frame boundary at index 996 and spaced producer | Same data/counts/marker, three input ticks plus 20 idle ticks, original result checked before extensions | Preserved acceptance intent. C++ clears valid before a later edge; it removes the old posedge stimulus/monitor race rather than reproducing a simulator-specific race outcome |
| Address/data order, legal controls, aligned grouped words, low/high halfword payload lanes | `accept_address()`/`complete()` check each accepted address and each completed data phase | Preserved; adds address-range and halfword alignment guards, whole HWDATA checks and input/completion count bounds |
| Event result: three chunks and one frame per camera; bounded final drain | `after_rising()` checks chunk/frame toggles on every cycle; `drain()` has a 20000-tick bound; original event vectors checked explicitly | Stronger than final-only event check. Each completed transfer also requires exactly ten low-ready sample edges; stalls hold all monitored controls and payload |
| Final SRAM pair in each camera region matches the last two payload words | Initial snapshot plus `expected_sram`, completed-address readback and `verify_all_sram()` | Original final pairs included in the full comparison; coverage expands from three terminal words to every touched address and the whole SRAM |
| Additional lane preservation and address coverage | Frame-ending index 2100 tail per camera; mask-aware expected memory updates, per-write whole-word check and final scan | Adds three isolated low-lane writes. Totals are 6303 written halfwords in 3153 touched words, six low-lane and three high-lane single writes, plus 3147 grouped writes implied by total data/single counts |

The SRAM debug input is a read-only 15-bit word index relative to `0x20000000`. All 32768 words are captured before traffic, compared after the original workload, and compared again after isolated tails. Each halfword completion checks both the selected lane's new data and the opposite lane's previous value. Previously untouched high lanes at index 2100 retain their SDK-initialized random contents. No deterministic initialization is substituted for the SDK's random initialization.

### Independent review of delayed-event ordering

`advance_to(target)` repeatedly evaluates the earliest pending event with timestamp **<= target**, leaving the old clock value in place, then returns at `target`. The caller samples the settled pre-edge bus, toggles the clock, and evaluates again at that timestamp. This intentionally establishes delayed-events-before-external-clock ordering for ties. The loop rechecks the queue after each evaluation and never calls `nextTimeSlot()` unless `eventsPending()` is true. The current defensive progress guard requires the next pending timestamp to be strictly later after `eval()` returns. Consequently, a model that legitimately leaves another event queued at that same timestamp would be rejected by this guard; supporting general zero-time event chains requires a separate review. The SDK's nonzero delays do not require that behavior. The guard cannot diagnose a process that spins inside `eval()` without returning.

For the current SDK bench, that ordering requires no test change:

| Event | Timing and consequence |
| --- | --- |
| SDK `initial #1000 resetn=1` | 1000000 ps coincides with a falling tick boundary. It is delivered before that falling clock evaluation. Writer `nrst` remains low, no traffic has started, and SDK sequential bus blocks use the rising edge; the ordering cannot alter a transfer |
| Address accepted at rising time T | Pre-edge scoreboard saves address/width. Rising evaluation sets SDK latency count to 10 and captures the address, while the RTL enters its data phase |
| Ten following rising edges | The pre-edge checks count ten low-ready observations. After the tenth rising evaluation, the count reaches zero and ready rises; this is not a completion counted by the pre-edge scoreboard on that same edge |
| SDK `#1` SRAM update | Scheduled for 1000 ps after the ready-producing evaluation. The next falling edge is 3125 ps away, so the write is delivered between edges while the writer still holds its address/data. It cannot collide with a clock edge in this workload |
| Next rising edge | Pre-edge ready is high and the scoreboard accounts for completion. RTL toggles completion events in the rising evaluation. SRAM is checked after the following falling evaluation, allowing the SDK's delayed work to settle |

Changing `<=` to `<` alone would leave target-time events pending when `pre()` samples the bus. It would change the sampling contract without establishing a general simultaneous-event policy. If a future model schedules a ready/data/reset change at exactly a sampling edge and that change affects the transaction, explicitly review whether the delayed process and external clock should be evaluated together; the current test does not prove that general case.

This review uses the current generated model as well as the SV prefix: the generated delay constants are 1000000 and 1000 ps, and the generated timing API exposes the delay queue. Verilator documents the pending-event APIs, delayed-process resumption during evaluation, and the need to settle non-clock inputs before changing clocks in its [model evaluation guide](https://verilator.org/guide/latest/connecting.html#wrappers-and-model-evaluation-loop).

### Verilator 5.050 SDK sensitivity workaround

The installed compiler reports `Verilator 5.050 2026-07-01 rev vUNKNOWN-built20260702`. In the original generated model, the SDK's delayed `always @ (*) begin` SRAM process became `Vag32_wrapper___024root___eval_initial__TOP__Vtiming__1`, containing a `while (!gotFinish())` around the write guard with a delay only inside its true branch. It had no sensitivity suspension. `slave_haddr` is initialized to zero, so the coroutine spins during the first `eval()` at time zero, before the reset-wait loop, `advance_to()`, or any SRAM scan. The correctly compiled SDK reset delay is 1000000 ps and its SRAM delay is 1000 ps; neither context units nor repeated equal-time queue visits explain that initial hang.

The coordinator's [verilator_runner.py](../scripts/lib/verilator_runner.py) applies a mechanical compatibility transformation to the extracted build-tree SDK snapshot:

```systemverilog
// Original SDK sensitivity
always @ (*) begin

// Explicit read dependencies in the generated compatibility snapshot
always @(slave_ahb_hreadyout or slave_haddr or slave_ahb_hwrite or
         slave_ahb_hwdata or slave_hsize or slave_mask or slave_sram_rd) begin
```

The runner requires exactly one matching sensitivity boundary before replacing it. Only the sensitivity spelling changes: the SDK process body, random SRAM initialization, `#1` delay, write/read expressions, lane mask, address capture and latency counter are retained. The installed SDK file and synthesizable project RTL are unchanged. This is a local workaround for the observed 5.050 generated-code defect, not a claim that every Verilator release requires it or that the full SDK host-task model is supported.

After regeneration, inspection confirms `co_await ...trigger(...)` before the write guard, so the idle process suspends on the explicit sensitivity set. The ordinary read-only debug-port evaluation performs an indexed word load; the generated sensitivity code compares the SDK's selected word rather than copying/comparing all 32768 SRAM words per debug access. No quadratic full-array scan was found in this generated code. The full memory comparisons remain in C++ without replacing SDK SRAM logic or introducing DPI reads. Execution results and qualification remain the coordinator's responsibility.

All unused SDK outputs in `ag32_wrapper` are explicitly connected with `.port()`; no PINMISSING suppression is introduced. The earlier standalone wrapper lint review reported no PINMISSING or wrapper-source width diagnostic, but its overall exit was warning-fatal for existing project RTL and SDK snapshot width/timescale warnings. That targeted observation is distinct from the pending strict-lint gate; the coordinator owns the final warning decisions and results.

SDK-specific remaining gaps: this workload does not wrap its 10500-halfword rings, vary SDK latency, inject HRESP errors, perform reads/byte writes, or reset the SDK during an outstanding transfer. Direct AHB covers ring wrap and writer reset under stalls with synthetic readiness. SRAM checks observe contents after completed transfers and at full-scan checkpoints; they do not prove that no premature write or transient off-target corruption occurred and was restored before observation. A random opposite lane can coincidentally equal a corrupt value in one seed, so multiple seeds improve detection without proving every possible mask failure.

## 6. MAIN integration

The six original monitor responsibilities map directly to `MainBench::monitor_med_context`, `monitor_live_slots`, `monitor_linebuffer`, `monitor_residuals`, `monitor_ahb`, and `monitor_interrupts`. The wrapper exposes the same RTL hierarchy points through named ports.

| Original check or stimulus group | Native check | Mapping and limits |
| --- | --- | --- |
| Fixture loading: three 224 x 224 images, residuals, packed streams and counts | `load_fixtures()` loads the same `export_pipeline_fixtures.py` output with strict file counts | Preserved; adds positive word-count bounds. Goldens are externally exported, not regenerated by the C++ monitor |
| Two frames per camera, VSYNC startup/frame sequence, row blanking and 14 MHz camera clocks | `CameraDriver` reproduces 12 startup falling edges, six VSYNC falling edges, pixel/row sequencing and four blanking edges | Preserved at 1 ps precision; camera halfperiod is 35714 ps, matching rounded SV delay |
| ALIGNED=0 staggered offsets 0/13.2/26.1 ns, ALIGNED=1 aligned, ALIGNED=2 near-wrap offsets 0/70.2/70.0 ns; SYSCLK parameter | `--phase` 0/1/2 sets the same offsets; SYSCLK halfperiod is rounded from `--main-clock-mhz`, requiring >=160 | Preserved when each required phase/clock invocation is actually run. One binary execution covers one phase/clock combination |
| All camera domains observe reset before release; three concurrent camera tasks | Waits four camera-0 falling edges then releases reset/stabilized on a later SYSCLK falling edge; coincident clocks are batched before evaluation and drivers resume afterward | Preserved reset and simultaneous-clock intent; no mid-frame MAIN reset is added |
| MED previous-pixel context must be ready; same-edge matching reconstruction bypass; retain newly acquired ownership | `monitor_med_context()` compares sample/commit camera and MED A against reconstruction before the rising edge | Preserved, with explicit tag-range guards |
| Live-slot ownership, consumption before same-edge CDC replacement, last-live-use <=11 clocks, CDC spacing >=11, no overwrite | `monitor_live_slots()` retires the old live slot before accepting CDC ownership | Preserved; reports minimum spacing and maximum last use, and rejects invalid tags |
| Physical linebuffer write matches oldest camera/column read; read-to-write <=11; no same-address read/write, at most two outstanding reads, no re-read of active column | `monitor_linebuffer()` uses the same two-entry per-camera queues and write-before-read monitor order | Preserved; same tag/address/latency checks. Minimum same-camera read spacing and maximum CDC-to-physical-writeback remain measurements, not additional deadline assertions |
| Every residual matches golden data and frame marker at index 50175, two frames each | `monitor_residuals()` checks data/tag/frame marker; `check_final()` requires 100352 residuals/camera | Preserved; adds tag bounds |
| Packed-word production count, AHB data/address order, ring wrap, grouped payload, both halfword lanes, controls and grouped alignment | `monitor_ahb()` compares against camera-local stored golden words and accounts completion before next address | Preserved; MAIN checks selected halfword payload, while direct AHB/SDK additionally check the unselected bus lane and SDK memory mask |
| Stall stability for HADDR/HWDATA/HTRANS/HSIZE; random ready and forced 64-cycle interval 15000..15063; maximum occupancy | Same monitored fields and forced interval, seeded random ready in SYSCLK falling stimulus | Preserved schedule and measurements; random sequence differs from SV |
| Completion chunk toggles every 700 halfwords and frame toggles every camera word-count | `monitor_interrupts()` runs at rising time +100 ps against completed counts | Preserved post-update observation offset |
| 5000 falling-edge drain; exact two-frame word counts, no pending transfer, produced=completed, no linebuffer/live/context ownership left | `check_final()` applies the same requirements after the bounded drain | Preserved; adds a 20 ms simulation timeout independent of AHB drain |

MAIN's fixed three phase sets exercise equal-rate camera scheduling and some coincident edges. They do not establish asynchronous CDC metastability behavior or cover every camera phase/rate combination. The supported contract remains equal PCLK <=14 MHz and SYSCLK >=160 MHz. BUSCLK is absent from active RTL and is not a required simulated clock.

## Shared RAM and four-state coverage

The seventh native executable, [test_ram.cpp](../logic/sim/verilator/test_ram.cpp), supports the six-bench migration but is not one of the original six. Its independent scalar reference calculates physical initialization, addresses, read-before-write snapshots and 9-bit write lanes. [ram_wrapper.sv](../logic/sim/verilator/ram_wrapper.sv) exercises narrow unpacked 18-bit memory, packed 18-bit halves, and wide 36-bit simple-dual-port FIFO memory.

| Shared concern | Current checks | Boundary |
| --- | --- | --- |
| Nonzero initialization, packed bit-8 replacement and 36-bit low/high physical ordering | 516 initial read cycles cover all physical addresses and drain latency | Matches the supported model configurations, not every vendor parameter combination |
| Read/request/output latency, enables, address stalls, independent port clocks, one-shot reads and resets | Scalar reference compared at rising and falling samples across directed stages and 12000 randomized iterations | Checks narrow asynchronous port resets between edges; wide FIFO system reset gates writes/ownership rather than clearing stored payload |
| Zero/single/all lane write masks and readback of every written location | 512 directed writes with all mask combinations, followed by 516 read cycles; further randomized writes | Wide lanes are four 9-bit lanes, not four ordinary 8-bit byte lanes |
| Independent vendor-derived comparison | `FOUR_STATE_RAM` enables `RAM_REFERENCE`, mechanically renamed from `alta_ram9k_icarus.sv`; compares all ports with case inequality over directed stages and 4096 randomized iterations | Native normal builds do not enable `RAM_REFERENCE`; their `reference_bad` is tied low and the independent C++ scalar comparison is the effective oracle |
| Unknown unused MED inputs/invalid data and reset | `FOUR_STATE_MED` checks X startup, border/interior examples, X bubbles and reset | Focused subset; does not repeat the original exhaustive unknown-neighbor sweep |
| DVP/CDC startup and frame arming | `FOUR_STATE_DVP` checks no phantom request before stabilization/VSYNC, X unowned payload, first-row captures, both toggle polarities and reset/rearm | Focused DVP/CDC contract; no analog metastability model |
| MAIN floating/driven pin connectivity and bit order | `FOUR_STATE_MAIN` checks all 33 camera pins as Z and driven patterns, plus idle/reset outputs | Native MAIN wiring uses binary driven inputs; focused suite does not drive competing sources to prove contention behavior |

The retained focused checks live in [tb_four_state.sv](../logic/sim/tb_four_state.sv) and are built by [test_four_state.sh](../scripts/test/test_four_state.sh). Their presence in source is not proof they were executed in any particular run; the reported Icarus pass is recorded separately above. After retirement, comparisons requiring the complete historical four-state workloads must retrieve the six old benches from the verified Git baseline. Verilator's [language documentation](https://verilator.org/guide/latest/languages.html#unknown-states) explicitly describes its primarily two-state behavior; randomized initialization and `--x-assign/--x-initial unique` are complementary tests, not an X/Z equivalence claim.

## Concrete blind spots and evidence rules

- **Execution versus implementation:** all rows above are source mappings. Successful builds, monitor presence and coverage counters do not establish completed regression runs. Preserve the actual logs, seed, fixture sources, RTL/model versions and selected phase/clock invocations with results. SDK execution requires the documented 5.050 snapshot sensitivity workaround for this compiler; execution and qualification results belong to the coordinator.
- **Two-state comparisons:** unexpected Xs that SV `!==` could catch are not generally represented in C++. Focused Icarus supplies specific X/Z checks, but quantizer, entropy and AHB do not receive an exhaustive four-state rerun merely because MED/pin checks pass.
- **Random coverage:** the directed MED/quantizer/entropy grids and deterministic stall intervals have explicit completion assertions. Random sequences, SRAM initial contents and reported maxima are seed-dependent. A single seed is not exhaustive random coverage, and old/new randomized output totals need not match.
- **Fixture dependence:** native entropy allows an explicit fixture-free diagnostic execution; MAIN requires fixtures. Strict length checks catch truncation and missing files, but they do not prove the oracle itself correct. Stored entropy fixtures and exported MAIN goldens provide complementary reference paths rather than a formal proof.
- **Model scope:** the lightweight RAM model rejects unsupported parameter sets and deliberately omits vendor timing checks and X collision injection. Same-address simultaneous dual-port writes are outside its contract; no conclusion about such collisions is drawn from the supported tests.
- **AHB scope:** all writer workloads use SRAM writes, SINGLE bursts, legal tags and halfword/word sizes. Read behavior, byte transfers, error responses, alternate chunk parameters and unsupported FIFO overrun are not covered by these six benches.
- **Reset scope:** component benches add several reset placements, and direct AHB checks stalled-work discard. MAIN has startup reset only; SDK has startup SDK reset and writer reset only. Those checks do not demonstrate end-to-end reset recovery at every capture/codec/SDK state.
- **Observation scope:** cycle-edge checks and bounded post-edge memory checks detect persistent mismatches at their observation points. They are not assertions about every transient value between edges. In particular, the SDK bench does not prove SRAM remains unchanged throughout its wait states.
- **Tracing:** `eval()` marks the current timestamp dirty; dumping is deferred until time next advances or simulation finalization. Consequently FST includes the settled last value after evaluations at that timestamp, including an SDK delayed event followed by an external clock evaluation. Intermediate same-timestamp delta values are not exposed. C++ callbacks still inspect their designated evaluation points, so a waveform cannot reconstruct every intermediate value that a callback checked.
- **Physical acceptance:** these are functional simulations. Even complete runs do not replace synthesis/mapping/fitting evidence, setup/hold reports, hardware CDC/transport bring-up or SRAM behavior on silicon.

Optional native Verilator coverage instrumentation is enabled by the build's `SIM_COVERAGE` setting and saved through `--coverage`. It records instrumented RTL activity, not a coverage percentage for this semantic checklist. Assertions, directed-grid counters, per-camera final counts and explicit fixture comparisons remain the semantic acceptance evidence.
