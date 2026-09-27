# PCB Component and Signal Decisions

**Last updated:** 2026-09-14 (Asia/Seoul)  
**Scope:** schematic, component and routed-PCB decisions from the September 12–13 review. They are the current
baseline for the production-intent board, but not an authorization to release
the BOM or fabrication files before the gates in `PREORDER_REVIEW.md` pass.

Read this with `MAIN_PCB_DESIGN_BRIEF.md`, `DESIGN_INPUTS.md`, and the live
`eda/main_pcb.kicad_sch`. If a later schematic change conflicts with this
record, update this file in the same change; do not silently retain two
different hardware stories.

## Latest electrolytic-output revision — 2026-09-14

The [corrected PCB / C3344 assessment](../eda/analysis/electrolytic_fixed_20260914/REVIEW.md)
supersedes the faulty snapshot in the preceding
[electrolytic/layout delta review](../eda/analysis/electrolytic_review_20260914/REVIEW.md).
Outputs use C37/C41/C47 47 uF/35 V Honor C3344 plus C35/C39/C44 1 uF/35 V
AIDE C49326607. **All three bulk polarities are now correct** in native schematic
and PCB: pad 1 to the positive LED rail, pad 2 to GND. Updated annotations:
C37 face, C41 eye 0, C47 eye 1. The old report's C37/C47 channel mapping is historical.

The LED_E1_VDD routing no longer cuts the QIO reference corridor. QIO SCK/IO0/CSN
sampled GND coverage is restored to 94.5/93.3/94.4%, with remaining gaps around
via antipads. DVP0/USB coverage is unchanged. There are 199 GND vias. Native DRC
has the 4 known D2 cutout errors and 21 silk warnings, with zero unconnected/parity
items. Native ERC has zero errors and the recorded 134 warnings.

C6-C8 now select Samwha 22 uF/16 V X5R 1206; C13/C30 select ChengTao 47 uF/16 V
6.3x5.4 mm. U1 now selects TI TPS54302DDCR/C311983, closing its sourcing gap.
Recommendation: retain C3344 + local 1 uF for the 10 mA eye / 20 mA face prototype.
Voltage and bulk-capacitance margins are comfortable; no demonstrated rating
failure requires substitution. Exact Honor ripple/ESR data and mixed-network
LN2115 PWM/loop validation remain open. C47 is still about 30 mm from U16;
keep local C44 and prioritize eye-1 transient measurements. Generic SPICE is
not an LN2115 loop validation. Main KiCad project/library files were strictly
read-only; protected-file hashes and scoped verification are in the linked report.

## Capacitor follow-up and assembly intent — 2026-09-14

Read the [capacitor follow-up](../eda/analysis/bom_partial_20260913/CAPACITOR_FOLLOWUP.md)
for the refined conclusion. One 22 uF/35 V/0805 per output is a reasonable nominal
choice; two are not established as mandatory. The manufacturer HGC generic bias
curve suggests less margin on the face output, but is not exact-part data.
**Correction:** LN2115 does not explicitly specify a guaranteed post-derating
10 uF effective-capacitance boundary; that is a conservative review target.
The combined CE/NMOS PWM behavior still needs measurement.

User confirms Q1-Q4, SW2-SW4, U5/U6 exclusions are intentional, acknowledges TP20,
and defers L1 footprint review. User reports U1 purchasing assignment completed,
but the saved-source exports at follow-up still had no U1 LCSC field; verify the
next save. No PCB review or source modification was performed.

## Latest partial BOM review — 2026-09-14

The [schematic/BOM review](../eda/analysis/bom_partial_20260913/REVIEW.md) and
[selected identities](../eda/analysis/bom_partial_20260913/SELECTED_PARTS.md)
supersede the older capacitor population and unselected-MLCC statements below.
C35/C39/C44 now each select **one 22 uF 35 V X5R 0805**, Chinocera C22367832.
C37/C41/C47 are removed from the schematic. Effective capacitance under bias is
still unqualified; one nominal 22 uF is not automatically proven >10 uF in operation.
C6/C7/C8 use the same part; C1/C2/C53 use 10 uF 25 V X5R 0805.
All 27 selected LCSC codes resolve. LCSC-only fields are sufficient for the user's
verified CSV workflow; do not require separate MPN fields merely to satisfy an analyzer.

