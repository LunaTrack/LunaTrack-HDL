# Saved PCB routing re-review — 2026-09-13

> Historical snapshot: read the [current decision record](../../../hardware/PCB_COMPONENT_AND_SIGNAL_DECISIONS.md)
> and [final return-path check](../return_path_final_20260913/REVIEW.md) before acting.
> Later decisions reject custom stackup, remove PCLK DNP shunts, accept eyes-on-with-device
> operation, update SCCB/capacitors/crystal, and close the plane/stitching findings.
> Other unresolved electrical/manufacturing items remain open. Do not use this snapshot
> or any trial board as the current design source.

## Verdict and scope

The revised In2.Cu ground copper substantially addresses the previous broad reference-plane discontinuities under the In3.Cu DVP0, USB, and QIO routes. Keep this approach and the selected standard six-layer stackup. A wholesale reroute is not justified by this re-review.

The remaining priorities are local return connections at layer transitions and qualification of the camera supply branch. SWD can reasonably remain in its current routing for conservative-speed bring-up, with hardware validation. This is a targeted delta review, not a new whole-board fabrication approval. The unresolved component, camera-module, power-budget, and bring-up items in the earlier full review remain open unless explicitly superseded below.

The design source was not edited. A disposable stitching proposal is in `stitching_trial/main_pcb.kicad_pcb`.

## Inputs and evidence

- Frozen saved input: `inputs/main_pcb.kicad_pcb`; SHA-256 `6de190aa78493acc37f3ddbc2d12c42e166e09776d316e9fa6c651ec68382c71`. Source matched this hash during review. Other input hashes are in `input_hashes.json`.
- Native KiCad 10 geometry: 168 footprints, 344 vias, including 117 GND vias; 80 × 45 mm board.
- Native DRC and schematic parity: **4 errors, 20 warnings, 0 unconnected items, 0 schematic parity issues**. The four errors are the existing D2 cutout copper-edge clearances. The warnings are 15 text-height, 4 silk-edge-clearance, and 1 text-thickness warnings. No new waiver is implied.
- Project context read: `hardware/PCB_COMPONENT_AND_SIGNAL_DECISIONS.md`, `hardware/DESIGN_INPUTS.md`, `hardware/MAIN_PCB_DESIGN_BRIEF.md`, `hardware/FIRST_POWER_UP.md`, and `eda/README.md`; prior report `eda/analysis/full_review_20260912/REVIEW.md`.
- Current user decisions supersede older markdown: removed DNP PCLK shunts, single 2.8 V GC0308 module supply, and eyes normally on while the device is on. Old population/current assumptions are not silently treated as current requirements.

## Fast-signal reference copper

**Confidence: high for geometry; medium for predicted electrical improvement. Evidence: native filled polygons and track coordinates.**

`geometry_check.py` refills the frozen board in memory and samples the In2.Cu copper directly beneath In3.Cu track centerlines at approximately 0.1 mm intervals. Results describe geometry, not an impedance or EMC compliance score. Lengths below count only the In3.Cu portions, including any branches.

| Signal group | In2.Cu GND beneath sampled centerline |
| --- | ---: |
| DVP0 D0–D7 | 95.4–96.8% |
| DVP0 HSYNC / VSYNC | 95.2% / 94.9% |
| DVP0 PCLK | 91.0% |
| QIO SCK, CSN, IO0–IO3 | 93.7–96.7% |
| USB D+ / D− | 96.4% each |
| SWCLK / SWDIO | 21.5% / 8.8% |

The remaining fast-signal gaps are predominantly normal clearance openings around signal vias. Do not try to force these metrics to 100% by filling required antipads. PCLK0 also has a small local interruption near (42.41, 142.98) beside the +2V8 via near (42.49, 143.58); this deserves attention if that local routing is edited, but it is not the former long split-plane crossing.

See `reference_overlay.png`: green is In2.Cu GND; grey is other zone copper; cyan DVP0, yellow QIO, pink USB, purple SWD; white dots are existing GND vias. This view omits other layers and power tracks, so it is not a complete copper plot.

## Return vias: four feasible local additions

**Confidence: high for placement/rule compatibility; medium for signal-integrity benefit. Evidence: separate filled-board trial and native DRC.**

The unchanged count of 117 GND vias is not itself evidence of inadequate grounding. Location matters. The SCK transition near (79.38, 154.08) is about 8.34 mm from its nearest existing GND via, and both PCLK0 ends also have several-millimetre distances.

The trial adds four through GND vias, 0.45 mm diameter / 0.30 mm drill:

| Purpose | Candidate X, Y in KiCad board mm | Distance from selected signal via |
| --- | --- | ---: |
| QIO SCK, resistor-side transition | 79.1277, 155.0764 | 1.03 mm |
| DVP0 PCLK, AG32-side transition | 52.9336, 142.4000 | 1.00 mm |
| DVP0 PCLK, camera-side transition | 29.0000, 137.4000 | 1.00 mm |
| USB, connector-side transition | 36.0520, 156.4320 | 2.24 mm |

Native DRC on the complete four-via trial reports the same **4 errors / 20 warnings**, with **0 unconnected items and 0 parity issues**. No tracks or footprints were moved. These are practical improvement candidates, not evidence that four vias establish EMC compliance.

