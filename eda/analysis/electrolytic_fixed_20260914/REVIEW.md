# Corrected PCB and C3344 assessment — 2026-09-14

## Decision

**Keep C3344 plus the local 1 uF ceramic for the present 10 mA eye / 20 mA face prototype.**
There is no demonstrated capacitor-rating failure requiring another substitution.
Confidence is high for voltage, polarity and nominal bulk-capacitance suitability;
moderate for operation of the complete LN2115 mixed-capacitor/PWM network. This
is a positive engineering recommendation for the prototype, not a claim that
exact-part ripple qualification or closed-loop stability has been proven.

The previous three reversed electrolytics and QIO reference-plane crossing are
fixed in this snapshot. No new actionable layout defect was found in the checked
correction areas. Other manufacturing and hardware acceptance gates remain.

## Source protection and scope

The user explicitly prohibited writes to the main KiCad project, PCB, schematic
and libraries. All native exports and DRC/ERC used isolated `inputs/` copies.
The geometry script loaded the copied PCB and refilled zones in memory only;
it never called SaveBoard. Main files were not opened for writing. The earlier
via-width assertion was caused by an analysis API call without its layer argument;
this review does not use that call on vias.

- PCB SHA-256: `1769eb8a05aee6ba164c1bb78f9275a270355a9b7a6c308eb490073b83493028`
- Schematic SHA-256: `265ab5b5dc465b68999005582800fd47c3fc25db9608fca7d4611d7c6c29da7f`
- Main project SHA-256: `ff7ba91819cb58c1a89df11db4a827f025a0aa9f63ffd8136120161cc822fc39`

`protected_hashes_before.json` and `protected_hashes_after.json` cover 19 native
project/library/rule files, including local footprint files. See
`source_integrity.json` for the final comparison. No board.ve or FPGA build changes.

This is a current native connectivity/reference-geometry and output-network
review, not an electromagnetic field solve or a repetition of every historical
package/datasheet check. Earlier generic SPICE runs do not validate LN2115's loop.

## Corrected PCB, with current annotations

**Confidence: high, native netlist and PCB pad inspection.**

| Current reference | Channel | Pad 1 (+) | Pad 2 (-) |
|---|---|---|---|
| C37 | Face | /LED_F_VDD | GND |
| C41 | Eye 0 | /LED_E0_VDD | GND |
| C47 | Eye 1 | /LED_E1_VDD | GND |

All three select C3344. C35/C39/C44 remain the respective local 1 uF/35 V
ceramics, LCSC C49326607. C37 and C47 swapped channel references relative to the
previous report; do not carry forward its reference-to-channel mapping.

Native copied-board DRC: 4 D2 internal-cutout copper-edge errors, 21 silk/text
warnings, 0 unconnected items, 0 schematic parity issues. The error class and
count are unchanged; imported-footprint provenance alone is not a clearance
waiver. Native ERC: 0 errors, 134 warnings (133 pin-type conflicts and 1 wire
endpoint), matching the previously recorded warning classes/counts.

After native in-memory zone refill, the interior QIO ground-reference slot is
gone. Remaining sampled QIO centerline gaps are at/near signal-via antipads.

| In3.Cu net | Previous faulty revision, GND below | Current |
|---|---:|---:|
| INTER_SPI.SCK | 91.1% | 94.5% |
| INTER_SPI.IO0 | 90.3% | 93.3% |
| INTER_SPI.CSN | 86.5% | 94.4% |

These are geometric sampling figures, not SI scores or a requirement for 100%.
DVP0 data/clock/sync reference coverage remains about 94.7–97.0%; USB D+/D-
remains 96.4%. There are 199 GND vias. The existing low-speed/SWD reference
limitations remain; this correction does not newly worsen them. See
`reference_overlay.png`, `geometry.json`, and `native_delta.json`.

The eye-1 rail still has approximately 30.28 mm of In2.Cu track, but it now avoids
the previously offending QIO crossing. Moving every power trace to an outer
layer is not necessary when its actual clearance corridor avoids fast signals.

## C3344: what is established

Exact identity is **Honor Elec RVT1V470M0605**, 47 uF +/-20%, 35 V, 6.3 x 5.4 mm,
2000 h at 105 C. This is an ordinary polarized aluminum electrolytic.

Sources:

