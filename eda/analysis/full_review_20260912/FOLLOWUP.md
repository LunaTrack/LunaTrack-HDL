# Review follow-up — component decisions and stackup preservation

> Historical snapshot: read the [current decision record](../../../hardware/PCB_COMPONENT_AND_SIGNAL_DECISIONS.md)
> and [final return-path check](../return_path_final_20260913/REVIEW.md) before acting.
> Later decisions reject custom stackup, remove PCLK DNP shunts, accept eyes-on-with-device
> operation, update SCCB/capacitors/crystal, and close the plane/stitching findings.
> Other unresolved electrical/manufacturing items remain open. Do not use this snapshot
> or any trial board as the current design source.

User clarified eye emitters are XL-3216HIRC-850, four in series. They intend to fix downstream SCCB pullups, add C5 strap access, remove DNP PCLK shunts, and revise boost output capacitors. These are stated intentions, not design edits performed by this review.

## Preferred stackup solution

JLCPCB lists **JLC06161H-2116A** with dielectric spacings L1–L2 0.1164 mm, L2–L3 0.13 mm, L3–L4 0.9328 mm (combined center dielectric), L4–L5 0.13 mm, L5–L6 0.1164 mm. Inner copper is listed as 0.0152 mm. [Official stackup table](https://jlcpcb.com/impedance)

Engineering assessment: this is a candidate for preserving existing layer assignments and XY routing. In3.Cu (physical L4) would reference nearby In4.Cu ground (L5), rather than nearby split In2.Cu power (L3). F.Cu/In1.Cu and B.Cu/In4.Cu also remain close signal/ground pairs. Availability for the actual order is not established by the reference table alone.

Before implementation: confirm the stackup is selectable and accepted for the order; enter its actual materials/thicknesses in KiCad; recalculate USB differential impedance and any other impedance targets; retain continuous reference copper and add GND stitching at transitions. Recheck power voltage drop/current capacity with actual inner copper thickness. Plane-to-plane capacitance changes are not a substitute for local decoupling. Update Gerber job/order documentation; changing only KiCad thickness values does not instruct a manufacturer to use a custom stackup.

If unavailable, a localized ground-reference area on In2.Cu beneath the In3.Cu bus is a possible geometry change. It must be wide/continuous, grounded through vias, and must not sever necessary power distribution. It is not enough to add a thin GND trace or bypass capacitors across unrelated rails. An eight-layer version preserving signal geometry is a fallback, not the first recommendation.

## Crystal

User identifies TXM12M0004322CBCDO00T / C362368 with specified load CL=9 pF. Retain that identity in X1; the external capacitors are separate quantities.

For equal external capacitors, CL approximately equals Cexternal/2 + Cstray,effective. Two 12 pF capacitors therefore contribute 6 pF, reaching 9 pF if the effective stray contribution is 3 pF. More stray capacitance calls for smaller external capacitors. This calculation does not establish actual parasitics or AG32 startup/drive margin. 12 pF each remains a plausible starting value, not a reason to relabel the crystal as CL=12 pF. Use C0G/NP0 and measure oscillator frequency through a buffered output where possible. [ST oscillator load calculation, AN2867 §3.3](https://www.st.com/resource/en/application_note/cd00221665.pdf)

## Eye LEDs

The fixed-drop sum is arithmetically correct but does not establish zero current. Forward-voltage limits apply at a stated test current and temperature, not at the onset of emission. Eye regulated current is 10 mA here, not 20 mA. Diode and LED forward drops decrease at lower current; LED drop generally decreases with heating. The actual off-state requires solving the complete nonlinear I-V/load-line intersection.

Published identities also conflict: the LCSC listing shows 1.4–1.6 V, while the manufacturer's English product page states 1.2–1.6 V. Do not treat 1.4 V as a universal lower bound without the exact supply-bin/revision evidence. [Manufacturer XL-3216HIRC-850 page](https://www.xinglight.cn/index.php?c=show&id=1269)

The earlier illustrative 10 mA off-state example is not a prediction for the user's LEDs. Refine the disposition to: residual current is unquantified; a zero-current optical-off claim remains unsupported. Dedicated USB supplies may sag but can also have positive setpoint tolerance and transients; 5.5 V is not necessary to establish the topology issue. A measured acceptable off-state criterion could close the concern for a specific application; a hardware disconnect is the robust implementation of a true off state.

## Boost output capacitors

Replacing the 10 µF + 100 nF combination with two qualified 22 µF capacitors can be reasonable. It is not automatically necessary or validated. Check effective capacitance at normal output voltage and voltage rating at maximum OVP/transients. The 100 nF value is not inherently mandatory: the LN2115 text requires adequate output capacitance and close placement. Switching edges/diode commutation have spectral content above the switching fundamental; a remote LED does not eliminate the local converter output-current loop. [LN2115, p5](https://wmsc.lcsc.com/wmsc/upload/file/pdf/v2/lcsc/2204251600_NATLINEAR-LN2115B025MR-G_C3007994.pdf)

Nominal 44 µF increases startup charging and stored energy relative to 10.1 µF. Assess turnoff tail and dimming/transient behavior rather than assuming extra capacitance is always beneficial. Do not retain 0603 by default when seeking high-voltage, high-effective-capacitance MLCCs.
