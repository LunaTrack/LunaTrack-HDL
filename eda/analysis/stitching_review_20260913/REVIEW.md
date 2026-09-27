# Ground-via addition check — 2026-09-13

> Historical snapshot: read the [current decision record](../../../hardware/PCB_COMPONENT_AND_SIGNAL_DECISIONS.md)
> and [final return-path check](../return_path_final_20260913/REVIEW.md) before acting.
> Later decisions reject custom stackup, remove PCLK DNP shunts, accept eyes-on-with-device
> operation, update SCCB/capacitors/crystal, and close the plane/stitching findings.
> Other unresolved electrical/manufacturing items remain open. Do not use this snapshot
> or any trial board as the current design source.

The revised layout substantially addresses the previous fast-signal transition concerns. No new clearance, connectivity or schematic-parity defect was found in this check. No source files were modified.

## Evidence and scope

Saved PCB SHA-256: `b6977995e5da09a355194196722cc1a024d2b6eb283a3b817194df3d7c7505b5`. Live source matched the frozen input at completion.

This is a targeted validation of the added vias and adjusted routing, using native KiCad 10 DRC/parity, refilled zone polygons, measured signal-to-GND-via distances, and a rendered copper overlay. It is not a repeated whole-board electrical, BOM, thermal, Gerber, impedance or EMC qualification. Previous unresolved electrical items remain outside this delta check.

## Results

- GND vias: **117 → 183**, net increase 66. UUID comparison identifies 67 new GND-via objects and one previous GND-via object absent. Total board vias: 408.
- Native DRC: **4 existing copper-edge-clearance errors, 20 silk/text warnings**, **0 unconnected items, 0 schematic-parity issues**. No clearance errors from the added vias.
- All 15 QIO signal vias now have a GND via within **1.326 mm**, versus a previous worst distance of 8.342 mm.
- DVP0 data transitions on In3.Cu have a GND via connecting the In2.Cu reference and at least one outer reference plane within **0.998 mm**.
- All camera PCLK signal vias have nearby GND vias, approximately **0.808–0.919 mm** away.
- All four USB signal vias have some GND via within **0.806–0.818 mm**. The reference-plane qualification below matters for interpreting these distances.

Confidence is high for native geometry/connectivity findings. Predicted signal-integrity improvement is engineering inference, not a waveform measurement.

## Reference-plane qualification

Of 67 newly identified GND-via objects, 61 have GND filled copper at their centers on In1.Cu, In2.Cu and In4.Cu. Six have GND fill on In1.Cu and In4.Cu, but not In2.Cu:

| X, Y (board mm) |
| --- |
| 65.09261, 153.041231 |
| 34.6000, 157.1900 |
| 35.1282, 153.6192 |
| 65.9200, 156.8400 |
| 58.6300, 128.8500 |
| 34.2646, 153.6954 |

These six vias are not disconnected or intrinsically bad; they join the other GND layers. They simply do not directly stitch the nearby In2.Cu reference at their positions.

The relevant remaining detail is connector-side USB D+ at **(35.052, 154.432)**. Its closest GND via at (35.1282, 153.6192) is 0.816 mm away but lacks In2.Cu ground there. The nearest GND via with In2.Cu and an outer-reference connection is approximately **2.253 mm away**. If making a further local improvement, arrange a nearby GND via inside the In2.Cu GND corridor, or extend that GND corridor to a suitable existing via where clearance and power routing permit. Do not interpret this as a demonstrated functional failure.

The former USB module-side transition problem is substantially addressed by the added vias. Among the checked fast In3.Cu transitions, the only other location farther than 2 mm from a qualified return via is **DVP0.VSYNC at (31.5722, 144.3482)**, approximately **4.294 mm** away. This is a lower-priority residual than USB or PCLK; 2 mm is a reporting threshold, not an electrical pass/fail standard.

The XCLK F.Cu/B.Cu transitions remain about 3.41–4.45 mm from their nearest GND vias; they are separate from the In3.Cu work. DVP1 VSYNC also retains a 3.264 mm F.Cu/B.Cu transition distance.

## Rerouted trace reference coverage

Native refilled-polygon centerline sampling beneath In3.Cu shows:

| Group | In2.Cu GND coverage |
| --- | ---: |
| DVP0 data | 95.5–96.7% |
| DVP0 PCLK | 95.1%, previously 91.0% |
| QIO | 93.1–96.8% |
| USB D+ / D− | 96.4% each |

The new via placement has not introduced a broad reference-plane split beneath these routes. Remaining local openings predominantly correspond to required antipads. Percentages are geometry statistics, not an impedance or compliance score. The visual check is available in `reference_overlay.png`; this depicts In2.Cu zone fills beneath selected In3.Cu signals, not all copper layers or power tracks.

## Recommendation

Keep these changes. There is no need to keep adding vias indiscriminately. Consider one local refinement at connector-side USB D+ to make the closest ground connection include In2.Cu. DVP0 VSYNC and the remaining outer-layer XCLK transitions are secondary opportunities if space is available. The previous broad QIO/data/PCLK return-via concern is substantially addressed.

Artifacts: `drc.json`, `geometry.json`, `added_via_connections.json`, `reference_transition_check.json`, `reference_overlay.png`, and frozen `inputs/`.
