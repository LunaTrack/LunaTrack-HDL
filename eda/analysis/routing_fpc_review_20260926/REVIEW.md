# DVP2 routing delta and FPC receiver review — 2026-09-26

## Verdict and scope

**Main board: the new routing is acceptable for prototype fabrication on the reviewed snapshot.** No new definite net-assignment error or long high-speed reference-plane crossing was found. DVP2 PCLK now has three signal vias, but each has a connected ground-return via about 0.81 mm away. The remaining main-board native DRC errors are the four previously reviewed SK6812 cutout exceptions; their disposition was not reopened.

**Receiver: electrically coherent, with one targeted routing improvement recommended before ordering.** Move the long D1 bottom-edge segment inward so it lies over In2.Cu GND. Its present 4.49 mm gap is a reference-path concern, not a copper-clearance fabrication failure or proof that the camera will fail. The existing receiver Gerbers are also stale and must be regenerated.

The selected connector combination is consistent with conventional B-type FFC (opposite-face end contacts). It requires main pin `n` to receiver pin `11-n` on both cables. All 40 mapped contacts across DVP0 and DVP1 match under that mapping. This is a drawing/geometry-based conclusion, not a continuity measurement of the purchased cables.

This is a focused delta review of main-board routing and a new receiver-board review. Previously checked main-board regulator, LED, crystal, USB impedance, component sourcing, and availability decisions were not repeated. Their September 20 review remains the baseline for unchanged circuitry; this document supersedes its routing counts, DVP2 connector map, and routing snapshot. Backorders remain excluded by user instruction.

No source PCB, schematic, project, design-rule, library, Gerber, or FPGA file was edited. Native zone refill was in memory or on isolated review copies only. All eight principal source hashes match before/after this review.

## Findings requiring attention

| ID | Severity / confidence | Finding and action | Evidence |
|---|---|---|---|
 | FPC-R01 | Warning; deterministic geometry, impact inferred | `/D1` on B.Cu follows the bottom edge for 4.487648 mm outside the filled In2 GND plane. Move this segment inward, preferably about 0.3–0.5 mm if surrounding clearance permits. | `fpc/routing_geometry.json`; local `fpc/D1_reference_gap.png`; native refill |
| FPC-M01 | Release correction; deterministic comparison | Existing `eda/fpc_recv_pcb/gbr/` differs from a fresh export of the saved receiver PCB on all four copper layers and several manufacturing layers. Regenerate all Gerbers/drills together after final edits. | `fpc/gerber_semantic_comparison.json`; review-only `fpc/gerbers_current/` |
| FPC-D01 | Metadata cleanup; native-file verified | Receiver C1 PCB LCSC field still says C7501158 while schematic/BOM selects C380328. C1's nominal value remains 1 uF; the physical package/net mapping matches. Refresh the field to avoid sourcing a 100 nF part from stale PCB metadata. | `fpc/drc.json` schematic parity; `fpc/schematic.json`; receiver `bom.csv` |
| FPC-C01 | Assembly check; drawing-supported inference | Use the intended opposite-face B-type cables and verify main power pin 4 reaches receiver pin 7, and main pin 10 reaches receiver pin 1. These are the required reversed maps. | `CABLE_PINMAP.md`; `cable_mapping.json`; manufacturer connector drawings |

### D1 reference gap details

The problematic straight B.Cu segment runs from **(53.56735, 72.44) to (58.055, 72.44) mm**. It is on `/D1`, between receiver FPC1 pin 8 and R10. Its full 4.487648 mm length has no directly underlying In2 GND in the refilled geometry. The plane ends farther inward than this track because the project uses 0.5 mm general copper-to-edge clearance while the custom track-edge rule permits 0.3 mm.

Moving the track inward preserves the existing plane-edge rule and avoids introducing a new ground-clearance exception. Extending the plane could also improve the reference, but would require deliberate review of that rule. Do not simply add stitching vias along a segment whose reference copper is absent.

Other small red gaps around signal vias in the images mainly arise from the receiver's 0.5 mm zone-to-signal clearance. Those antipads are distinct from this long edge segment. `/D1` currently has 46.27% centerline GND coverage on its 12.68 mm B.Cu portion; most of the concerning loss comes from this bottom-edge run. That percentage is diagnostic geometry, not an SI pass/fail score.

Receiver D1 over In2 GND is shown in local archived `fpc/D1_reference_gap.png`.

## Current source and native checks

