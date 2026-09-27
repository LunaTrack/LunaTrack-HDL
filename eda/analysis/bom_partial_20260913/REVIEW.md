# Partial schematic/BOM review

**Follow-up:** [Refined capacitor conclusion and user assembly intent](CAPACITOR_FOLLOWUP.md) supersede the effective-capacitance wording and open exclusion question below.

Reviewed September 13–14, 2026 (Asia/Seoul). Scope: saved schematic, symbol properties,
selected purchasing identities, and assigned library footprint definitions only.
The user explicitly excludes the PCB: it has not yet been updated for new footprints.
Earlier PCB/parity artifacts in this directory are outside this report's conclusions.
No KiCad source, board.ve, or FPGA build was changed.

Schematic SHA-256: `e597fe1b7d868d65f003d9042c17e2337fee518ef5529a32980ce574dcb2509b`.
The analysis snapshot and live schematic matched at completion.

## Result and evidence limits

All 27 unique selected LCSC codes resolve through the official LCSC product API.
There are 170 schematic references, 81 with an LCSC field; 80 selected references
are included and not DNP. Of 129 included, non-DNP references, 49 lack LCSC codes;
that includes TP20, which is a bare test pad rather than a purchased component.
LCSC-only purchasing identifiers are accepted for this user's tested CSV workflow.
The analyzer's zero-MPN coverage errors are not evidence that the LCSC selections
are missing or invalid. See `lcsc_official_lookup.json` and `SELECTED_PARTS.md`.

Native ERC in the live project/library context: **0 errors, 134 warnings**
(133 pin-type warnings and one 0.0127 mm dangling wire endpoint). See
`erc_live_context.json`. The snapshot-only ERC's extra 20 library warnings are
an analysis-environment difference, not 20 new electrical faults.

This review found no selected capacitor nominal-value/package mismatch and no
pin mismatch in the checked U2/U4/U19 substitutions. It does not certify every
connector land pattern, all operating corners, or hardware performance.

## Actionable findings

### 1. Qualify C35/C39/C44 effective capacitance before committing to one per output

**Confidence: catalog-backed selection; electrical qualification still open.**
These are now one 22 uF capacitor per boost output, not the previous two-capacitor
pairs. Each selects C22367832, Chinocera HGC0805R5226M350NSLJ, 35 V X5R ±20%, 0805.
The schematic footprints match 0805. C6/C7/C8 use the same selection on +3V3.

35 V provides more voltage margin than a 25 V part against the LN2115's stated
25 V OVP ceiling. It does not establish the effective capacitance. The existing
LN2115 review requires >10 uF output capacitance; check this at the expected
normal string voltages (roughly 6–7 V for eyes and 9–10 V for the face), including
tolerance, DC bias, temperature and aging. A 22 uF ±20% part starts at 17.6 uF
at the low tolerance limit before those additional reductions.

No usable exact-part DC-bias curve was obtained. Do not label this part failed,
but do not claim that one is verified sufficient solely because it is rated 35 V.
Obtain the manufacturer's curve or measure capacitance under bias. A part with
published bias data can close this without automatically requiring two capacitors.
Larger capacitance alone does not prove the combined CE/NMOS PWM transient response.