- [LCSC selected part](https://www.lcsc.com/product-detail/C3344.html)
- [JLCPCB selected part](https://jlcpcb.com/partdetail/HonorElec-RVT1V470M0605/C3344)
- [LN2115 manufacturer PDF](https://wmsc.lcsc.com/wmsc/upload/file/pdf/v2/lcsc/2204251600_NATLINEAR-LN2115B025MR-G_C3007994.pdf), cached in `../full_review_20260912/sources/`
- Honor manufacturer-authored RVT family approval PDF, cached as
  `../electrolytic_review_20260914/sources/Honor_RVT.pdf`.

The LN2115 sheet asks for output capacitance greater than 10 uF and proximity to
the IC. It does not explicitly require ceramic-only output capacitors, give an
acceptable ESR window, or qualify this exact 47 uF + 1 uF circuit. Its nominal
application guidance is not a precisely specified post-derating stability boundary.

1. **Voltage: suitable, high confidence.** Normal eye output is approximately
   5.85–6.65 V and face output 8.65–9.85 V using the user's 1.4–1.6 V LED model
   plus 0.25 V feedback, before small MOSFET/wiring drops. Actual Vf varies with
   current and temperature. Even the LN2115 specified maximum OVP threshold of
   25 V is below 35 V. This does not bound all switching overshoot; that is a
   waveform check, especially for the separate 30 V AO3400A.
2. **Bulk capacitance: suitable, high confidence.** The initial -20% value is
   37.6 uF. Unlike a Class-II MLCC, it does not suffer the same severe DC-bias
   capacitance collapse. Impedance still changes with frequency, temperature and
   aging. The 47 uF number must not be treated as an ideal capacitor at 1.5 MHz.
3. **Mixed network: sensible, moderate confidence.** The ceramic supplies a low
   impedance high-frequency path while the electrolytic supplies bulk storage.
   This is a sound reason to keep the 1 uF ceramic. It does not by itself prove
   the regulator's compensation is compatible with every possible electrolytic.

## Ripple/current stress assessment

The low LED currents make this a substantially lighter output-capacitor task
than a boost converter supplying hundreds of milliamps. However, capacitor RMS
current is not simply the LED DC current, and a CCM-only formula is unsuitable
as the sole estimate at these light loads.

An ideal fixed-frequency DCM triangular-diode-current calculation gives:

| Case | Estimated diode peak | Total output-network AC RMS |
|---|---:|---:|
| Face: 5 V in, 9.85 V out, 20 mA, 4.7 uH, 1.5 MHz | 166 mA | 42.6 mA |
| Face sensitivity: 4.5 V in, 3.76 uH, 1.2 MHz | 218 mA | 50.0 mA |
| Eye: 5 V in, 6.65 V out, 10 mA, 4.7 uH, 1.5 MHz | 68 mA | 18.9 mA |
| Eye sensitivity: 4.5 V in, 3.76 uH, 1.2 MHz | 98 mA | 23.5 mA |

These are engineering estimates for the **combined network**, not measured
C3344 current or guaranteed worst-case bounds. They neglect diode loss, actual
control behavior, pulse skipping, startup and PWM transients. The local ceramic
shares switching ripple; exact sharing needs frequency-dependent impedance and
layout parasitics. No numeric sharing factor is claimed.

Calculation: Ipk = sqrt(2*Iout*(Vout-Vin)/(L*f)); diode duty = 2*Iout/Ipk;
Icap_rms = sqrt(Ipk^2*diode_duty/3-Iout^2). The computed switch and diode duties
sum below one, consistent with the assumed ideal DCM case. Inputs/results are
in `output_estimates.json`.

**Evidence limitation:** LCSC explicitly leaves C3344 ESR and ripple current
blank. The retrieved Honor family approval lists other values/sizes, not this
exact part. Its 35 V dissipation-factor limit at 120 Hz cannot be used as a
1.5 MHz ESR specification. Direct exact-part PDF retrieval through both LCSC
and JLCPCB was unsuccessful. Search results also contain ACMECON and ROQANG
parts with the same MPN text: their 50/54 mA ratings are not Honor C3344 ratings.
No rating was borrowed from them. Missing public specifications are a sourcing
qualification gap, not proof that this low-current application overloads the part.

## PWM and layout consequences

The corrected bulk capacitor is across LED_VDD and GND, upstream of the switched
LED return. The synchronized low-side NMOS interrupts the string during PWM
low, so keeping 47 uF does not inherently create an LED discharge tail through
an open NMOS. It remains relevant to startup, on-edge current and loop response.
LN2115 CE PWM also changes the feedback reference, so the combined CE/gate
method must not be assumed to give a perfect fixed-current rectangular pulse.

For scale only, 20 mA drawn for 50 us from 37.6 uF changes voltage by about
26.6 mV before ESR; 10 mA gives 13.3 mV. This shows useful bulk storage, not a
closed-loop or optical waveform prediction. Large capacitance is not inherently
incompatible with this PWM topology.

Eye-1 C47 remains about 30 mm from U16, on the opposite outer face. Its rail
includes about 30 mm of inner track. Thus the datasheet's close-output-capacitor
layout advice is only partly met: local C44 is 1 uF. This is a remaining
implementation caveat, not a demonstrated fault or a demand to undo the board.
Keep C44 and prioritize eye-1 output-node measurements. A larger capacitance
at a remote location is not equivalent to a local ideal capacitor at switching
frequency. The 1 uF's effective capacitance also depends on its actual bias.

## Practical acceptance

For the first board, I would retain the selected population. Before considering
the LN2115 output network production-validated, check all three channels at the
actual PWM frequency, minimum/maximum used duty and full-on, at nominal and
low input voltage. Scope the local diode/cap output with a short ground spring,
LED sense current, CE/gate and MOSFET VDS. Check startup and LED disconnect/reconnect.
Look for sustained low-frequency oscillation, current overshoot, missed settling,
unwanted off-light/current and excessive voltage overshoot. Check the capacitor
temperature after sustained operation; temperature alone does not prove lifetime.
Exact ripple/impedance data or measured ripple plus an applicable supplier rating
is still needed for formal capacitor lifetime qualification.

This is a small, targeted bring-up gate. The review does not establish a reason
to replace C3344 with two large ceramics or to grow the BOM again immediately.

## Trust summary

- Native polarity/connectivity/DRC/ERC and sampled reference geometry: high.
- Exact selected-part identity, voltage and nominal capacitance: high.
- Light-load mixed-capacitor suitability recommendation: moderate, analytical.
- Exact Honor C3344 ripple/ESR and LN2115 closed-loop/PWM stability: unverified.
- No hardware measurements, field solve, optical or manufacturing signoff performed.
