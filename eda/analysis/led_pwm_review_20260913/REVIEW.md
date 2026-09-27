# AO3400A eye disconnect and output-capacitor PWM review

Reviewed 2026-09-13, using the saved schematic comments, native XML netlist, PCB pads/routing connectivity, manufacturer documents and a bounded illustrative discharge simulation. No KiCad source was edited.

## Verdict

The Q2/Q3 low-side NMOS topology is consistent with the intended eye LED disconnect. The output capacitors no longer have an ordinary conducting path through the eye LEDs when those MOSFETs are off. Keep CE gated as the schematic comment specifies; leaving the converter enabled with its load disconnected invites output charging toward OVP.

Two nominal 22 µF capacitors per channel are not inherently incompatible with this eye PWM topology. They can influence startup, settling, retained output voltage and subsequent turn-on current, but do not force the eye LEDs to remain lit across an open series MOSFET. The face channel still has CE-only dimming and therefore a different turn-off transient. Exact PWM frequency/minimum duty and the real LN2115/LED/capacitor behavior remain unqualified.

## Current references and wiring

References have been renumbered. Do not use the previous report's R28/R44 sense-resistor or U20 eye-driver assignments on this revision.

| Function | Eye 0 | Eye 1 |
| --- | --- | --- |
| Driver | U14 LN2115B025MR-G | U16 LN2115B025MR-G |
| Disconnect | Q2 AO3400A | Q3 AO3400A |
| Output capacitance | C39 + C41, 22 µF each | C44 + C47, 22 µF each |
| Sense resistor | R27, 25 Ω | R39, 25 Ω |
| Gate/CE pulldown | R28, 47 kΩ | R40, 47 kΩ |
| Controller | U6 pin17, PWM_E0 | U6 pin18, PWM_E1 |
| LED connector | U21 pins9/10 | U22 pins9/10 |

For each eye: output capacitor positive and OVP connect to LED_VDD; capacitor negative connects to real GND. LED_VSS connects to MOSFET drain/pad3. Source/pad2 connects to FB and the top of the 25 Ω sense resistor; the resistor bottom is GND. Gate/pad1 and driver CE share PWM, with the existing 47 kΩ pulldown to GND. Native PCB pads agree with the netlist and DRC reports no unconnected items or schematic parity issues.

The MOSFET orientation makes its body diode oppose normal LED-return current when off. The source still has a DC ground reference through 25 Ω. At nominal 10 mA, source voltage is 0.25 V and a 3.3 V gate gives about 3.05 V VGS. AO3400A has an on-resistance specification at 2.5 V gate drive, so this is a suitable nominal drive level; the threshold voltage is not used as an on-resistance guarantee. The MOSFET is outside the voltage measured across the sense resistor, so its on-resistance does not directly add to the 25 Ω current-setting value. It adds a small headroom requirement.

