# LN2115 electrolytic-output and layout delta review — 2026-09-14

## Verdict

The 47 uF electrolytic plus 1 uF ceramic topology is plausible for the low-current
LED outputs, and removes the large-MLCC DC-bias uncertainty for bulk storage.
It is not automatically qualified merely because the combination is common.
**Fix the three reversed electrolytics and the new QIO reference-plane crossing
before ordering or powering this revision.** Exact Honor-part ESR/ripple and
LN2115 loop/PWM behavior remain verification limits, not demonstrated failures.

Reviewed source hashes, matching live files at completion:

- Schematic: `446ebe834ea31e44c9bd25ab08dc189f130d8fa4918b40c9f853cd2dcc8e01c4`
- PCB: `01c9363358df7b0d2e501206b6cd8a75bdc0d3bb5a375638ec48082a08b42292`

This request reopens PCB review for the user's completed footprint/routing changes.
Earlier schematic-only restriction described the preceding work stage. Review
scope is the changed BOM/output circuits and routing delta, not complete fabrication
approval. No schematic, PCB, board.ve or FPGA build was modified.

## Required fixes

### P1: C37/C41/C47 polarity is reversed

**Confidence: deterministic; native netlist, schematic symbol and PCB pad definitions.**

| Capacitor | Channel | Current pad 1 (+) | Current pad 2 (−) | Required |
|---|---|---|---|---|
| C37 | Eye 1 | GND | LED_E1_VDD | 1 to LED rail, 2 to GND |
| C41 | Eye 0 | GND | LED_E0_VDD | 1 to LED rail, 2 to GND |
| C47 | Face | GND | LED_F_VDD | 1 to LED rail, 2 to GND |

They use `Device:C_Polarized_Small` and `Capacitor_SMD:CP_Elec_6.3x5.4`.
The symbol's plus mark is on pin 1; the footprint plus mark is beside pad 1.
The PCB agrees with the reversed schematic, which explains why parity and DRC
pass. Reverse voltage is not allowed for this ordinary polarized electrolytic.
Correct the schematic connections, update the board, and ensure physical positive
terminals land on the positive rails. Merely rotating an already net-assigned
footprint without fixing the schematic does not solve the electrical assignment.
C13/C30 have pad 1 on their positive logic rails and pad 2 on GND.

Evidence: `netlist.xml`, `schematic.json`, `native_details.json`, standard KiCad
symbol/library definitions, and Honor family specification's polarity marking and
no-reverse-voltage guidance. Native pad locations:
C37.1 (78.79,146.14), C41.1 (45.09,125.10), C47.1 (27.17,139.34) mm, all B.Cu.

### P2: LED_E1_VDD cuts the QIO ground reference

**Confidence: raw geometry after native refill; electrical impact is an engineering risk assessment.**

A new 0.3048 mm LED_E1_VDD trace on In2.Cu runs from
(93.1602,149.2574) to (81.2726,149.2574), then diagonally to C37's rail via
(78.79,151.74). Its clearance removes In2.Cu ground underneath In3.Cu QIO
SCK, IO0 and CSN. The CSN route partly follows the resulting slot.

Representative affected locations: SCK near (86.2,149.1), IO0 near
(82.6,149.3), CSN near (81.3,149.3) mm. See
 local `qio_crossing.png`, `qio_underlying_tracks.json` and `geometry.json` from the analysis archive.

Reroute this LED power connection away from the QIO reference corridor, preferably
using an outer-layer path if available. Restore continuous In2.Cu GND below the
QIO traces and refill. It is more direct to repair this power crossing than add
random ground vias around the slot or reroute the whole QIO bundle. Do not route
it instead through the otherwise useful opposite GND reference layer without checking.

Sampled In3 trace-center ground coverage versus the final prior return-path review:

| Net | Prior | Current | Current non-ground sample length |
|---|---:|---:|---:|
| QIO SCK | 94.4% | 91.1% | 3.460 mm |
| QIO IO0 | 93.1% | 90.3% | 3.139 mm |
| QIO CSN | 94.4% | 86.5% | 4.931 mm |

These percentages include normal via antipads and are not signal-quality scores.
The actionable evidence is the new interior slot, not a requirement for 100%.
DVP0 and USB In3 reference coverage matches the prior check. Several QIO, USB and
DVP1.XCLK segments changed; no new native clearance or connectivity errors were
found. This does not requalify every high-speed transition or impedance dimension.

## Capacitor network assessment

Selected output bulk: **Honor RVT1V470M0605 / C3344**, 47 uF ±20%, 35 V,
6.3 mm diameter × 5.4 mm height, catalog life 2000 h at 105 C.
Selected bypass: **AIDE 0603X7R105K350NT / C49326607**, 1 uF ±10%, 35 V X7R, 0603.
Part identity/ratings were obtained from the official LCSC product API, saved in
`selected_lookup.json` and the per-part raw files.

After polarity correction, each bulk capacitor has a nominal low-tolerance value
of 37.6 uF, with no Class-II MLCC-style DC-bias collapse. This is materially more
bulk-capacitance margin than the previous 22 uF MLCC choice. It still has
frequency/temperature-dependent impedance, finite ripple capability and aging.