| Check | Main board | Receiver |
|---|---|---|
| Physical size, excluding outline stroke | 80 x 45 mm | 20 x 26.12 mm |
| Copper layers | 6 | 4, signal–GND–GND–signal |
| Footprints | 168 | 21 |
| Track segments | 1,603 | 306 |
| Vias / GND vias | 442 / 207 | 49 / 28 |
| Arcs | 0 | 0 |
| Native unrouted connections | 0 | 0 |
| Native schematic-connected pads checked | 593 | 84 |
| Pad/net mismatches or missing expected pads | 0 | 0 |
| Native DRC after in-memory refill | 4 known cutout errors; 21 silk/text warnings | 0 errors; 22 silk warnings |
| Native schematic parity | 0 issues | 5 metadata/attribute warnings |
| Native ERC | Not repeated for unchanged main circuitry | 0 errors; 42 Unspecified pin-pair warnings and 2 dangling-wire warnings |

The two receiver dangling-wire warnings identify wire endpoints at (168.91, 100.33) and (168.91, 105.41) mm. Clean up these dangling schematic segments; the separate native netlist-to-pad check found no missing expected electrical connection. The two connector value mismatches are imported PCB values `~` instead of their schematic MPNs. The other two parity warnings concern TP1/TP2 BOM-exclusion attributes. The schematic CSV is consistent with excluding these testpoints.

The main board now has 82 more segments and 11 more vias than the September 20 snapshot, including five more GND vias. Routing changes were not limited to DVP2: DVP0, SWCLK, several low-speed signals, and nearby supply branches also moved. These changed routes were included in the geometry pass. After normalizing KiCad's slash-name encoding, the only physical pad/net assignment changes are at the corrected DVP2 connector.

## Main board routing assessment

### DVP2 connector and routes

The corrected main FPC1 map agrees with receiver FPC3's camera-side map:

| Pin | Function | Pin | Function |
|---:|---|---:|---|
| 1 | NC | 13 | D7 |
| 2 | NC | 14 | NC |
| 3 | D2 | 15 | NC |
| 4 | D1 | 16 | HSYNC |
| 5 | D3 | 17 | PWDN |
| 6 | D0 | 18 | VSYNC |
| 7 | D4 | 19 | RESET |
| 8 | PCLK | 20 | SCCB SIOC |
| 9 | D5 | 21 | +2V8 |
| 10 | GND | 22 | SCCB SIOD |
| 11 | D6 | 23 | GND |
| 12 | XCLK | 24 | NC |

Pads 25/26 are mounting tabs connected to GND. This is internal PCB/netlist consistency against the project/user-provided module map; it does not independently establish the unknown camera flex's numbered contacts. The manufacturer drawing supports the selected 0.5 mm/24-contact connector geometry.

Main DVP2 PCLK is **20.81 mm**, compared with 21.04 mm previously. It now changes F/B layers three times rather than once. The nearest GND via distances are **0.8028, 0.8089, and 0.8089 mm**; all those return vias lie in the filled In1 and In4 GND planes. XCLK is 4.56 mm and its single transition has a return via at 0.82 mm.

DVP2 data routes are 14.38–29.65 mm, each 0.2 mm wide with one signal via. Their long F.Cu sections have 95.7–97.6% centerline ground coverage. The F.Cu PCLK figure is lower, 89.18%, because of its extra via antipads; native inspection found no new long split crossing. These are short board routes, so no new length-matching serpentine is recommended solely from their length spread. Complete timing still includes the camera flex and camera output timing, and cannot be certified from these PCB lengths alone.

DVP2 D1's transition has a GND via 1.43 mm away, farther than the roughly 0.8 mm achieved on most other DVP2 transitions. It is an optional improvement if easily accessible, not a new fabrication blocker or a reason to redo the bus.

### Other changed routing

- DVP0 In3 data/PCLK remain referenced by In2 GND. Data centerline coverage is about 96.4–97.6%; PCLK 96.5%. No new crossing of the old power splits was found.
- DVP1's long F.Cu data routes remain about 98.3–98.7% covered by In1 GND, and its long F.Cu XCLK about 99.2%.
- SWCLK/SWDIO remain on F.Cu/B.Cu, checked against In1/In4 GND. SWCLK total routed copper increased from 72.86 to 106.96 mm. This includes its multiple branches, not a single endpoint-to-endpoint length. Keep the already intended conservative SWD rate for bring-up; no In3 power-plane crossing was reintroduced.
- USB and QIO route geometries are unchanged in the native track comparison. Their current reference checks still find their long sections over GND. USB impedance was not recalculated in this routing delta review.
- SCCB's previously accepted low-speed In3 portions still lack a GND reference in places. They were not silently counted as high-speed failures or newly introduced problems.

### Sampling method and limits

