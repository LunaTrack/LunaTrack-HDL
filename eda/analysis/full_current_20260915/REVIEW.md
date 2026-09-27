# Current PCB fabrication-readiness review

Date: 2026-09-15

This review covers the current `eda/main_pcb.kicad_sch`, `eda/main_pcb.kicad_pcb`, project setup, BOM fields, and isolated analyzer outputs. The source KiCad files were not modified.

## Decision

The design is fully routed and has no unrouted nets in the current PCB file. The corrected layer-reference check shows the SWD reroute is referenced by ground on both outer-layer sections, and the high-speed In3 routes are mostly referenced by the adjacent In2 copper after the power-plane cleanup.

I would approve this for a prototype bare-PCB order after the fab tool accepts the via capability and the known D2 footprint exception. I would not yet call it ready for assembled JLC production solely because the resistor LCSC fields are filled. SMT assembly still needs fiducials, final Gerber/drill/CPL inspection, and confirmation of the edge-component and via capability items below.

## Current design facts

- Board: 80 x 45 mm, six copper layers, 170 footprints, 171 nets.
- Routing: 1547 track segments, 431 vias, 39 zones, 0 unrouted nets.
- Current regulator/LED topology: MT9284BS6 channels U23/U24/U25 with local 4.7 uF input/output capacitors and BSS138K low-side PWM devices Q2/Q3/Q4.
- The current Q2/Q3/Q4 mapping is electrically coherent: gate = PWM, source = MT9284 FB, drain = LED return.
- SWCLK/SWDIO no longer use In3; their F.Cu/B.Cu sections are referenced by In1/In4 ground with measured ground coverage of about 92.7% and 95.6%, respectively.
- The geometry pass found 204 ground vias. Representative In3 high-speed coverage is about 93–97%; remaining gaps are primarily via antipads or intentional mixed-plane regions.

## Release blockers for assembled fabrication

### 1. Add assembly fiducials

The current PCB has no fiducial footprints. The PCB analyzer reports no global fiducials on either populated side. For JLC SMT assembly, add the required global fiducials for each populated side according to the assembly service rules and include them in the final panel/CPL review. This is not relevant to a bare-board-only order.

### 2. Export and inspect the actual manufacturing package

No Gerber/drill output exists in the project yet, so edge cuts, copper-to-edge clearance, solder-mask openings, and drill registration have not been checked on the files that would actually be uploaded. Before ordering, export Gerbers, drill files, BOM, and CPL from the final saved revision, inspect them, and run the JLC online checker.

### 3. Confirm the 0.075 mm annular-ring vias

The board contains approximately 404 vias with 0.45 mm pad and 0.30 mm drill, giving a 0.075 mm annular ring. This is not automatically impossible: JLC describes 0.075 mm annular ring as an advanced capability, while its safer general guidance is larger. The order must use a 6-layer stackup/process that explicitly accepts this geometry. If the order tool rejects it, enlarge the small vias or select the compatible advanced process before release.

### 4. Resolve the four D2 copper-to-edge errors as a documented exception

The copied-board native DRC reports four edge-clearance errors on the reverse-mounted SK6812 D2 footprint. They are the known footprint/cutout exception, not an unrouted connection. Keep this only if the exact JLC/vendor footprint and the intended board-edge cutout are confirmed in the fabrication/assembly checker. “Official library footprint” by itself is not enough evidence; the uploaded Gerber and assembly preview must show the intended result.

### 5. Check large component body clearance at the board edge

The analyzer flags C1/C2/C13 and L1/L2 at about 0.32–0.45 mm from the board edge, plus several less severe component cases. These are courtyard/body-clearance heuristics rather than copper DRC failures. Verify the actual component bodies, solder fillets, and depanelization margin in the 3D/assembly view, especially L1/L2 and the large capacitors.

## BOM state

The active BOM has 45 lines and 132 populated components. Thirty-two groups have LCSC numbers and thirteen groups are still missing them; all thirteen missing groups are resistor values. Therefore, for the user's JLC workflow, assigning valid LCSC numbers to those resistor groups is the remaining BOM sourcing task. The analyzer's `0/45 MPN` result is a traceability warning because the design uses LCSC fields without manufacturer MPN fields; it is not a JLC-upload blocker when the LCSC numbers are valid and the selected parts match the footprints, value, tolerance, and rating.

Before locking the resistor BOM, check each selected resistor's package, power rating, tolerance, voltage rating, and stock status. Do not merge values merely because their resistance is equal if their footprints or ratings differ.

## Electrical and layout findings

- Native connectivity is complete and the current MT9284/BSS138K pin mapping is consistent.
- The cross-layer analyzer still reports plane-gap warnings on clocks, USB, QIO, and I2C. These are heuristic findings; the layer-aware geometry check shows the intended adjacent references and the recent SWD reroute is not an In3 route.
- Low-speed SCCB/UART areas do not have continuous ground under every segment. That is acceptable for their intended speeds, provided the camera flex return and connector grounding remain short and continuous.
- The MT9284 output capacitor topology is now simpler and matches the reviewed 4.7 uF ceramic recommendation. Final acceptance still requires first-power current-limit and PWM waveform checks.
- Thermal estimation is favorable but limited: the heuristic estimated 0.151 W total board dissipation and U1 at about 62.8 °C at 25 °C ambient. This is not an enclosure or airflow qualification.

## Analyzer results and limitations

- KiCad PCB analyzer: fully routed; its 0.075 mm annular-ring warning and fiducial finding are the main manufacturing items.
- Copied-board DRC: four known D2 edge errors, plus library-resolution/text warnings caused by the isolated analysis copy; no unconnected items.
- Copied-schematic ERC: warnings only; imported USB/JLC symbol pin-type and library-link warnings inflate the count. The user-reported native ERC pass remains the authoritative result.
- EMC analyzer: many heuristic risks and false positives for this six-layer stackup; use them as bring-up/pre-compliance checks, not as a prediction that the board will fail.
- SPICE: one simple check passed and 17 subcircuits were skipped; it did not validate the MT9284 control loop or the PWM/off-state behavior.
- No Gerber, drill, or CPL validation was possible because those outputs are not present yet.

## Final gate

After the resistor LCSC groups are assigned, the board is a reasonable prototype candidate, but the order should wait for: (1) fiducials if using SMT assembly, (2) JLC acceptance of the 0.075 mm vias, (3) explicit confirmation of the D2 edge exception, (4) mechanical edge-clearance review for L1/L2 and the large capacitors, and (5) final Gerber/drill/BOM/CPL inspection. Once those gates pass, I would consider it safe to place a prototype manufacturing order. Functional production signoff still requires hardware bring-up measurements for the MT9284 rails, PWM extinction, USB/camera operation, and temperatures.
