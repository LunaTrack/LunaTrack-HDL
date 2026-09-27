# Final peer review before fabrication — 2026-09-20

## Decision and scope

**Conditional go for a hand-assembled prototype bare-PCB order.** I found no new definite wiring or selected-package error that requires another routing redesign. Refill zones, save, and regenerate the manufacturing archive before release; order the intended JLC06161H-3313 / Nan Ya NP-140F construction with epoxy-filled and copper-capped vias. This is prototype-readiness peer review, not hardware validation, optical-safety certification, or production signoff.

The largest unresolved functional margin is the shared 2.8 V camera regulator. The exact camera modules' combined current and voltage requirements remain unknown. Its nominal 300 mA label is insufficient to establish regulation from 3.3 V. A prototype order is reasonable with this explicitly accepted bring-up risk; a guaranteed three-camera power budget is not established.

User confirmed bare PCBs and hand assembly. Fiducials and CPL are therefore not release blockers. Component availability/backorders are deliberately excluded from the decision at the user's request. Intentionally excluded parts are not treated as missing procurement mistakes.

All analysis used isolated copies or read-only native APIs. No source KiCad PCB, schematic, project, design-rule, library, or FPGA files were edited. The four principal KiCad source hashes are identical before and after this review.

## Verified current revision

| Item | Current result |
|---|---|
| PCB | 80 x 45 mm, six copper layers, 168 footprints, 171 nets |
| Routing | 1,521 track segments; 431 vias; 40 zones; zero unrouted connections |
| Ground vias | 202 |
| Native pad/net comparison | 593 schematic-connected physical pads checked; zero net mismatches; zero missing expected pads |
| Native DRC after in-memory refill | Four D2 copper-to-cutout errors against the project's 0.5 mm rule; 21 silk/text warnings; zero unconnected items |
| Native schematic parity | 46 property/value discrepancies, not net or pad assignment discrepancies |
| Native ERC with library paths resolved | Zero errors; 139 warnings, all involving imported symbols' Unspecified pin types |
| Active sourced BOM | 131 placements, 41 distinct LCSC IDs; uploaded CSV matches all IDs and quantities after stripping whitespace and consolidating repeated IDs |
| Intentionally unpopulated | R11 is DNP, with its optional reset pull-up footprint retained |
| Other excluded placements | 36 references, including U5/U6/Q1, reset/boot buttons, jumpers, and testpoints |

**Analyzer correction:** the generic BOM manager reports 132 placements because it merges DNP R11 into the populated 10 kOhm group. The current native schematic has 131 populated BOM-included parts, and `eda/main_pcb.csv` correctly orders two populated 10 kOhm resistors, not three. The CSV is not missing R11. Likewise, lack of MPN fields is not a sourcing blocker for this user's LCSC-number-only workflow: all 41 selected IDs were opened in the live LCSC catalog and their nominal identities/packages were checked.

The previous September 15 report's unassigned-resistor and absent-Gerber findings are superseded. Old LN2115/AO3400A circuit assessments do not describe this board.

## Actions before releasing manufacturing files

### 1. Refill, save, and re-export the final archive

The existing `eda/gbr/gbr.zip` contains 16 files and matches its loose source exports byte for byte. Compared with a new export of the currently saved PCB:

- All six copper layers have matching Gerber primitives after removing plot-order and aperture-number differences.
- Both masks, both paste layers, back silkscreen, and Edge.Cuts match.
- Both drill files match, including their tool definitions and hole/slot instructions apart from comments.
- Front silkscreen has ten extra filled shapes in the existing release export.

**A further check with `--check-zones` changes four F.Cu region records.** The other layers remain geometrically consistent. This is why comparing only timestamps, or only the saved copper to the existing export, is insufficient. The zone-refilled native DRC still reports no new copper-clearance or connectivity error.

The practical action is to press B/refill in KiCad, save, rerun DRC, regenerate all Gerbers and drills together, and rebuild the ZIP. Inspect the resulting CAM preview, including the SK6812 cutout. Do not mix review-only exports from this folder into the release archive individually.

Evidence: `gerber_semantic_comparison.json`, `refill_comparison.json`, `refill_fcu_delta.json`, `drill_comparison.json`, and `current_consistency.json`. The comparison checks supported KiCad Gerber primitives and separately verifies aperture-macro definitions; it is not a general Gerber field solver or a replacement for the fabricator's CAM check.

### 2. Use the fabrication process the layout requires