Source: [AOS AO3400A datasheet, pp1–2](https://www.aosmd.com/res/data_sheets/AO3400A.pdf). The 30 V VDS rating exceeds the driver's specified maximum OVP threshold of 25 V, but that is only 5 V nominal threshold-to-rating headroom. OVP is a switching-control threshold, not an ideal instantaneous clamp. Wiring-inductance/load-disconnect transients and actual VDS still need measurement. Do not describe this as guaranteed zero leakage or zero transient emission.

The gate is driven directly by the GPIO and also loads the CE net. The 47 kΩ pulldown establishes the released-input state; it is not a fast gate driver. Actively drive low during normal PWM. Gate charge, GPIO drive and CE/gate timing need checking at the chosen frequency. A modest source-side gate series resistor can be a tuning provision if ringing or drive-current control requires it; no blanket resistor addition or value is established by this review.

## What the schematic comments get right, and their limits

- The four-LED eyes need a series disconnect if meaningful CE-low current must be prevented: implemented by Q2/Q3.
- CE should also fall during the disconnected interval: implemented by sharing the PWM net. With CE permanently high, FB falls when the load opens and the regulator can charge the output toward OVP.
- AO3400A's 30 V rating versus 25 V maximum OVP is a reasonable nominal comparison, not complete transient qualification.
- The six-LED face string may prevent meaningful steady-state conduction from raw VBUS. This does not prove immediate darkness after CE falls: C35/C37 retain boosted energy above VBUS and can continue supplying current. The fixed minimum-Vf claim also needs the actual low-current/temperature curves if used as a quantitative off-current bound.

## Why 44 µF affects PWM differently with and without the switch

Both eyes have 44 µF nominal total, not 22 µF total. The face output likewise has C35+C37 = 44 µF nominal and R21=12.5 Ω, without a series disconnect.

**Eyes, PWM low:** Q2/Q3 opens the load path. The capacitor can stay charged while the LED current is interrupted, apart from leakage and short parasitic switching effects. The capacitor is not directly across an independently closed LED-return loop. A claim that a large capacitor necessarily smooths away the eye off interval ignores the newly added MOSFET.

**Eyes, next PWM high:** the stored output voltage immediately reappears across the LED/MOSFET/sense path. If it matches the required string voltage, retaining charge helps rapid restart. If it is too high after a load change, temperature change or fault, a current transient can flow before the converter settles. The boost controller can stop adding energy but cannot actively remove the stored output charge. The 25 Ω resistor and circuit dynamics limit that current; the feedback target of 10 mA is not an instantaneous hardware current clamp. At large excursions the source rise also reduces MOSFET VGS, so a simple resistor-only fault-current estimate is not a reliable peak prediction.

Illustrative charge scale, not a regulator simulation: supplying 10 mA from 44 µF for 100 µs removes 1 µC and changes voltage by about 22.7 mV; for 1 ms, about 227 mV. Recharging 44 µF through a net available 10 mA takes 4.4 ms per volt. Available charging current, CE operation, actual capacitance and duty determine real startup. The capacitor normally retains charge across off periods; it is not necessarily charged from zero every PWM cycle.

**Face, CE low:** the LED path remains closed. A simplified fixed-drop LED model gives a discharge time constant of R × C = 12.5 Ω × 44 µF = 0.55 ms. Real LED differential resistance and converter behavior alter the waveform. Therefore large capacitance can produce a visible electrical-current tail and change the duty-to-average-light relationship for CE-only operation. This may be acceptable for dimming but is not a sharp light strobe. If sharply bounded face illumination is required, the face channel needs its own suitable disconnect/control design rather than assuming six LEDs discharge the capacitor instantly.

## CE PWM is not a fully specified combined-switch dimming interface

The cached [LN2115 manufacturer sheet, p5](../full_review_20260912/sources/LN2115B025MR-G.pdf) describes CE PWM using VFB = duty × 250 mV, supports up to 100 kHz in its described application, and calls for output capacitance greater than 10 µF. It does not characterize this added external series switch, its timing relative to CE, or loop-state behavior across short pulses. The reference curves use 10 µF, not this unqualified 44 µF implementation.

Do not automatically assume either perfect 10 mA rectangular pulses or a duty-squared brightness law. At some frequencies the converter/reference and feedback respond to average quantities; at slower operation restart/settling can dominate. The available sheet does not give enough loop detail to settle that analytically. Requested frequency and minimum duty were asked in this session but not yet supplied when this report was written.

Keep the present nominal capacitance as an unqualified candidate rather than reducing it merely because another review called it a PWM filter. Select effective capacitance, voltage rating and package using actual parts: nominal 44 µF in 0603 does not establish >10 µF at bias or adequate open-load/OVP margin. Do not reduce below the converter's required capacitance to chase faster CE-only edges.

For bench qualification, observe PWM/gate, source/sense voltage and LED_VDD over startup, 100% duty, intermediate duty, minimum intended pulse width, and long-off restart. I_LED = V(R27 or R39)/25 Ω; 250 mV is nominal 10 mA, and an excursion above that directly exposes a current transient. Measure VDS and gate behavior with appropriate probe setup. Use the actual flex/string and qualified capacitors. Determine the supported PWM range from these waveforms and, if required, an optical detector; no camera-synchronized pulse quality is established yet.

## Simulation and tool coverage

The SPICE skill found a local LTspice installation outside PATH; the old 'no simulator available' observation is no longer applicable. The generic automatic run completed 17 candidates: 1 pass and 16 skips. Those generic results do not validate the LN2115 loop.

A separate LTspice 26.0.2 discharge example is saved at `spice_runs/discharge_comparison.cir` and `.log`. It models nominal 44 µF, fixed LED drops, the sense resistors and an ideal controlled switch. The converter supplies no current during the modeled discharge. At 100 µs, modeled face current is 16.675 mA and switched eye current is effectively zero; face current is 8.058 mA at 500 µs and 3.246 mA at 1 ms. These demonstrate the topology distinction, not real device pulse shape or leakage. No validated LN2115 control model or qualified LED/capacitor model was used; no startup, overshoot or duty-linearity pass is claimed.

Completed: schematic analyzer, PCB `--full`, cross-analysis, EMC heuristics, native XML netlist, raw schematic comments, native DRC/parity/ERC, scoped MOSFET/capacitor net checks, manufacturer-document comparison, generic SPICE attempt and bounded discharge simulation.

Native DRC: same 4 D2 copper-edge-clearance errors and 20 silk/text warnings; zero unconnected and zero parity issues. ERC: zero errors, 154 warnings (133 pin-to-pin, 20 library-symbol issues, one unconnected wire endpoint). These warnings are not a MOSFET wiring failure. Machine datasheet/MPN binding remains incomplete: generic analyzer pin/electrical/regulator outputs are consistency only; direct source comparisons above are stated separately. No whole-board thermal, lifecycle, production Gerber/BOM/CPL, or EMC compliance requalification was performed for this scoped change.

## Provenance

- Schematic SHA-256: `b939fc1303d642244b4496820e1141f57865de8f85d091f7043cf6073c5d0ed4`
- PCB SHA-256: `ec9fe79d6e25031f8cf482d734ecbd6c873f70feb096c318daee9152953a2772`
- Frozen inputs and analysis artifacts are beside this report. Earlier routing passes remain dated evidence, not a full review of every unrelated change in this newer PCB.