USB remains less satisfactory near the module-side transition around (65.8, 155.023), where the nearest existing GND via is about 5.29 mm away. A conservative 0.25 mm-grid search within 3 mm found no placement without moving existing copper. That search is not a proof that every possible location is impossible. If making one local routing accommodation, prioritize a closer USB return connection here. A single connector-side candidate does not satisfy the ideal pair-of-return-vias-at-each-transition recommendation in the [Espressif USB layout guidance](https://docs.espressif.com/projects/esp-hardware-design-guidelines/en/latest/esp32c5/pcb-layout-design.html#usb).

## Power routing

**Confidence: high for branch connectivity and dimensions; conditional engineering estimate for voltage drop; no thermal/current qualification.**

The important 15 mil (0.381 mm) +3V3 In2.Cu route is a camera-regulator/clock-buffer branch, not the entire board's 3.3 V feed. In an in-memory cut test, removing its 15.266 mm diagonal segment separated U19 pin 3, U15 pin 1, C45/C52/C53 and TP3 from L1. U5, U18, FB1 and the other main 3.3 V loads remained with L1. Results are in `power_cut_connectivity.json`.

The approximately 21.24 mm of 0.381 mm trace in that link contributes about **27.5 mΩ at 35 µm copper**, or **64.1 mΩ at 15 µm copper**, before vias, other traces, zone spreading resistance and temperature effects. The very short 0.2 mm segment adds less than 0.6 mΩ in those cases. These are copper-resistivity calculations, not measured values or a guaranteed upper bound on the complete branch path.

- At 100 mA, that trace contribution is roughly 2.8–6.5 mV.
- At 300 mA, roughly 8.3–19.4 mV.
- At 500 mA, roughly 13.9–32.4 mV.

There is no basis to call this branch inadequate merely because it is 15 mil rather than 20–30 mil. Its actual load is the camera regulator input plus the clock buffer. The exact camera-module current remains unknown; use the aggregate three-camera active/startup current when closing the voltage-drop and regulator thermal budget. Do not widen this route by cutting back the newly restored fast-signal reference copper.

Other narrow traces need their served load considered: the long 0.254 mm +2V8 backside route includes SCCB pull-up distribution, and the narrow VBUS_RAW switch branch is control wiring, not the main USB load path. Minimum width anywhere on a net is therefore a misleading current-capacity test.

Native DRC finds no disconnected power or GND items after the change. That establishes connectivity, not transient rail quality. No measured camera current, final fabrication copper thickness, or complete PDN/thermal model is available to certify all power paths.

## SWD, SCCB and UART

**Confidence: medium; engineering assessment, not hardware validation.**

SWCLK has about 57.6 mm and SWDIO about 48.4 mm of total In3.Cu routing. Most lacks nearby In2.Cu GND, but the more distant In4.Cu ground reference still exists. Describe this as a weaker/less controlled reference environment, not a board with no ground return at all.

Keeping these routes and starting SWD at approximately **100–500 kHz** is a reasonable bring-up choice, not a guaranteed maximum frequency. Lower clock rate gives settling time but does not slow a fast output edge; ringing can still create clock-threshold recrossings. Use a short external debug cable with a close ground conductor. With the external probe active, ensure the C5 SWD outputs are high impedance. With C5 acting as programmer, it must release SWDIO correctly for turnaround. If tuning is needed, reduce drive/slew where supported or consider source-side series damping on SWCLK; do not blindly insert a resistor at the target end or assume all external probes have identical drive circuits.

SCCB and UART are lower priority than the continuous fast buses for reclaiming the nearest reference plane. Conservative operating rates, suitable SCCB pull-ups, and hardware checks are appropriate. Their low repetition rate does not by itself imply slow edges. I would not reroute the whole board just to provide In2.Cu GND under these nets.

## Analyzer triage and review limits

- Ran schematic parsing for the saved schematic; reran PCB `--full`, cross-analysis, and EMC analysis for this routing revision. Final counts: schematic 50, PCB 270, cross 22, EMC 69 findings. These counts are not counts of accepted design defects.
- Native frozen-board DRC/parity, native filled-polygon sampling, source-versus-snapshot hashing, branch cut connectivity, SVG rendering/visual inspection, and DRC of the proposed four-via copy provide the direct evidence for this report.
- Generic EMC GP-001 reports missing return-path data despite PCB `--full`; its score cannot assess this plane revision. The native polygon analysis supplies the missing geometry check. Generic multiple-ground-domain findings also conflate intentional LED sense domains with ground-plane problems.
- Parser MPN coverage is zero and datasheet-backed findings are zero. Component electrical/pin/regulator conclusions from these analyzers are **consistency only**. The raw geometry findings above do not require MPN inference. Cross-analyzer labels such as “high trust” do not turn topology checks into datasheet evidence.
- This delta review does not repeat the previous full component, pinout, lifecycle, regulator-stability, thermal, or Gerber reviews. No final fabrication Gerbers were regenerated or qualified here. No SPICE simulator was available in the earlier environment check; no new circuit simulation or field solver was run.
- DC trace estimates do not establish allowable temperature rise or worst-case dynamic droop. No eye diagram, SWD waveform, powered camera current, or emissions measurement exists yet.
- Older full-review gaps remain: final capacitor effective capacitance/rating and other BOM decisions, exact module electrical data/current, debug/recovery implementation, and relevant power/LED bring-up checks. The plane change does not close these.

## Recommended next changes

Keep the new plane arrangement. Adopt the three close QIO/PCLK return-via candidates if convenient, and the fourth USB candidate as an incremental improvement. Consider a small local accommodation for the module-side USB return. Keep SWD routing with conservative-speed bring-up and correct bus ownership. Close camera current and supply qualification before assigning a current-capacity pass to the camera branch.
