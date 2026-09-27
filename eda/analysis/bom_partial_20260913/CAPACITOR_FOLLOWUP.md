# Exact capacitor follow-up — 2026-09-14

Scope remains schematic and BOM only. No PCB inspection or source edit.

## Refined conclusion

One C22367832 (Chinocera HGC0805R5226M350NSLJ, 22 uF, 35 V, X5R, 0805)
per LN2115 output is a reasonable nominal design choice at the stated LED loads.
No evidence establishes that two are mandatory. The eye channels have more bias
margin than the face channel. Exact-part, worst-case capacitance and combined
CE/NMOS PWM behavior are not qualified by the available documents.

**Correction to the prior wording:** LN2115 page 1 shows 10 uF and says 10 uF or
above; page 5 says greater than 10 uF, otherwise instability may occur. It does
not explicitly define this as a guaranteed minimum *effective* capacitance after
all derating, nor supply a minimum-versus-load stability boundary. Treating 10 uF
effective as a conservative design target is engineering judgment, not a literal
manufacturer guarantee. Do not infer a sharp failure boundary at 9.9 uF.

## New primary evidence

The actual manufacturer HGC family PDF was downloaded and inspected:
[Chinocera HGC specification](https://www.chinocera.com/Public/Upload/file/2025/0513/20250513084503590.pdf).
Local file: `sources/Chinocera_HGC.pdf`; extracted text and rendered final page
`sources/HGC_curves.png` accompany it. Printed page 21 (PDF page 22) contains a
DC-bias graph labeled only by dielectric, not MPN, capacitance, size or voltage.
It is explicitly for reference. It cannot establish this exact part's curve.

As an illustrative screening calculation, the generic X5R line indicates roughly
20–30% capacitance loss around 6–7 V and about 40% around 10 V. Applying that
generic behavior to 22 uF gives about 15–18 uF for the eyes, about 13 uF for the
face, before tolerance. Applying the -20% initial tolerance would give roughly
12–14 uF and 10.6 uF respectively. These are **not exact-part predictions**.
An additional illustrative -15% temperature factor would put the face case near
9 uF. Independent multiplication of these factors is a screening model, not a
manufacturer-specified joint worst-case guarantee.

Normal output estimates from the user's stated 1.4–1.6 V LED range and 0.25 V
feedback are 5.85–6.65 V for four eye LEDs, 8.65–9.85 V for six face LEDs, plus
small series switch/wiring losses. Actual LED forward voltage depends on current
and temperature. The boost Schottky is upstream of the output capacitor and is
not another series drop across the capacitor-to-LED-return load.

35 V rating remains suitable against LN2115's OVP threshold of 20/22.5/25 V
min/typ/max; this is threshold margin, not a bound on every transient overshoot.
The capacitor need not retain 10 uF at the open-string OVP voltage to support
normal LED operation. Voltage survival and normal-load capacitance are separate checks.

## PWM implications

The series low-side MOSFET interrupts LED current while off, even when the output
capacitor stays charged. It is not necessary to discharge 22 uF to zero each PWM
cycle. With an effective 10 uF capacitor and no converter contribution, a 20 mA
face load gives dV/dt = 2 mV/us; a 50 us regulator response interval would cause
100 mV capacitive droop (eyes: half as much at 10 mA). This is a charge-balance
calculation, not a prediction of the actual response interval or a loop simulation.

LN2115's CE dimming changes the feedback reference according to duty; its provided
10 uF dimming plots do not qualify the added series MOSFET. Check LED sense current
and output voltage at startup, low duty, 50% and full duty using the intended PWM
frequency. Look for turn-on overshoot, oscillation and brightness nonlinearity.
Neither one nor two nominal capacitors can prove that behavior from these PDFs.

Practical disposition: no demonstrated need to add the second capacitor solely
because of 22 uF/35 V/0805. Retaining one is reasonable for bring-up, with the face
channel the first measurement priority. For a stronger paper qualification,
obtain an exact-part bias curve or select a part with published bias data.

## Other user clarifications

- Q1–Q4, SW2–SW4 and U5/U6 BOM exclusions are intentional; this question is closed.
- TP20 inclusion is acknowledged as a mistake; check the next saved export for its correction.
- L1 footprint review is deferred by the user. Do not alter it automatically.
- User reports TPS54302 purchasing assignment added. Two fresh native netlist exports
  in this follow-up still show no U1 LCSC field in the saved source, so its exact
  purchasing identity could not yet be checked. Do not call the user-reported
  selection wrong or invent a code. Last observed schematic SHA-256:
  `d5f372e13054d375dca570888349494bc857835d69e9719d356b3f4dd98d7cda`.
