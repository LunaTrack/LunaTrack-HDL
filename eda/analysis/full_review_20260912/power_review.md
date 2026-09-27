# Power and LED review supplement — 2026-09-12

Scope: U1 TPS54302, Q1 AO3401A, U10/U14/U20 LN2115B025MR-G, U19 ME6206A28XG, associated passive requirements. No design edits made. Evidence: current schematic.json, pcb.json and independently exported KiCad netlist.xml in this folder; manufacturer PDFs in sources/. This is a bounded circuit review, not a separate full-board release verdict.

## Findings needing closure before ordering

### PWR-01 — Boost output capacitor footprints cannot yet be considered locked (high confidence requirement; BOM verification gap)

C35, C39, C49 are each 10uF in C_0603_1608Metric, with C37/C41/C51 each 100nF in parallel. LN2115 manufacturer datasheet p1 requires 10uF or above, and p5 explicitly calls for output capacitance greater than 10uF or output instability may result. Nominal 10.1uF does not establish that requirement under tolerance, temperature and DC bias. Their output nodes are connected to OVP pins; the same datasheet p3 gives OVP threshold 20/22.5/25V min/typ/max. An open LED or unplugged eye assembly can therefore expose these capacitors to a voltage approaching 25V (plus transient margin), regardless of normal LED operating voltage. A common 6.3V or 10V 0603 substitute is unsuitable.

Action: choose explicit capacitor MPNs with voltage rating beyond maximum OVP including margin (35V/50V class is a practical starting point), and demonstrate required effective capacitance at actual bias using vendor curves. Revise footprint or add parallel capacitors if this cannot fit 0603. Do not claim a particular 0603 part will work until selected. This is directly relevant even though the remaining resistor/capacitor BOM was deliberately deferred.

### PWR-02 — Eye illumination off-state depends on external LED strings (high confidence topology; conditional behavior)

U14/U20 CE are pulled low by R29/R45=47k; this establishes a default disabled logic state. However their boost topology has an uninterrupted current path VBUS -> L3/L4 -> D4/D5 -> LED_E0/E1_VDD -> external LEDs -> LED_E0/E1_VSS -> R28/R44 -> GND. Disabling CE stops switching and does not disconnect this path. No series disconnect exists in this schematic. If the external string's total forward voltage is below the available USB voltage minus diode drop, it can conduct while disabled, with current then set by LED I-V and the 25ohm resistor rather than the regulator's 10mA setting. Capacitors also retain energy after disable.

Action: close the external LED count and minimum forward-voltage specification, and determine whether hardware disconnect is required. This report does not assert that the existing eye assemblies actually illuminate while disabled because their complete LED circuit was unavailable in this scoped review. U10 face string contains six series LEDs, U7 -> U8 -> U9 -> U13 -> U12 -> U11, which materially changes its off-state threshold. Do not generalize the conditional eye concern to a proven face defect.

### PWR-03 — U1 needs an explicit minimum input-voltage budget (medium confidence system concern)

TPS54302 guaranteed operating VIN range starts at 4.5V (datasheet recommended operating conditions and section 7.3). VIN is downstream of Q1 and PCB/cable resistance. Q1 is an AO3401A P-MOSFET with source on VBUS_RAW and drain on VBUS, so its orientation is consistent with the intended high-side switch. A nominal 5V source leaves 0.5V for source tolerance, cable/connectors, Q1 and PCB IR drop before leaving U1's specified range. UVLO's lower typical threshold is not a guarantee of regulation below 4.5V.

Action: calculate and validate VBUS at U1 under combined FPGA, ESP32 Wi-Fi, cameras and LEDs at worst permitted source/cable conditions. No definite brownout is established without that load and source budget. Review source current entitlement and inrush at board level as a separate USB issue.

### PWR-04 — U19 output-current claim needs camera budget (medium confidence; exact electrical support is family datasheet V18)

Current circuit has pin 1 GND, pin 2 +2V8, pin 3 +3V3, matching manufacturer ME6206 SOT23 X pin assignment. +2V8 feeds U21.4, U22.4, FPC1.4 and the level translation domain. The manufacturer family datasheet V18 p5 gives ME6206A28 dropout maximum 400mV at 200mA, measured at 25C, and a 300mA minimum output-current specification at VIN=VOUT+1V. This board provides only about 0.5V nominal headroom. Therefore '300mA regulator' alone does not establish 300mA operation here. At 200mA, nominal dissipation is about 0.1W; thermals may be reasonable but combined camera current, tolerance, temperature and startup surge remain necessary.

