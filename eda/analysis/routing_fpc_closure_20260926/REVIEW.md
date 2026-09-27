# Final routing and fabrication-file closure — 2026-09-26

## Decision

**GO for the reviewed bare-PCB prototype / hand-assembly batch**, retaining the previously agreed fabrication requirements and dispositions of the main-board imported-footprint exceptions. No remaining electrical/layout blocker was found in this focused closure check. This is a release consistency assessment, not hardware qualification for volume production.

This closes the receiver D1 reference issue, receiver metadata mismatch, and stale receiver fabrication outputs from `../routing_fpc_review_20260926/REVIEW.md`. Main-board regulator/LED/component qualification and previously reviewed exceptions were not reopened. The user's reported JLC DFM result is accepted as fabrication context; no independent upload or DFM-service reproduction was performed.

## Closure evidence

| Item | Result / confidence | Evidence |
|---|---|---|
| Receiver D1 reference | **Closed; deterministic native geometry.** The former 4.49 mm unreferenced B.Cu edge run is gone. B.Cu centerline coverage rose from 46.27% to 89.05%; maximum gap per individual segment is now 0.3742 mm, around local clearances/escapes. | `fpc/routing_geometry.json`; prior snapshot |
| Receiver nearby changed signals | D6's B.Cu portion is 100% referenced. Changed camera-side D5/D6 sections have only short local gaps, at most about 0.60 mm per segment. No replacement long edge gap was found. | `fpc/routing_geometry.json` |
| Receiver metadata | **Closed; native-file consistency.** C1 LCSC is C380328; native schematic parity reports zero issues. Connector values and testpoint attributes no longer produce prior parity warnings. | `fpc/drc.json`; `fpc/netlist.xml` |
| Main connected pads | 593 checked; zero pad/net mismatches, zero missing expected pads, zero native unrouted items. Net-length/layer/width/via summaries are unchanged from the prior routing review. | `main/routing_geometry.json`; `main/drc.json` |
| Receiver connected pads | 84 checked; zero mismatches, zero missing expected on-board pads, zero native unrouted items. New U1–U4 IR LEDs are explicitly `on_board no` / `exclude_from_board` and correctly omitted from PCB-required-pad checks. | `fpc/routing_geometry.json`; native schematic / XML |
| Gerber physical layers | **Matching.** Main's six copper and receiver's four copper layers, mask, paste, outline and back silk match fresh refilled exports using stored plot settings. Aperture macro bodies also match; no unsupported Gerber commands were recorded. | both `gerber_semantic_comparison.json` files |
| Drills | Both PTH and NPTH files match fresh exports for both boards, ignoring comments/timestamps while retaining units, tools and coordinate commands. | both `drill_comparison.json` files |
| Order ZIPs | Both `eda/gbr/gbr.zip` and `eda/fpc_recv_pcb/gbr/gbr.zip` contain the required Gerber/drill files, with payload bytes matching the corresponding current release-directory files. | both `zip_comparison.json` files |
| Source preservation | All eight principal PCB/schematic/project/rule files have matching before/after SHA-256 hashes. No source, library, release Gerber, archive or FPGA file was edited. | `source_hashes_before.json`; `source_hashes_after.json` |

Centerline coverage and maximum per-segment gaps are diagnostic geometry, not transmission-line simulation or EMC acceptance criteria. Native reference layers remain F.Cu → In1.Cu and B.Cu → In4.Cu on the main board, plus In3.Cu → In2.Cu; F.Cu → In1.Cu and B.Cu → In2.Cu on the receiver.

## Non-blocking discrepancies

Native main DRC reports the same four copper-edge clearance errors and 21 silk/text warnings. Receiver DRC has zero errors and 22 silk warnings. These counts retain the previous reviewed exceptions and the user's reported DFM disposition.

Main schematic parity has one cosmetic Value-field mismatch: PCB U3's Value is `U3`, schematic Value is `~`. There is no associated pad/net or footprint-identity mismatch. It is optional metadata cleanup, not a reason to regenerate the physical layout.

The front-silkscreen plots have a documented rendering difference: the GUI-generated release files include ten extra dark hatch regions on each board that the CLI export omits, with or without its zone check. All those differences lie within the existing source `gr_rect` artwork marked `(fill hatch)` on F.SilkS, including stroke allowance. Aperture macro bodies match. This is limited to intentional silk hatching; it is not stale copper/mask/drill evidence and no new export is requested for it. See the `front_silk_difference` records in `closure_summary.json` and both `gerber_saved_comparison.json` files.

## Camera regulator clarification

Subsequent discussion reduced the expected camera load: GC0308's datasheet gives **70 mW typical** at VGA/30 fps, equivalent to 25 mA at 2.8 V, or about 75 mA for three sensors. A preliminary 100 mA total budget is reasonable but not a guaranteed module maximum. A smaller output window alone does not establish lower consumption if the internal sensor/ISP clocks remain active.

The selected MICRONE ME6206A28XG's exact 2.8 V table gives 200 mV maximum dropout at 80 mA, 25 °C; main supply nominal headroom is about 493 mV. Thus expected-load dropout is unlikely and no regulator replacement is recommended from this evidence. The previous 200 mA corner discussion remains a conditional high-load case, not the expected operating point. Confirm actual module current, startup and rail regulation during bring-up. Supporting regulator evidence remains `../final_review_20260920/sources/ME6206_p6.png`; GC0308 manufacturer specification is in the [datasheet technical-specification table, p. 4](https://www.camemaker.com/shop/gc0308-galaxycore-gc0308-0-30mp-fsi-rolling-30fps-2137/document/193).

## Scope and next step

Ran fresh native netlist export, DRC with parity and in-memory refill, native high-speed ground-reference geometry on both boards, saved/refilled Gerber comparisons, drill comparisons, archive-payload checks and source hashes. All comparison exports are isolated under this analysis directory and must not be mixed into release archives.

This pass deliberately did not repeat full schematic/PCB/cross/EMC/thermal/SPICE/lifecycle/BOM sourcing analyses, material-specific impedance calculations or external DFM uploads. Their earlier evidence/limits remain in the prior reviews. No new component-availability or resistor-BOM lock claim is made.

Proceed with the small hand-assembled batch using the final intended fabrication options, including filled/copper-capped via-in-pad where previously required. Verify real cable continuity before power: both main-to-receiver cables still require main pin `n` → receiver pin `11-n` as documented in the prior `CABLE_PINMAP.md`. Hardware testing on assembled units remains the gate for volume production.