The user explicitly requests **schematic and BOM only** at this stage. The PCB is
intentionally not updated and requires rework for the changed footprints. Do not
carry the preliminary parity/DRC artifacts in that analysis folder into this review.
Native schematic ERC in live library context: 0 errors, 134 warnings.
Reviewed schematic SHA-256: `e597fe1b7d868d65f003d9042c17e2337fee518ef5529a32980ce574dcb2509b`.

L1 still assigns the Bourns SRN6045TA library footprint; its pads differ from ZE's
recommended 1.7 x 5.7 mm pads / 2.8 mm inner gap. This is not a demonstrated failure,
but prefer a ZE-specific footprint before PCB rework. Q1-Q4, SW2-SW4, U5/U6 are
excluded from BOM: retain only for intentional manual assembly. TP20 is a bare test
pad still included in BOM. U1 and the remaining resistors/electrolytics await selection.
U2/U19 resolve to UMW and U4 to Lingxingic; their checked pin maps match. Exact
connector land patterns and complete operating-corner qualification remain open.
No schematic, PCB, board.ve or FPGA build was changed by this review.

## Latest GPIO28/SDA correction — 2026-09-13

The [GPIO28/SDA review](../eda/analysis/boot_sda_review_20260913/REVIEW.md)
closes the prior wrong-pin boot-button finding: SW4/R46 now connect GPIO28/U5
pad15, and GPIO27/pad18 is externally unconnected. SDA moved from U6 pad32 to
pad34, connecting the existing mux/pull-up/test-point net; pad32 is now NC.
This intentionally accommodates a broken pin32 on the user's existing breakout
module. **Do not modify board.ve or rebuild FPGA logic for this PCB task.**
Mapping/software/build reconciliation is explicitly deferred to the user.

The saved PCB needed zone refill around these edits. A native refill in a separate
review copy removed 13 stale-fill errors, leaving 4 known D2 cutout errors,
21 silk/text warnings, zero unconnected/parity items. Refill and save the live
board before final DRC/export. No KiCad source or logic files were changed by
the reviewer. Older wrong-GPIO27 statements below are historical.

## Latest controls/L1 update — 2026-09-13

The [controls and L1 review](../eda/analysis/followup_controls_20260913/REVIEW.md)
supersedes the preceding face-CE-only statement: Q4 AO3400A now disconnects the
face LED return, driven with U10 CE by PWM_F; R21=12.5 Ω remains the sense resistor.
All three LED channels now have the series NMOS topology. PWM transient and
capacitor qualification remain open.

J1 now matches the user's custom AG32 debugger row functions; C5 uses USB/JTAG.
The report records exact pins, UART crossing and B.Cu mating-view caveats. J1
5 V is directly tied to USB VBUS_RAW: isolate one feed for simultaneous powered
AG32-debugger and C5-USB use.

**Boot fix still required:** SW4/R46 currently pull GPIO27 (U5 pad18), but the
intended C5 download button must pull GPIO28 (pad15) low while GPIO27 stays high.
DRC cannot detect this functionally wrong strap choice. Move the button net to
GPIO28; this review did not edit the source.

L1 gained local SW-node and +3V3 copper/vias; native fill checks show same-net
connections. TI explicitly illustrates vias to added SW copper; keep that area
local and retain the open thermal/load/land-pattern checks. Latest scoped DRC:
4 known cutout errors, 21 silk/text warnings, zero unconnected/parity issues.
Exact source hashes and evidence are in the linked report.

## Later 2026-09-13 LED PWM update — supersedes the earlier no-disconnect baseline