The native script resolves the actual layer IDs, refills zones in memory, and samples straight traces every 0.05 mm. It checks **F.Cu → In1.Cu, B.Cu → In4.Cu, In3.Cu → In2.Cu** on the main board. The receiver checks F.Cu → In1.Cu and B.Cu → In2.Cu. A +/-0.3 mm lateral corridor is also recorded.

The maximum-gap statistic is per individual track segment, not a graph-merged whole-net gap. Centerline percentages include via antipads and do not prove impedance, crosstalk, or EMC performance. Native plots and the long gaps were inspected visually before deciding severity. `clock_return_connections.json` additionally confirms that the closest clock-return vias actually touch the filled reference planes, rather than being merely nearby coordinates.

## Receiver connections, termination, and power

### Two 10-pin cables

Main U17/U18 (camera data) pair with receiver FPC1; main U21/U22 (control/power/IR) pair with receiver FPC2. **Both require reversal, `n → 11-n`.** The receiver is reusable for DVP0 or DVP1.

| Main pin | Data-cable signal | Receiver FPC1 pin | Control-cable signal | Receiver FPC2 pin |
|---:|---|---:|---|---:|
| 1 | HSYNC | 10 | GND | 10 |
| 2 | D0 | 9 | XCLK | 9 |
| 3 | D1 | 8 | GND | 8 |
| 4 | D2 | 7 | +2V8 | 7 |
| 5 | D3 | 6 | SCCB SIOD | 6 |
| 6 | D4 | 5 | SCCB SIOC | 5 |
| 7 | D5 | 4 | VSYNC | 4 |
| 8 | D6 | 3 | GND | 3 |
| 9 | D7 | 2 | LED VDD | 2 |
| 10 | PCLK | 1 | LED VSS | 1 |

The main connectors are **05B20L10P, bottom contact**. The receiver uses **HB-FPC-05LBSJ-H2010P, top contact**. The latter's manufacturer drawing explicitly describes an upper terminal; its 10-contact 4.5 mm pad span and 1.8 mm recommended solder-pad length agree with the native footprint. Contact pitch is 0.5 mm and cable thickness 0.3 mm at both ends.

Comparing contact faces, insertion directions, and mounted pad numbering gives the required reversal with conventional opposite-face B-type cable. Changing PCB-side mounting or rotating the assembly does not change the electrical requirement. Before applying power, establish continuity for the supply and edge contacts on the real assembly. An A/B listing label is less authoritative than continuity.