Action: total all three camera rail peaks and prove dropout/thermal margin. Do not call U19 undersized solely from its package or advertised rating. The specific linked latest ME6206A28XG PDF was unavailable; manufacturer family V18 covers the A28 electrical table and X package pinout, but revision differences remain a gap.

## Circuit checks with no identified pin/value defect

- U1 pins 1 GND, 2 SW, 3 VIN, 4 FB, 5 EN, 6 BOOT agree with TI datasheet; C4=100nF connects BOOT to SW, L1=6.8uH connects SW to +3V3.
- R2=100k from +3V3 to FB, R5=22.1k from FB to GND gives 0.596*(1+100/22.1)=3.293V nominal. C5=47pF parallels R2. This matches TI Table 7-2's 3.3V recommended L, resistor and feedforward values. C6/C7/C8 provide nominal 66uF, versus the table's 44uF example; this is not evidence of an error, but final effective capacitance and loop/transient behavior must be evaluated for actual MPNs.
- LN2115 pins 1 LX, 2 GND, 3 FB, 4 CE, 5 OVP, 6 VIN match manufacturer p2 and exported netlist. No swapped OVP/CE/VIN pin found.
- R23=12.5ohm sets 20mA nominal face current; R28/R44=25ohm set 10mA nominal eye current, using manufacturer VFB=0.25V. Datasheet VFB range 0.24–0.26V alone gives 19.2–20.8mA and 9.6–10.4mA before resistor tolerance. Resistor dissipation is only 5mW and 2.5mW in regulation, so 0603 sense resistors are not a power-rating problem under normal regulation.
- R24/R29/R45 are present 47k CE pulldowns. An analyzer claim of absent enable pulldowns would be false.
- Q1 source/drain direction is correct for blocking input-to-load through its body diode when off; this is not a back-to-back reverse-current blocking switch. No such reverse-blocking requirement was established in this scope.

## Layout / passive follow-up, not proven failures

U1 center is (42.164,153.924) on B.Cu; C1 (38.735,159.195), C2 (41.275,160.147), C3 (40.894,157.734) are same-side input bypass parts. U1-to-C1/C2 center separations are about 6.3mm, C3 about 4.0mm. TI section 7.4 calls for minimizing input-capacitor loop impedance and sufficiently wide VIN/GND. These separations make U1 hot-loop inspection worthwhile, but center distance alone cannot prove excessive loop inductance: review actual pad-to-pad path, return plane/vias and images before elevating it. Do not use the analyzer's proximity entries that share GND only as real decoupling evidence.

L1's footprint alone does not establish a current rating. Select an actual 6.8uH MPN with saturation and thermal current validated against peak current and intended load; U1's high-side current limit spans 4–6A, not a universal 3A peak. L2/L3/L4 likewise require explicit 4.7uH MPNs and suitable saturation/DCR; LN2115 current limit is 800mA typical, 1A LX absolute maximum. D3/D4/D5 are labeled PS14 in D_SOD-123; final exact vendor/part datasheets are needed for reverse-voltage and current verification.

## Source pointers

- TI TPS54302 manufacturer PDF: https://www.ti.com/lit/ds/symlink/tps54302.pdf (local sources/TPS54302.pdf and .txt).
- NATLINEAR LN2115 manufacturer PDF mirrored by distributor: https://wmsc.lcsc.com/wmsc/upload/file/pdf/v2/lcsc/2204251600_NATLINEAR-LN2115B025MR-G_C3007994.pdf (local sources/LN2115B025MR-G.pdf and .txt).
- AOS AO3401A manufacturer PDF: https://www.aosmd.com/pdfs/datasheet/AO3401A.pdf (local sources/AO3401A.pdf and .txt).
- Microne ME6206 family V18 manufacturer PDF mirrored by distributor: https://datasheet.lcsc.com/lcsc/1912111437_MICRONE-Nanjing-Micro-One-Elec-ME6206A15M3G_C236711.pdf ; browser read succeeded (14 pages); local download returned 403. Pinout p2, A28 table p5. Filename is another family voltage, but the PDF contains the A28-specific table.