Sources: [selected part](https://jlcpcb.com/partdetail/Chinocera-HGC0805R5226M350NSLJ/C22367832),
[LN2115 data](https://wmsc.lcsc.com/wmsc/upload/file/pdf/v2/lcsc/2204251600_NATLINEAR-LN2115B025MR-G_C3007994.pdf).

### 2. L1 assigned land pattern differs from the selected ZE recommendation

**Confidence: datasheet and library geometry backed; not a proven solderability failure.**
L1 selects ZE ZNR6045ST6R8M / C42429262 but assigns
`Inductor_SMD:L_Bourns_SRN6045TA`. ZE's recommended pads are 1.7 × 5.7 mm with a
2.8 mm inner gap (pad centres ±2.25 mm on the separation axis). The assigned
Bourns definition has 2.35 × 5.1 mm pads with a 1.8 mm inner gap, centres ±2.075 mm.
They overlap the terminals, so the difference alone does not prove it cannot solder.
Since the PCB is about to be reworked, prefer a project footprint following ZE's
land pattern rather than treating the Bourns name as exact qualification.
No current PCB pad placement or routing was checked for this finding.

Source: `sources/L1_ZE.pdf`, page 3;
[ZE specification](https://atta.szlcsc.com/upload/public/pdf/source/20250318/B944D1378701D58243307FC1B4AC68B4.pdf).

### 3. Confirm the intended assembly exclusions

**Confidence: deterministic schematic properties.**
Q1–Q4, SW2–SW4, U5 and U6 are explicitly excluded from BOM, even though they
are not DNP. An exporter that honors this setting will omit them. Keep that
setting if they are on-hand/manual-assembly parts; clear it if the assembler
must fit them. U6 having an LCSC code does not override the exclusion.
Solder jumpers and most test pads are also excluded appropriately.
TP20 alone remains included as a bare test pad; exclude it to avoid a spurious row.

### 4. Pending selections and minor cleanup

**Confidence: deterministic schematic properties.**
The user intentionally has not selected resistors and electrolytics. C13/C30 are
47 uF with `CP_Elec_4x5.7` footprints on the low-voltage logic supplies. Select
actual can dimensions, voltage, ESR, ripple-current and lifetime together.
U1 TPS54302 also has no LCSC code, so it is an additional pending assembly item.
C33/C34 are explicitly DNP USB tuning capacitors and need no purchasing selection
while kept DNP.

Trim trailing spaces from the LCSC fields on C6/C7/C8/C10/C35/C39/C44/L2/L3/L4.
This is export hygiene, not a demonstrated rejection by the user's importer.
For the pending sense resistors, retain the intended precision: R21=12.5 ohm,
R27/R39=25 ohm. Nominal dissipation is only 5 mW / 2.5 mW at the stated currents,
so precision and exact resistance matter more than increasing resistor size.

## Verified selected groups

- C1/C2/C53: 10 uF 25 V X5R ±10%, 0805, Chinocera C19103847.
- C10: 4.7 uF 25 V X5R ±10%, 0603, TDK C76615.
- 1 uF group: 25 V X7R ±10%, 0603, Kyocera AVX C597116.
- 100 nF group: 25 V X7R ±10%, 0603, CCTC C7501158.
- C5: 47 pF 25 V C0G ±5%, 0402, Kyocera AVX C2177170.
- C18/C32: 12 pF 25 V NP0 ±2%, 0402, Walsin C458856. Appropriate dielectric
  for the crystal network. Two 12 pF capacitors contribute 6 pF series load;
  the 9 pF crystal target still depends on about 3 pF effective stray capacitance.
- D1 C5249614 resolves to ElecSuper SMF5.0A, SOD-123F, matching the newly assigned
  package family. D3–D5 C2843519 resolve to Jingdao PS14 **SOD-123HE** and now use
  `JLCImport:PS14`; do not substitute a generic SOD-123 solely by its similar name.
- U2 C2687116 is **UMW**, not ST. Its manufacturer diagram matches the schematic:
  pins 1/6 D− path, 3/4 D+ path, 2 GND, 5 VBUS_RAW. Package is SOT23-6.
- U4 C49246866 is **Lingxingic** SN74AHCT1G125DC(LX). Its listed SOT353 ordering
  option and manufacturer pin table match: 1 /OE, 2 A, 3 GND, 4 Y, 5 VCC.
  The AHCT version specifies VIH=2.0 V minimum with a 4.5–5.5 V supply, supporting
  the intended 3.3 V input translation. Do not substitute the AHC version.
- U19 C42420613 is **UMW** TCA9546APWR. Its TSSOP-16 pin map matches the symbol
  and netlist, including reset pin 3, address pin 13, and SCL/SDA pins 14/15.
- J1 C42163133 is a 2×5, 2.54 mm, vertical SMD female socket, consistent with
  the intended connector type. Exact terminal geometry remains to be checked
  against the manufacturer drawing before footprint release.
- FB1 C55521839 is **MetalLions** BLM31PG-121T65, not a Murata part. Its resolved
  identity must be retained when checking impedance/current data.

Primary manufacturer PDFs for U2, U4, U19 and L1 are cached in `sources/`, with
text extractions and inspected pin/dimension images. Other selected codes have
catalog identity checks; that is not equivalent to full datasheet qualification.
The initial jlcsearch and newer datasheet-CDN attempts returned HTTP 403; the
official product API succeeded and alternate primary PDF links were used where available.

## Next steps within the user's sequence

1. Close the three boost-output capacitor bias-data question and finalize L1's assigned footprint.
2. Finish pending purchasing selections and intentional manual-assembly exclusions.
3. Rework the PCB for the final footprints, then request the separate PCB/layout review.
4. Generate final assembly files only after that later review. This schematic/BOM pass
   provides no new PCB, return-path, clearance or fabrication conclusion.