Read the [AO3400A/PWM review](../eda/analysis/led_pwm_review_20260913/REVIEW.md)
before applying the older LED notes below. User has now added Q2/Q3 AO3400A in
series with eye LED returns, sharing each PWM signal with LN2115 CE. This is
consistent with the intended PWM-low disconnect. Stored output charge no longer
has an ordinary path through an off eye MOSFET; startup/on-edge current and the
combined CE/gate duty response still require frequency-specific qualification.
The face channel remains CE-only, so its output capacitors can produce a current
tail despite the six-LED string blocking steady-state VBUS conduction.

References were renumbered: eye drivers U14/U16, sense R27/R39=25 Ω, pulldowns
R28/R40=47 kΩ, output pairs C39/C41 and C44/C47=22 µF each. Face sense is now
R21=12.5 Ω. Earlier reference-number tables describe their original snapshots.
Do not infer current component roles from those old numbers.

Current scoped review PCB hash:
`ec9fe79d6e25031f8cf482d734ecbd6c873f70feb096c318daee9152953a2772`;
schematic hash:
`b939fc1303d642244b4496820e1141f57865de8f85d091f7043cf6073c5d0ed4`.
DRC remains 4 known errors / 20 warnings / 0 unconnected / 0 parity issues.
This LED review is not a fresh whole-board routing or manufacturing approval.
LTspice was found outside PATH and used for an illustrative capacitor-discharge
comparison; the earlier unavailable-simulator statement is historical. No
validated LN2115 loop model or guaranteed PWM operating range is established.

## Switching-inductor baseline

### L1 — 5 V USB VBUS to 3.3 V TPS54302 buck

| Field | Current decision |
| --- | --- |
| Schematic value | 6.8 uH |
| Candidate MPN | `ZNR6045ST6R8M` |
| LCSC number | `C42429262` |
| Construction/package | magnetic-shielded power inductor, 6 x 6 mm |
| Inductor DCR | 31 mOhm typ., 40 mOhm max. |
| Thermal/rated current | 3.3 A |
| Saturation current | 4.3 A |
| Population status | intended L1 candidate; revalidate after the final power and thermal budget |

This is a deliberately compact compromise rather than a 3 A-continuous,
high-temperature-margin part. For the TPS54302 5 V to 3.3 V design with
6.8 uH at 400 kHz, expected full-load peak inductor current is approximately
3.2--3.35 A after normal ripple and tolerance allowance. Therefore 3.3 A
thermal / 4.3 A saturation is acceptable only when 3 A is the converter
capability, not a sustained worst-case hot-enclosure load. At 3 A and 40 mOhm
maximum DCR, winding loss is approximately 0.36 W.

Keep a real thermal copper area around L1. Do not treat the part's 6 x 6 mm
body size as a universal KiCad footprint: assign the manufacturer's recommended
pad geometry before PCB layout. Recheck LCSC/JLC availability before ordering;
stock is not a design guarantee.

### L2--L4 — LN2115B025MR-G LED-boost channels

| Field | Current decision |
| --- | --- |
| Schematic value | 4.7 uH |
| Candidate MPN | `ZEMS252012-4R7M` |
| LCSC number | `C42388657` |
| Construction/package | molded power inductor, 1008 / 2.5 x 2.0 mm |
| DCR | 150 mOhm |
| Thermal/rated current | 1.8 A |
| Saturation current | 2.4 A |
| Footprint intent | `Inductor_SMD:L_1008_2520Metric`, subject to recommended-land-pattern check |

The small 1008 part is acceptable here. The LN2115 runs at about 1.5 MHz and
has an approximately 800 mA switch-current limit, so this inductor retains
substantial thermal and saturation margin. Its higher DCR is not material at
the low LED output powers; it is a deliberate space/cost choice rather than a
power-path compromise.

All three channels shall use the same qualified MPN unless a later measured
current, output-voltage, or layout requirement proves otherwise. Keep each
driver's input capacitor, inductor/LX loop, catch diode, and output capacitor
compact with a continuous ground return.

### Still required before BOM lock