Sources: [receiver manufacturer drawing via LCSC](https://www.lcsc.com/datasheet/C18198221.pdf), local `sources/HB-FPC.pdf` p. 1; main manufacturer drawing cached at `../full_review_20260912/sources/DVP0_CONN0.pdf` p. 1; live selected-part pages [main connector](https://www.lcsc.com/product-detail/C5362168.html) and [receiver connector](https://www.lcsc.com/product-detail/C18198221.html). Exact complete tables are in `CABLE_PINMAP.md` and `cable_mapping.json`.

### Series resistors and routing

All 11 camera-to-host outputs (D0–D7, PCLK, HSYNC, VSYNC) have 33 Ohm series resistors. The clock/data resistors are on the receiver, which is the appropriate end for damping camera-driven outputs. XCLK runs toward the camera and retains the main board's existing driver-side series resistor; no additional receiver resistor is required purely for symmetry.

PCLK uses R6. The receiver route from the camera connector to R6 is 7.06 mm, then another 9.16 mm to the 10-pin cable connector. A closer source resistor is generally preferable, but this short adapter route does not demonstrate a fault. D2/D3 have somewhat longer camera-to-resistor sections, 13.20/12.03 mm. Repositioning their resistors is optional if the layout is being adjusted; no broad resistor-bank reroute is required from the evidence.

Receiver data path copper totals are 11.45–27.31 mm across both sides of their series resistors. PCLK totals 16.22 mm. These exclude resistor bodies, connector internals, cables, and module flex. No blanket length-matching requirement is inferred from this spread. Tune resistor values using measured signal edges if needed.

Receiver XCLK's layer transition has a connected GND via 0.8006 mm away, and the camera-side PCLK transition has one at 0.8000 mm. Both nearby ground vias connect to In1 and In2 GND. There are 28 GND vias linking the board's GND copper. The long clock sections have good references; remaining local antipads do not call for another indiscriminate stitching-via pass.

### Power, reset, and IR endpoints

- Receiver FPC2 pin 7 supplies +2V8 to camera FPC3 pin 21; C1=1 uF and C2=100 nF are across that rail and GND. Their positive pads are about 5.44/4.23 mm from the camera supply pad. No capacitor or resistor was found accidentally in series with the supply.
- The +2V8 tracks are 0.254 mm wide, with one supply via and 33.21 mm total branched copper. A conservative all-series estimate at 35 um copper is about 64 mOhm; at 100 mA that is roughly 6.4 mV. Actual source-to-camera resistance is lower than the all-branches sum. This is a trace-resistance plausibility check, not a measurement or a new validation of the main regulator's load budget.
- R12=5.1 kOhm pulls RESET high; C3=100 nF gives nominal RC time constant 0.51 ms. R13=5.1 kOhm holds PWDN low. These controls are locally biased rather than left floating.
- Camera GND contacts 10/23 and mounting tabs 25/26 connect to GND. The module's NC DVDD/DOVDD contacts remain NC according to the user's single-2.8-V module intent.
- LED VDD/VSS go separately to TP1/TP2. **LED VSS is the driver-controlled return, not GND.** No unintended short to camera ground was found.
- No receiver via center lies in an SMD solder pad in the native check. Main-board via-in-pad manufacturing needs retain their prior disposition; the receiver does not acquire that requirement from this check.

## Fabrication-output delta

Receiver existing Gerber files date from September 25 around 22:48; the saved PCB is later. The substantive comparison, rather than timestamp alone, finds:

| Layer | Existing vs fresh refilled geometry |
|---|---|
| F.Cu | Different: 83 removed / 95 added primitives |
| In1.Cu | Different: 30 removed / 29 added |
| In2.Cu | Different: 30 removed / 29 added |
| B.Cu | Different: 170 removed / 195 added |
| B.Mask / B.Paste | Different: 32 removed / 32 added each |
| F.Mask / F.Paste | Matching |
| Front/back silk | Different |
| Edge.Cuts | Matching |

The comparison ignores plot ordering and aperture IDs. No unsupported Gerber commands were reported for these plots. This is a focused KiCad Gerber comparison, not a universal CAM validator. Manufacturing changes are large enough that the old files should not be treated as the reviewed board, even if they passed DFM.

After final edits: refill, save, run DRC, export all receiver Gerbers and drills together, rebuild the order archive, and inspect the CAM preview. The user's reported JLC DFM pass and near-0.15-mm spacing warnings were accepted as fabrication-context information; this review did not re-upload designs or independently reproduce that DFM service.

## False positives and review limits

- Generic cross-analysis flags high-speed main nets as crossing various power planes without reliably choosing the nearest physical reference. The native correct-adjacency check and filled-copper views were used instead. A power plane elsewhere in the stack is not automatically the signal's return plane.
- EMC `SU-001` calls adjacent copper layers signal layers even when they are the solid GND layers. Receiver In1/In2 are actually GND; those warnings are not grounds for changing its stackup.
- EMC counts multiple ground domains from layer zones; native clock-return checks show interconnection by through GND vias. Its raw scores are not measured EMC outcomes.
- Clock-on-outer-layer and near-connector findings are inherent to the user-selected signal–GND–GND–signal receiver. Referenced outer routing is appropriate here.
- The Gerber analyzer's F-paste/copper-flash ratio includes vias and unrelated copper flashes; it is not proof of missing component paste. Native footprint inspection and selected layers were checked separately.
- Missing MPN-field/datasheet-cache findings from the generic analyzers do not establish a physical routing fault. Main selected-part electrical verification was deliberately retained from the prior review. Receiver connector drawings were manually checked; its passive nominal values and wiring were checked natively. The purchased camera module/cable assembly has not been measured.

Fresh schematic, full/proximity PCB, cross-domain, and EMC analyzers ran for both boards. Native netlist/DRC with parity and in-memory refill ran for both; native ERC, thermal, and Gerber analyzers additionally ran for the new receiver. Thermal found no applicable active heat sources. No ngspice/LTspice/Xyce executable was found on PATH; no transmission-line or SPICE simulation is claimed. Passive reset RC was calculated directly. Main thermal, main ERC, main Gerber release comparison, stock/lifecycle audit, regulator/LED revalidation, and material-specific impedance calculations were not repeated because they are outside this requested routing delta.

Evidence files include `main/routing_geometry.json`, `fpc/routing_geometry.json`, both native `drc.json` reports, `clock_return_connections.json`, `cable_mapping.json`, `fpc/gerber_semantic_comparison.json`, and the reference/inspection PNGs. `source_hashes_before.json` and `source_hashes_after.json` match for all eight PCB/schematic/project/design-rule inputs. Main FPGA mapping/logic was neither changed nor rebuilt.
