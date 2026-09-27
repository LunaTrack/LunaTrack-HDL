# USB, VSYNC and XCLK follow-up — 2026-09-13

The specific remaining return-path items from the preceding review are addressed in the saved PCB. No additional stitching is recommended for these reviewed locations.

## Evidence

- PCB SHA-256: `a31298936a15066acad571a383bf75a1b6abe73670f2d3f1f9593e4071d7ed0c`; live source matched the frozen input.
- Native KiCad 10 zone refill and polygon checks, signal-via distances, and native DRC/schematic parity were used. No source files were edited.
- GND via count increased from 183 to 190.
- Native DRC remains 4 copper-edge-clearance errors and 20 silk/text warnings, with 0 unconnected items and 0 schematic-parity issues. No new clearance issue was reported.

## Targeted checks

| Location | Distance to GND via connecting the relevant reference planes |
| --- | ---: |
| Connector-side USB D+ | 0.816 mm |
| Other USB transitions | 0.806–0.818 mm |
| Previously flagged DVP0 VSYNC at (31.5722, 144.3482) | 0.813 mm |
| DVP1 VSYNC | 0.800 mm |
| DVP0 / DVP1 / DVP2 XCLK | 0.801 / 0.802 / 0.800 mm |

The USB GND via at (35.1282, 153.6192) now intersects the In2.Cu GND fill, addressing the earlier gap between proximity and actual reference-layer connection. USB transition return vias connect In2.Cu and In4.Cu. The checked XCLK F.Cu/B.Cu transitions connect In1.Cu and In4.Cu. DVP0 VSYNC F.Cu/In3.Cu return vias connect In1.Cu and In2.Cu.

No sampled fast-signal reference coverage decreased by more than one percentage point relative to the preceding saved revision. Required local antipads remain; this statistic is not an impedance or compliance score.

Confidence is high for the native geometry/connectivity results. Electrical improvement is an engineering inference, not measured signal integrity. This is a focused follow-up, not a repeat of the whole-board electrical, BOM, thermal or manufacturing review. Earlier unrelated open items remain outside its scope.

Detailed evidence: `targeted_connections.json`, `geometry.json`, `drc.json`, and frozen `inputs/`.