- Confirm the final USB/current/thermal budget, including C5 Wi-Fi burst
  current, before claiming L1 can sustain a 3 A load in the final enclosure.
- Validate each selected manufacturer's recommended footprint; similar body
  dimensions do not imply identical pad geometry.
- Recheck lifecycle, warehouse stock, MOQ, and JLC assembly status immediately
  before ordering.

## Current decisions and implementation status

This is the cross-session decision record. User decisions below supersede older
capture notes and historical review recommendations. A recorded decision is not
necessarily implemented or electrically qualified; the status table distinguishes them.

| Item | Decision / observed status on 2026-09-13 | Remaining work |
| --- | --- | --- |
| Board | One 80 × 45 mm, six-layer all-in-one PCB; retain standard JLC06161H-3113 option | Bind actual ordered material/thickness/impedance and fabrication outputs |
| Fast-signal reference | In2.Cu GND under In3.Cu DVP/QIO/USB, power redistributed around it; return-via cleanup completed on the last reviewed snapshot | Recheck any later layout changes; no blanket additional stitching requested |
| Camera | Chinese GC0308 module; user knows flex pin map; module needs one 2.8 V supply | Exact module IO limits, current/startup, timing and physical mating evidence |
| SCCB | R27/R30, R33/R36, R37/R38 are 4.7 kΩ to +2V8 in the current source | Module IO tolerance, mux behavior and AG32 input thresholds still need qualification |
| Boost output capacitors | C35/C37, C39/C41, C49/C51 now each 22 µF nominal; still 0603 footprints | Exact MPN, effective capacitance, voltage margin and package feasibility |
| PCLK tuning capacitors | C46/C47/C57 removed by user decision | Do not restore the old mandatory DNP-footprint requirement |
| Crystal | TXM12M0004322CBCDO00T / C362368, CL=9 pF; X1 label now agrees; C18=C32=12 pF | ESR/drive/startup margin, actual parasitics and frequency measurement |
| C5 recovery | User accepted adding GPIO28 access | Still open: current U5 pad15/GPIO28 is unconnected; do not record as fixed |
| Eyes | Four XL-3216HIRC-850 LEDs in series per eye; normally on whenever device is on | Startup/passive current, current-setting tolerance, power and optical qualification |
| USB supply | Dedicated supply in normal use; PC USB for debugging/updates | Separate startup/PC load budget, cable drop, inrush and recovery behavior |

## Six-layer stackup and routing decision

The earlier custom thick-center stackup proposal (JLC06161H-2116A) was rejected
on cost grounds. User checked the actual order UI: alternatives to JLC06161H-3113
added about $60–90 to a roughly $31 PCB order. These are session quotes, not current
prices. Do not revive custom stackup, eight layers, or a four-layer redesign as the
settled solution.

Physical layer order is F.Cu / In1.Cu / In2.Cu / In3.Cu / In4.Cu / B.Cu.
The reviewed native stackup used dielectric gaps 0.10 / 0.535 / 0.10 / 0.535 /
0.10 mm. Thus In3.Cu is closest to In2.Cu; it cannot be assumed to reference
In4.Cu preferentially. The solution implemented by the user was broad, connected
In2.Cu ground beneath the fast In3.Cu routes, with power copper/traces around it.
In1.Cu and In4.Cu remain ground references for outer-layer signals. The saved
KiCad generic FR4/copper values do not establish the fabricator's actual stackup.
USB differential impedance still needs the actual ordered stackup; the layout
reference target is 90 Ω ±10%, not a result established by our polygon checks.

The user then adjusted traces and added return vias for DVP/QIO data as well as
clocks, extended the USB GND region to touch the existing return vias on In2.Cu,
and improved the residual VSYNC/XCLK transitions. Last reviewed result:

- 190 GND vias; no further blanket stitching recommended.
- USB return transitions approximately 0.806–0.818 mm from suitable GND vias.
- Previously weak DVP0 VSYNC transition approximately 0.813 mm; DVP1 VSYNC 0.800 mm.
- All three XCLK transitions approximately 0.800–0.802 mm, joining In1/In4 references.
- Earlier data-via check found DVP0 data transitions within 0.998 mm of suitable
  return vias and all QIO signal vias within 1.326 mm of a GND via.