LN2115's available manufacturer sheet specifies about 10 uF or greater output
capacitance and placement near the IC. It does not expressly prohibit electrolytics
or specify a validated ESR window for this mixed network. The previous corrected
interpretation remains: do not invent a guaranteed 10 uF post-derating stability
boundary from its nominal application text.

Honor's downloaded RVT family specification (manufacturer-authored, hosted by a
distributor) gives tan(delta) <=0.16 at 120 Hz/20 C for 35 V parts. For nominal
47 uF this corresponds to about 4.5 ohms ESR **at that test frequency**. This is
not its ESR at 100 kHz or 1.5 MHz. The selected C3344 catalog leaves ESR and ripple
current blank, and the acquired family approval contains specific electrical
rows for other sizes/values rather than this exact item. Do not borrow the
50–54 mA rating of other manufacturers with the same RVT part-number pattern.
Exact selected-part ripple-current and high-frequency impedance remain open.

The 1 uF ceramic provides the low-impedance path for switching-edge current;
47 uF plus 1 uF cannot be modeled as an ideal 48 uF at all frequencies. The
capacitors' locations matter as well. C35/C39/C44 rail pads are approximately
2.1/2.0/2.4 mm straight-line distance from their respective Schottky cathode pads,
on the same board side. This supports local HF bypass placement, but is not the
total loop length. C37 bulk is remote from U16 (roughly 30 mm), so it acts as remote
bulk rather than replacing a large local ceramic at the converter.

For scale, 20 mA supplied by 37.6 uF alone causes about 26.6 mV ideal capacitive
droop in 50 us, before ESR and wiring effects; 10 mA causes about 13.3 mV.
These are charge-balance examples, not simulated LN2115 response times.
The new bulk does not inherently defeat PWM full-off: the series NMOS interrupts
the LED path while the capacitor remains charged. Startup energy and charging
time increase relative to one 22 uF capacitor. The actual combined CE/reference
modulation and series NMOS switching must still be checked for current overshoot,
oscillation and duty linearity on hardware. No validated LN2115 control model was found.

Practical conclusion: retaining this architecture is reasonable after the two
layout/electrical fixes. It is not necessary to revert to all-ceramic just because
the TPS54302 reference design uses ceramics. Nor is 'bulk plus bypass is textbook'
sufficient to claim guaranteed loop stability or ripple life.

## Other BOM updates

- C6/C7/C8: Samwha CS3216X5R226M160NRI / C5177178, 22 uF/16 V X5R in 1206.
  They remain on the 3.3 V TPS54302 output. Nominal value/package/voltage are consistent;
  no exact-part bias/loop-stability guarantee is claimed.
- C13/C30: ChengTao RVT1C470M0605ZY / C46527511, 47 uF/16 V ±20%, 6.3×5.4 mm,
  catalog 55 mA at 120 Hz and 2000 h at 105 C. These are 16 V, not 35 V, which is
  appropriate for their low-voltage logic rails. Their polarity is correct.
- U1 now resolves to TI TPS54302DDCR / C311983. The previously missing purchasing
  assignment is closed. Existing intentional exclusions remain intentional.
- Catalog package agreement does not establish every manufacturer's exact land
  pattern. L1's previously deferred land-pattern decision is not reopened as a new defect.

## Verification and limitations

Run: native ERC and DRC with parity, schematic analyzer, full PCB analyzer,
cross-analysis, EMC, thermal, generic SPICE, prior-source routing comparison,
native filled-polygon reference checks, netlist/symbol/pad polarity checks, exact
changed-code product lookup, manual manufacturer-PDF review.

- ERC: 0 errors, 134 warnings (133 pin-type warnings and tiny endpoint warning).
- DRC: four established D2 reverse-mount cutout clearances, 21 silk/text warnings;
  zero unconnected items, zero schematic parity items. No new track clearances.
- Generic SPICE: 18 candidates, 1 pass, 17 skips. This does not validate LN2115.
- EMC: 69 heuristic findings. False positives include treating IR LEDs as ICs
  needing decouplers and declaring all configured copper layers adjacent signal
  layers. Generic scores are not signoff; native geometry supports the QIO finding.
- Thermal: only one component assessed. This does not establish capacitor ripple
  heating/lifetime or full-board thermal performance.
- No new Gerber/CPL review or full lifecycle audit: this is a source-change review,
  not release of manufacturing exports. Exact Honor ripple/ESR, detailed return
  loop impedance, converter stability and PWM waveforms remain unqualified.

Sources: [Honor C3344 catalog](https://www.lcsc.com/product-detail/C3344.html),
[Honor RVT manufacturer specification](https://xonstorage.z8.web.core.windows.net/pdf/honor_rvt1e470m0505_xonjuly20_20_link.pdf),
[Samwha C5177178 catalog](https://lcsc.com/product-detail/Multilayer-Ceramic-Capacitors-MLCC-SMD-SMT_Samwha-Capacitor-CS3216X5R226M160NRI_C5177178.html).
LN2115 manufacturer PDF remains cached in `../full_review_20260912/sources/`.
