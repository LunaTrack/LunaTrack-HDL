# JLCPCB production CAM review — 2026-09-28

## Verdict

The temporary JLCPCB CAM package for the submitted main board is consistent with the submitted release archive. The user also inspected the JLC preview and confirmed the remaining visual items before submitting the order: the QR marking is on the front side and does not interfere with the inductor footprint, POFV and tented thermal-via handling are correct, traces and drilling look correct, silkscreen is acceptable, and the soldermask subtraction is correct.

The release is therefore closed for this prototype order. This is a fabrication-file consistency check; it does not replace assembled-board bring-up or electrical/EMC qualification.

## Files checked

- JLC temporary review package: `eda/_review/gbr_main_Y9/`
- Submitted release archive: `eda/gbr/gbr_main.zip`
- Current source used for the read-only comparison: `eda/main_pcb.kicad_pcb`
- Viewer-only CAM bundle: `jlc_cam_for_gerbview.zip` in this directory

No KiCad schematic, PCB, project, library, or submitted production file was modified.

The temporary `_review` input package, raw CAM layers, and machine-readable intermediate results are intentionally retained only in the local analysis archive. They are not part of the tracked public source tree. This Markdown file records the final review conclusion and its scope; it is not a replacement for those local inputs.

## Automated checks

The two JLC YG ZIP files (`7859732a_y9.zip` and `PCB_7859732A_Y9.zip`) each contain the same 16 Gerber/drill/job entries as `eda/gbr/gbr_main.zip`, with byte-identical contents. The current board was also exported into an isolated analysis directory using its saved plot settings; all physical copper, mask, paste, outline, and inner-layer files match the submitted release. The only source-export difference was the known omission of ten filled-hatch F.Silkscreen rectangles. A fresh export that refills zones can serialize the B.Cu polygon differently, so the saved-board export is the correct comparison for this release.

The ODB++ layer map in JLC's processed CAM package is:

`TL/F.Cu`, `L2/In1.Cu`, `L3/In2.Cu`, `L4/In3.Cu`, `L5/In4.Cu`, `BL/B.Cu`, with front/back soldermask, front/back silkscreen, drill, and profile layers.

The machine-readable order data reports six layers, 80 × 45 mm, 1.6 mm FR-4, 1 oz outer copper, 0.5 oz inner copper, OSP finish, green soldermask, white silkscreen, resin-plugged vias, and QR marking enabled. It also contains the instruction that the L1-near-QR thermal vias remain unfilled and other vias use POFV.

Drill geometry agrees with the source: all 442 round 0.30 mm vias and the four non-via round holes match at zero measured coordinate error, and all four plated-slot centerlines match. The CAM tool definitions use 0.30 mm for the 442 vias, 0.70 mm for the two source 0.65 mm holes, and 0.85 mm for the two source 0.80 mm holes. Those diameter changes are CAM tool/finished-hole compensation; the coordinate and slot geometry are preserved, and the user visually confirmed that the drilling preview is correct.

There are 177 source vias placed in SMD pads. All 177 appear in JLC's resin-fill layer. The remaining plated vias are consistent with the explicit L1-near-QR thermal-via exception in the JLC order remark. The user visually confirmed the POFV and tented thermal-via treatment.

The QR-position CAM layer occupies approximately board coordinates x=22.44–27.44 mm, y=0.956–8.156 mm. This is close to the power/inductor region, so it was the one item that required a visual confirmation. The user confirmed it is front-side marking and clear of the inductor footprint.

The CAM metadata does not carry a stackup-name or laminate-name field (`camLaminatedConstructionDetailsList` and `camImpedanceList` are empty). The order/CAM confirmation page is consequently the authority for the selected `JLC06161H-3313` / Nan Ya NP-140F stackup. The user submitted only after checking the JLC confirmation view.

## Reusable viewer bundle

`jlc_cam_for_gerbview.zip` is a renamed, viewer-only copy of the processed CAM layers. It is useful for an independent inspection in KiCad GerbView, but it is not a replacement upload archive. Open all copper layers, both masks, silkscreens, outline, drill, `JLC-Via_Resin_Fill.gbr`, and `JLC-QR_Mark_Position.gbr`; toggle layers individually and verify the same points checked in the JLC preview.

The raw machine-readable results are in the local analysis snapshot as `inspection.json`, and the current-board comparison is in the same local snapshot as `current_board_comparison.json`.

## Scope limit

This `_review` package contains the main-board order (`gbr_main_Y9`). No receiver-board production package was present in this temporary directory, so this report does not claim a second CAM package was checked.