- Native DRC: 4 existing D2 copper-edge-clearance errors, 20 silk/text warnings,
  zero unconnected items and zero schematic-parity issues.

These are geometry/connectivity results, not SI waveforms or EMC compliance.
Sampling less than 100% GND coverage is expected around required via antipads.
Do not add copper into required clearances just to improve a percentage.

## Power routing and supply budgets

Current power tree:

```text
USB VBUS_RAW → Q1 → VBUS → U1 TPS54302 / L1 → +3V3 → FB1 → VDD_AG32
                                            └→ U19 ME6206 A28 → +2V8
VBUS → U10/U14/U20 LN2115 + L2/L3/L4 → face / eye0 / eye1 strings
```

The 15 mil (0.381 mm) In2.Cu +3V3 link was checked by removing one segment in
memory: it feeds U19 and U15 (camera regulator and clock buffer), not the entire
ESP32/AG32 rail. Approximately 21.24 mm of this link contributes about 27.5 mΩ
at 35 µm copper or 64.1 mΩ at 15 µm copper, before other traces/vias/temperature.
At 300 mA this is about 8–19 mV. It is not an automatic undersized-trace finding;
the unknown aggregate camera current prevents final voltage-drop/thermal closure.
Do not cut back the restored fast-signal GND reference merely to widen this link.
The long narrow +2V8 pull-up distribution and VBUS_RAW switch-control branch
must not be mistaken for main load paths based on minimum net width alone.

U19 has only about 0.5 V nominal headroom from 3.3 V to 2.8 V. Its family rating
alone does not establish three-camera startup/peak capacity. Include camera and
clock-domain load, dropout, upstream droop and enclosure temperature. U1's
minimum operating VIN is 4.5 V; dedicated supply and PC-debug power budgets
must include cable/contact drop and startup behavior. CC Rd resistors establish
attachment, not measurement of the source's advertised higher current. Define
PC debug/update mode from startup, including LED/camera/Wi-Fi loads and recovery.
External +3V3/+5V points are bench provisions; simultaneous injection with USB
requires an explicit isolation/backfeed procedure because Q1 is a single PMOS,
not back-to-back reverse isolation.

## LED topology and operating intent

Three LN2115B025MR-G boost channels supersede the old linear-current-sink concept.
Each eye uses **four XL-3216HIRC-850 emitters in series**, not four independently
regulated or parallel emitters. R28/R44=25 Ω imply nominal 10 mA per series eye
string; R23=12.5 Ω implies nominal 20 mA face-channel current. The old provisional
4 mA eye-current statement is not the current schematic setting. Current settings
are electrical observations, not approved optical exposure limits. Final face
assembly topology must be checked before inferring per-emitter current from the
channel setting; any parallel branches need current-sharing analysis.

User intends eye illumination whenever the device is on, with device power-off
as the off state. Do not demand a separate eye disconnect solely to implement an
independent off mode the user does not require. Conversely, LN2115 CE shutdown
is **not** a physical disconnect: VBUS → inductor → diode → LEDs → sense resistor
remains a passive path. Reset/CE-low does not establish zero emission. Keep this
fact in bring-up and PC-power-mode planning.

The user's 4 × 1.4 V + estimated PS14 drop arithmetic describes assumed fixed
drops, not the onset of current. Vf depends on current and temperature; the
PS14 500 mV at 1 A rating does not prove its drop at 10–20 mA. Supplier/manufacturer
LED listings also differed (1.4–1.6 V versus 1.2–1.6 V). Do not claim a specific
residual current from the prior illustrative load-line example, or infer zero
current from a 5.5 V comparison. Supply tolerance/transients need consideration,
even though sag is a common load behavior. Startup, stored-energy discharge and
actual current remain measurement items. Optical exposure qualification remains
open; disconnect eye assemblies during initial electrical bring-up rather than
relying on a CE pulldown for darkness.