There are 400 vias with 0.45 mm copper diameter / 0.30 mm drill, and 31 with 0.60 / 0.30 mm. The smaller vias have 0.075 mm nominal annular rings. This size is explicitly listed by JLC for its POFV process; it is not inherently an unmanufacturable design.

The native geometry check found 173 via-center/SMD-pad coincidences excluding testpoints, including U5 and small passives. This is a count of pad coincidences, not necessarily 173 unique vias. Specify **epoxy-filled and copper-capped vias (POFV)**. Ordinary tenting or soldermask plugging is not equivalent. Hand assembly does not eliminate solder-wicking risk from open holes in small pads. All 431 via drills are 0.30 mm; the component PTH drills are separately identified at 0.60 mm. A separate hole-clearance check found no via-to-component-drill edge spacing below 0.60 mm, exceeding the published 0.45 mm POFV separation guidance.

JLC currently describes resin filling/capping as available without extra charge on six-layer and higher boards. Verify the selected order option rather than assuming it from the layer count. Sources: [JLC via covering](https://jlcpcb.com/help/article/pcb-via-covering), [JLC POFV dimensions](https://jlcpcb.com/news/free-via-in-pad-6-20-layer-pcbs-pofv).

Select **JLC06161H-3313, not 3313A**, and the intended NP-140F material. The saved KiCad stackup still contains generic FR4/Dk 4.5 and 35 um copper on all layers. That metadata is not an accurate specification of the chosen JLC construction and must not silently override the order. The plane check used the physical layer adjacency, not these generic dielectric numbers.

### 3. Treat D2's four DRC errors according to the actual routed-edge capability

Measured D2 copper-to-cutout clearances are 0.3500, **0.2467**, 0.3154, and 0.3500 mm. They fail the project's blanket 0.5 mm rule. However, JLC's current rigid-PCB capabilities specify **0.2 mm minimum copper clearance to routed edges and routed slots**. All four measured gaps exceed that minimum. The numerical comparison is a better basis for accepting this intentional footprint than its library provenance alone.

I do not classify those four errors as a mandatory redesign for the selected routed bare-PCB process. Preserve the intended cutout and inspect the production preview. More margin would improve tolerance to routing variation, but this is not a V-score edge and the stricter V-score criterion should not be applied to it. The exact OPSCO datasheet pinout was visually checked: 1 GND, 2 DIN, 3 VDD, 4 DOUT, matching this board.

Source: [JLC rigid-board capabilities](https://jlcpcb.com/capabilities/Capab); local `sources/SK6812.pdf`, page 5; `drc_resolved.json`.

## Electrical review

### Shared camera supply — unresolved load-dependent margin

U20 is the selected **MICRONE ME6206A28XG**, not an assumed pin-compatible regulator from a different vendor. Its X-package pinout is correctly wired: 1 GND, 2 output, 3 input. The part-specific voltage table in the LCSC-linked MICRONE V20 datasheet gives 200 mV maximum dropout at 80 mA and 400 mV at 200 mA, at 25 C. Its 300 mA figure is a typical maximum-output-current entry tested with 1 V headroom; it does not guarantee 300 mA at 0.5 V headroom.

The TPS divider gives nominal `0.596 * (1 + 100/22.1) = 3.2928 V`, leaving about **0.493 V nominal headroom** above 2.8 V. Using the TPS datasheet's feedback limits and 1% divider extremes gives a conservative illustrative range of about 3.158–3.432 V before dynamic drops. At the low end, headroom is only 0.358 V above nominal 2.8 V, or about 0.302 V above a +2% LDO setpoint. Thus a worst-case 200 mA regulation guarantee does not follow from the nominal rails. Copper loss and transients reduce margin further.

This does **not** establish that the board will fail: actual camera current may be much lower. Measure the combined module current, startup peak, and regulator input/output with all three cameras running at the intended mode. If the combined load approaches 200 mA or regulation is lost, select a lower-dropout regulator with the exact matching pinout/capacitor requirements, or revise the supply arrangement. Do not substitute based only on the name SOT-23. The module's claimed single 2.8 V supply and NC DVDD/DOVDD are user-provided assembly information, not independently verified module-datasheet facts.

Evidence: `sources/ME6206.pdf` pp. 3 and 6, including the rendered table `sources/ME6206_p6.png`; native schematic; [TI TPS54302 datasheet](https://www.ti.com/lit/ds/symlink/tps54302.pdf). Other MICRONE revisions may differ, so retain the exact supplied-part specification when sourcing a replacement.

### TPS54302 and USB power

U1's selected TI TPS54302 pin assignment matches: 1 GND, 2 SW, 3 VIN, 4 FB, 5 EN, 6 BOOT. The 100 kOhm / 22.1 kOhm divider, 6.8 uH inductor, 47 pF feed-forward capacitor, and bootstrap capacitor are connected coherently. L1's selected ZE part is rated 3.3 A, with catalog saturation current 4.3 A. The three 22 uF ceramics give 66 uF nominal; the extra electrolytic remains in parallel. This is not a claim of measured loop stability or full 3 A thermal operation.

The TPS54302 requires at least **4.5 V operating input**. A dedicated nominal 5 V supply with a suitable cable is sensible, but a sagging PC connection can leave insufficient margin after the cable and Q1. Check voltage at the buck input during startup and load changes. A working USB data connection does not itself establish permission/capability for the board's full operating current from every PC port.

Q1 is correctly arranged as a high-side P-channel power switch, with its source at VBUS_RAW, drain at VBUS, and gate switched/pulled back to the source. SW1 switches the gate rather than carrying board load current. This is not a current-limited inrush controller.

**J1 pin 2 is still directly connected to USB VBUS_RAW.** If the debugger supplies its own 5 V while USB is also connected, the two sources are tied together. Use a debug cable/adapter with the 5 V contact disconnected when USB powers the board, or otherwise ensure a single source. The user-supplied debugger map is consistent with the net assignments: J1 4 board TX -> debugger RX, 6 board RX -> debugger TX, 3 SWDIO, 5 SWCLK, 7/8 GND, 9 reset, and 1/10 NC for the debugger's 3.3 V contacts. Physical mating orientation must follow the connector view, not a mirrored top-view assumption.

### MT9284 / BSS138K IR channels

All three MT9284BS6 channels have the correct SW/GND/FB/EN/OV/VIN connections and selected B-variant 250 mV feedback. OV senses the output rail, the Schottky cathode goes to output, and each NMOS has gate = PWM, source = sense/FB node, drain = LED return. The gate pulldowns keep the channels off while their GPIOs are high impedance. The blocking orientation is correct for interrupting the LED current path during PWM-off; real leakage is not mathematically zero.

The exact **ElecSuper BSS138K C5224263** datasheet specifies 60 V VDS and **4.5 Ohm maximum RDS(on) at VGS=2.5 V, ID=100 mA, 25 C**. With roughly 3.3 V gate drive and 0.25 V at its source, the nominal VGS is about 3.05 V. At 20 mA, even 4.5 Ohm corresponds to only 90 mV and 1.8 mW; at 10 mA, 45 mV and 0.45 mW. This is a sound choice for these small currents; the 10 V catalog headline was not the relevant test condition. These calculations are not a temperature-characterized transient model.

C35/C39/C44 are the output capacitors: selected 4.7 uF, 35 V X5R. C38/C42/C49 are the local input bulk capacitors. The MT9284 datasheet recommends 4.7 uF input and output ceramic capacitors, while its front-page example uses 1 uF. The selected 35 V rating is above its nominal 28 V open-load clamp; PS14 is 40 V and the external FET is 60 V. No 25 V 100 nF capacitor was found directly across these boost outputs.

The external NMOS removes the output capacitor's direct discharge path through the LEDs during PWM-off. It does not prove ideal PWM linearity: EN and the series MOSFET are both being modulated, and the driver's soft-start/control-loop behavior still matters. Scope sense current at turn-on, low duty cycle, and full duty. The datasheet recommends 20 kHz–1 MHz for EN PWM; a particular firmware frequency/duty range was not electrically validated here. Avoid interpreting the one generic SPICE pass as a switching-driver/PWM simulation.

Evidence: `sources/MT9284.pdf` pp. 2, 3, 6–8; `sources/BSS138K.pdf` pp. 1–3; native netlist. [Selected MT9284](https://www.lcsc.com/product-detail/C181740.html), [selected BSS138K](https://www.lcsc.com/product-detail/C5224263.html).

### Digital, recovery, and camera interfaces

- U5 USB D-/D+ reach GPIO13/GPIO14 through their intended series resistors. The UMW USBLC6-2SC6 signal-pair and power/ground assignments are consistent with the cached exact-vendor sheet. USB-C has separate 5.1 kOhm CC pulldowns.
- C5 BOOT is on GPIO28 / module pad 15; GPIO27 remains unforced. The enable/reset RC and manual reset access remain present.
- AG32 SDA is on package pin 34, SCL on pin 30. Supply, ground, oscillator, reset, and boot assignments were checked against the user-designated `eda/AG32VH407VGT6_Pinout.csv` and native notes. No FPGA mapping or logic was changed or rebuilt.
- U19 is the selected UMW TCA9546APWR. Upstream pullups go to 3.3 V; all three camera-side SCCB pullup pairs go to 2.8 V. Its address straps and reset network are present.
- U15's 74AVC1T1004 input domain is 3.3 V, output domain 2.8 V; OE is held low and ground pins are connected. The three used outputs have series resistors; the fourth is intentionally NC.
- The Lingxing AHCT buffer is selected in SOT-353, matching the SC70-5 footprint; it supplies a 5 V logic output to SK6812 from a 3.3 V input.
- The selected 10-pin and 24-pin FPC connectors are bottom-contact, 0.5 mm pitch, intended for 0.3 mm flex. Their procurement identities match that intent. The complete external flex/camera assembly's pin order, contact-face orientation, and voltage thresholds still require the real mating assembly to establish compatibility.

### Crystal

X1 C362368 is 12 MHz / CL 9 pF in 3225-4P, and C18/C32 now select **13 pF C0G 0402**. Equal 13 pF shunts contribute 6.5 pF in series. Reaching 9 pF effective load therefore requires approximately 2.5 pF effective additional loading from device pins, PCB, and mutual capacitance. That is a plausible starting selection, not a measured extraction. Ground-plane stackup alone cannot establish the exact final load; startup, frequency, and drive-level checks remain hardware tuning items. R12 correctly selects a 0402 zero-ohm part and preserves series-resistor tuning access.

## BOM findings

All 41 selected LCSC IDs were examined through live catalog pages. The detailed evidence is in `bom_verified.csv` / `bom_verified.json`. No selected nominal package mismatch was found in that pass. Important distinctions:

| References | Schematic value | Selected part's value | Consequence |
|---|---|---|---|
| R22 | 12.5 Ohm | C49654297 = 12.4 Ohm, 1% | Face current nominal 20.16 mA |
| R28, R40 | 25 Ohm | C49656152 = 25.5 Ohm, 1% | Each eye current nominal 9.80 mA |

These differences are small and do not require a footprint change. Accept them explicitly and update the schematic labels when convenient, or order the intended values. With the MT9284's 238–262 mV feedback limits and 1% resistor tolerance, the static face range is approximately 19.00–21.34 mA and each eye approximately 9.24–10.38 mA, before temperature and dynamic effects. Sense-resistor dissipation is only a few milliwatts, comfortably below the selected 100 mW rating.

Capacitor catalog values, nominal ratings, dielectrics, and package sizes match their assigned footprints. C13/C30 are 47 uF / 16 V electrolytics, diameter 6.3 mm and height 5.4 mm, on the low-voltage rails; they are not boost-output bulk capacitors in this revision.

**Evidence gap, not a newly demonstrated failure:** LCSC's linked PDF for SAMWHA C5177178 is headed `CS3216X7R475K500NRI` (4.7 uF / 50 V), not the selected `CS3216X5R226M160NRI` (22 uF / 16 V). It cannot validate the selected part's DC-bias curve. The AIDE 4.7 uF sheet is a generic family specification, also without a part-specific bias curve. Do not claim exact effective capacitance from voltage rating alone. Obtain the correct curves if closing the design analytically, or verify ripple, startup, and load response on the prototype. There is no recommendation here to return to the abandoned LN2115/output-capacitor topology.

The 46 native schematic-parity issues consist of 36 footprint-field discrepancies and 10 PCB value discrepancies (`~` on imported footprints). These are metadata cleanup items for the retained schematic BOM, not evidence that the physical pin wiring is wrong. Avoid exporting a new BOM from stale PCB value fields.

## Routing and ground references

The exact earlier In3/In2 geometry script was rerun, and an additional pass sampled every 0.05 mm with the correct layer mapping:

| Signal layer | Adjacent reference examined |
|---|---|
| F.Cu | In1.Cu GND |
| In3.Cu | In2.Cu GND regions |
| B.Cu | In4.Cu GND |

The saved API's layer names were resolved through the board's actual layer IDs, avoiding the previous F.Cu/In2 reference mix-up.

Representative centerline coverage from the finer pass:

- DVP0 data and PCLK on In3: approximately 94.4–96.8% / 95.2%.
- QIO on In3: approximately 93.2–97.0%; SCK 94.3%.
- USB on In3: both 96.5%; on B.Cu: approximately 96.2–96.3%.
- DVP1's long F.Cu data/PCLK routes: approximately 98.1–98.5%; XCLK 99.1%.
- DVP2's main F.Cu data routes: approximately 96.2–97.7%; PCLK 97.1%.
- SWCLK/SWDIO remain on F.Cu/B.Cu, with F.Cu correctly checked against In1 and B.Cu against In4.

Many uncovered samples are signal-via antipads. A percentage on a very short escape segment can look poor despite only about half a millimeter of missing copper. The check also records a +/-0.3 mm lateral corridor; centerline coverage alone is not a guarantee of impedance or return-current quality. The gap statistic is per track segment and must not be misrepresented as the largest continuous gap across an entire routed net. No new long high-speed crossing over the old power split was identified.

USB's central In3 pair is 31.547 mm per conductor at 0.15 mm width. Its main B.Cu sections remain 0.16 mm, with short 0.20 mm escapes. The historical approximately 91.7 Ohm estimate was not independently re-solved as a material-specific field solution in this review; do not mistake saved generic FR4 metadata for the requested NP-140F stackup.

No new DVP length-tuning or broad stitching-via exercise is recommended from these geometry results. End-to-end timing still includes the external flex, camera output timing, receiver setup/hold, and actual clock phase. Start bring-up at conservative interface/debug rates and validate all three cameras together.

The power-trace listing is track-only and excludes parallel plane copper. In particular, a long 0.2 mm +3V3 branch should not automatically be called the full-load supply bottleneck. A complete measured current budget is still needed before claiming full-load PDN/thermal margin.

Evidence: `geometry.json`, `layer_reference_check.json`, `reference_overlay.png`, `front.png`, `back.png`. Plane sampling is geometric evidence, not IBIS/TDR/EMC certification.

## First-board validation sequence

1. Inspect solder joints and polarities; check rail resistance before powering. Leave R11 unpopulated unless deliberately enabling its optional pull-up; fit BOM-excluded hardware according to the assembly plan, not the generic analyzer's merged quantities.
2. Use a current-limited 5 V bench source. Check VBUS, 3.3 V, and 2.8 V before connecting all cameras or enabling IR channels.
3. Verify crystal startup and both processors' reset/boot/recovery access. Exercise USB with both plug orientations and the intended debug cable arrangement.
4. Add camera modules individually, then run all three. Measure total 2.8 V current, startup dip, regulator headroom, rail ripple, and regulator temperature under the intended camera mode and wireless activity.
5. Verify each LED string's current and polarity. Scope PWM turn-on peaks, average current versus duty, and off-state extinction; verify output voltage on an open string without reconnecting a charged output to LEDs while enabled.
6. Exercise long camera/QIO transfers, then confirm signal edges and operating margin at intended rates. Tune source resistors or crystal components only if measurements call for it.

## Analysis limits and provenance

Fresh schematic, full PCB, cross-check, native ERC/DRC, BOM, Gerber/drill, EMC, thermal, and available SPICE analyses were run. The generic EMC risk score is not a measured emissions result. The thermal analyzer covers only recognized devices with assumed loads; its 0.151 W estimate is not total board power. SPICE passed one simple subcircuit and skipped 17; it did not validate the switching regulators or optical PWM.

Critical datasheet assertions above were checked manually against exact selected-part PDFs or explicitly named earlier cached manufacturer sheets. Passive catalog checks establish nominal selection, not all operating characteristics. Exact external camera internals, flex mating assemblies, full current budget, component-specific MLCC bias curves, enclosure conditions, and production CAM modifications remain outside the available evidence.

Source SHA256:

- PCB: `291CE85CC8FFEC822F909EFA8D1E6B7FFA8FCFC59FF0A4B6C5C1C006FC5B584E`
- Schematic: `616DD3EBFF7B1DD91300F20A5A67FACA032F59A4C2C45972920F69D2CC6DBD60`
- Project: `EC05E8BE8B5F32F14E621BC90C5A1F9807A364BB4A8657F88F2D691C183B3376`
- Design rules: `5CF85F4C03D7836809A68F3C10981302F8820821DF260AC2655BA037FAC2B741`

`source_hashes_before.json` and `source_hashes_after.json` match. Review-only copies have absolute library-path resolution; the original library tables were unchanged. A deprecated native KiCad API call emitted an assertion warning while measuring vias, was stopped, and was replaced with the required layer-explicit API; no board save was performed by that script.