## Boost output capacitors and passive BOM

The user replaced both capacitors in each former 10 µF + 100 nF output pair with
22 µF values (44 µF nominal total/channel). This is implemented in source, but
**not a qualified BOM**. LN2115 calls for >10 µF output capacitance and has OVP
up to 25 V. Choose effective capacitance at normal output bias and voltage margin
for open-load/OVP/transients. A 35/50 V class was discussed as a starting point,
not an approved MPN. Do not assume 0603 can provide the required high-voltage
effective capacitance; footprint changes or parallel larger parts may be needed.

A separate 100 nF output part is not intrinsically mandatory. However, switching
edges and diode commutation contain harmonics above the ~1.5 MHz fundamental;
remote LEDs do not eliminate the local converter output-current loop. Keep output
capacitors local and qualify their impedance, startup charging and stored energy.
This change applies to these output pairs, not to every 100 nF IC/input bypass.
Other resistors/capacitors intentionally have provisional BOMs, commonly 0603;
footprint assignment does not establish voltage, bias, pulse, tolerance or power
ratings. Dedicated empty MPN fields do not mean all active parts are unselected:
some identities are in Value/LCSC fields or this record.

## Crystal and PCLK decisions

X1 is TXM12M0004322CBCDO00T / LCSC C362368, with specified **CL=9 pF**.
C18=C32=12 pF contributes 6 pF in series; approximately 3 pF of effective stray
capacitance would produce a 9 pF load. More stray calls for **smaller**, not larger,
external capacitors for the same crystal CL. Two 12 pF C0G/NP0 parts are a plausible
starting point, not measured oscillator qualification. Check ESR/drive/startup and
frequency through a buffered output where practical. X1's current label is 9 pF.

The user removed C46/C47/C57 DNP PCLK shunts. This supersedes the earlier required
receiver-end tuning footprint. Do not restore them automatically. A legacy
ESP32-CAM 15 pF PCLK capacitor is a board-specific timing/ringing load, not a
universal decoupler; any future use must follow measured clock/data behavior.

## SWD and slower control signals

SWD is used by an external debugger for AG32 debug/programming and by C5 for user
updates. Keep the present routing; lack of nearby In2.Cu GND on much of SWD/SCCB/
UART does not mean no return exists, since the more distant In4.Cu GND remains.
Start SWD around 100–500 kHz as an engineering bring-up choice, not a guaranteed
maximum. Slower repetition gives settling time but does not slow GPIO edges or
prevent threshold recrossing from ringing. Use a short probe cable with a close
GND conductor, correct SWDIO turnaround, and C5 high impedance while an external
probe owns SWD. If necessary, reduce drive/slew where supported or use measured
source-side SWCLK damping; do not blindly place termination at the receiver.
No wholesale reroute was requested for these control nets.

Native USB auto-download on C5 can work, so missing GPIO28 is a recovery gap,
not a claim that all flashing fails. User accepted strap access, but U5 GPIO28/
pad15 remains unconnected in the documentation-time source check. Add accessible
BOOT-low control across EN reset, retain the required GPIO27 high state, and test
recovery independently of application firmware. Do not confuse this with a camera
strap or the capacitor reference C5.

## Review provenance and limits

Read these in order; newer conclusions supersede corresponding older findings:

1. [Full review](../eda/analysis/full_review_20260912/REVIEW.md) and its electrical,
   digital, manufacturing and source supplements: broad review of the older PCB.
2. [Component/stackup follow-up](../eda/analysis/full_review_20260912/FOLLOWUP.md):
   crystal/capacitor reasoning remains useful; custom-stackup recommendation was rejected.
3. [Plane/power/SWD re-review](../eda/analysis/rereview_20260913/REVIEW.md): restored
   reference planes and camera-branch connectivity; four-via trial is historical only.
4. [Data/clock stitching check](../eda/analysis/stitching_review_20260913/REVIEW.md):
   broader user routing/via changes; its residual USB/VSYNC/XCLK findings are now resolved.
5. [Final return-path check](../eda/analysis/return_path_final_20260913/REVIEW.md):
   closes those local return-path items. Reviewed PCB SHA-256:
   `a31298936a15066acad571a383bf75a1b6abe73670f2d3f1f9593e4071d7ed0c`.

At documentation time the PCB hash is
`18edd202cf2aef11ad6af6f626147fd62e4e109cd24ddc061c6f5856b0a32580`,
which is a newer save, **not the exact last-reviewed PCB snapshot**. This document
update did not rerun the full review of that newer save. The schematic hash is
`745e0a438637d482463d41845075042d241969b21c162ec8086c4ee60aa21d49`.
Future sessions must compare current files before transferring a prior pass.
The working tree contains intentional uncommitted work; the old source commit
alone does not identify reviewed hardware. Do not overwrite the board from any
analysis snapshot or the obsolete four-via trial.

Native review DRC found four D2 reverse-mount internal-cutout edge clearances
(0.2467–0.3500 mm versus the local 0.5000 mm rule), not USB-C clearance defects.
D2 uses the standard KiCad SK6812MINI-E reverse-mount footprint; moving the whole
footprint does not change its internal cutout clearance. Prior JLC capability
research supported a narrow exception against a 0.2 mm routed-edge criterion;
retain a documented fabrication-specific exception and cutout fit check, not a
blanket 'official imported footprint is always safe' waiver. Twenty silk/text
warnings are intentional user choices. Last full native ERC had 0 errors and
134 warnings (mostly imported pin-type metadata plus one small wire endpoint);
'user ERC passed' does not mean the historical report contained zero warnings.

The full review found no identified critical pin swaps in its scoped checks.
For AG32 physical pin identity use `eda/AG32VH407VGT6_Pinout.csv`; use `board.ve`
for application package assignments and generated maps as cross-checks. Read
native KiCad text notes for intent (internal nRST pull-up, unused RTC/ANT2, etc.).
JP3 HyperRAM bridge is intentionally open for currently unused HyperRAM; revisit
population if HyperRAM is adopted.

Via-in-pad needs an explicit filled/capped fabrication/assembly process; ordinary
tenting is not equivalent. Arrange assembler fiducials/tooling, double-sided
assembly, selected land patterns (especially L1 and exact U4 package), connector
orientation, cutout fit, enclosure and external U.FL antenna clearances. Final
Gerbers/BOM/CPL/drill/assembly data must come from the final source, not review exports.

Analyzer scores are not release evidence. Dedicated MPN/datasheet binding was
incomplete, lifecycle audit checked zero parts, thermal covered only U1 (~77.8 °C
at assumed 40 °C ambient), and no SPICE simulator was available. Generic EMC
return-path data was incomplete, so native filled-polygon checks supplied the
layout evidence. Intentional LED sense nodes, LED references misclassified as
ICs, FPC1 misclassified as a fuse, and generic via/edge heuristics produced false
positives. Geometry/DRC agreement does not establish full electrical, thermal,
EMC, oscillator, camera or optical qualification.

## Sources used for the recorded choices

- [TPS54302 datasheet](https://www.ti.com/lit/ds/symlink/tps54302.pdf)
- [ZNR6045ST6R8M LCSC listing](https://www.lcsc.com/product-detail/C42429262.html)
- [ZNR6045ST series data](https://atta.szlcsc.com/upload/public/pdf/source/20250318/B944D1378701D58243307FC1B4AC68B4.pdf)
- [LN2115B025MR-G datasheet](https://wmsc.lcsc.com/wmsc/upload/file/pdf/v2/lcsc/2204251600_NATLINEAR-LN2115B025MR-G_C3007994.pdf)
- [ZEMS252012-4R7M LCSC listing](https://www.lcsc.com/product-detail/C42388657.html)
- [ESP32-CAM v1.6 reference schematic](https://wiki.idiot.io/_media/esp32_cam_v1.6.pdf)
