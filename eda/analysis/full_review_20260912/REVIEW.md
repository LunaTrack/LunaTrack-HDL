# Main PCB review — 2026-09-13

> Historical snapshot: read the [current decision record](../../../hardware/PCB_COMPONENT_AND_SIGNAL_DECISIONS.md)
> and [final return-path check](../return_path_final_20260913/REVIEW.md) before acting.
> Later decisions reject custom stackup, remove PCLK DNP shunts, accept eyes-on-with-device
> operation, update SCCB/capacitors/crystal, and close the plane/stitching findings.
> Other unresolved electrical/manufacturing items remain open. Do not use this snapshot
> or any trial board as the current design source.

**Subsequent assessment:** [Component and stackup follow-up](D:/_esp32/facial_v2_hdl/eda/analysis/full_review_20260912/FOLLOWUP.md) identifies a published thick-center six-layer stackup that may preserve the existing routing, clarifies the crystal load calculation, and records the user's selected eye emitters and intended fixes. Read that addendum before acting on the original routing recommendation below.

**Disposition: finish the electrical and layout items below before ordering. Keep six layers; a four-layer redesign is not warranted by this review.** The board is internally connected and the checked main IC mappings have no identified pin-swap defect. It is not yet a qualified fabrication/assembly release. The most important work is eye-driver shutdown, capacitor qualification, camera voltage domains, reference-plane continuity, and recovery access.

This report supersedes the interim chat summary. No schematic, PCB, project settings, or RTL were edited. Generated files are review evidence only. The reviewed working tree is dirty; commit `87ad43c150c01370ce544a23bcb7761063c5d074` alone does not identify this design. Source SHA-256 hashes are in [final_checks.json](D:/_esp32/facial_v2_hdl/eda/analysis/full_review_20260912/final_checks.json).

## Accepted design context

- User specifies four LEDs in series per eye. The precise eye-emitter MPN/I-V limits remain unspecified.
- Normal operation uses a dedicated USB supply. A PC USB port will power debugging and firmware updates.
- User knows the camera pin map: a Chinese GC0308 module with mostly OV-compatible flex order and **one 2.8 V supply**. An internal module schematic, IO limits and current specification are unavailable.
- Current main-board power conversion is onboard. Older sub-board power assumptions in memory are superseded by `hardware/DESIGN_INPUTS.md` and the current schematic.
- Passive BOM selection is intentionally unfinished. Several active parts and inductor candidates already have identities in Value, LCSC, or the hardware decision record, despite empty dedicated MPN fields.

## Prior-review delta and corrections

The PCB analyzer was repeated because the board save timestamp postdated the original analysis. `pcb_current.json` and `pcb.json` are identical. Fresh native DRC gives the same 24 violations. The earlier schematic delta in `delta_schematic.json` compares an older inductor-selection snapshot: 170 to 171 components and 166 to 168 nets; its 170 change records are not 170 defects or resolved findings.

Corrections to the interim interpretation:

1. D2 errors concern its **own reverse-mount cutout**, not the outer perimeter. Moving the entire footprint does not change its pad-to-cutout distance. D2 uses the standard `LED_SMD:LED_SK6812MINI-E_3.2x2.8mm_P1.5mm_ReverseMount` footprint. USB-C produces no current DRC error.
2. Zero dedicated MPN fields is a metadata count, not evidence that every part is unselected. L1 `ZNR6045ST6R8M` and L2–L4 `ZEMS252012-4R7M` are already candidate decisions in `hardware/PCB_COMPONENT_AND_SIGNAL_DECISIONS.md`.
3. C5 can use native USB automatic download. Missing GPIO28 access is a hardware-recovery gap, not a universal inability to flash or boot.
4. Thermal and EMC scores are not board acceptance evidence. Coverage and false positives make their aggregate scores unsuitable here.
5. Gerber review was previously absent. Review-only exports and a Gerber/drill analysis are now included.

## Priority findings

Confidence below describes the evidence for the stated observation. Conditional damage, timing, or off-state behavior is not a measured outcome.

| Priority | Finding and evidence | Required action / confidence |
|---|---|---|
| Before ordering | **Eye shutdown is not a disconnect.** U14/U20 CE pulldowns exist, but VBUS → L3/L4 → D4/D5 → four-series eye LEDs → R28/R44 → GND remains a passive path. | Provide a default-off hardware disconnect if zero-current shutdown is required. Four LEDs do not alone prove no conduction. High confidence topology; actual current conditional on emitter curves. |
| Before BOM/footprint lock | **Boost output capacitors are unqualified.** C35/C39/C49 are 10 µF 0603, each paralleled by 100 nF C37/C41/C51. LN2115 p5 calls for >10 µF output capacitance; OVP maximum is 25 V. | Select effective capacitance at operating bias and adequate open-load/transient voltage margin for **both** capacitors in each pair. Larger/parallel parts may be necessary. High confidence nominal values; exact parts not qualified. |
| Before ordering | **Camera SCCB pullups are 3.3 V.** R27/R30, R33/R36, R37/R38 are 4.7 kΩ to +3V3 while the module supply is +2V8. | In the absence of 3.3 V tolerance evidence, put the downstream pullups on +2V8 and review mux translation. Check camera VOH/AG32 VIH separately. High confidence connectivity; damage risk conditional. |
| Before routing freeze | **Critical In3.Cu routes cross nearby split power copper.** USB, PCLK0 and QIO run over multiple In2.Cu domains. In3 is 0.10 mm from In2 and 0.535 mm from In4 GND. | Prefer continuous nearby GND reference; reroute critical segments onto suitable outer layers or redistribute planes. Add nearby GND return vias at signal transitions. High confidence geometry; SI impact not measured. |
| Before ordering | **C5 recovery strap has no routed access.** U5 GPIO28/pad15 is NC; GPIO27/pad18 also NC with its internal pull-up. | Add a GPIO28 test pad or normally released BOOT button; hold it low across EN reset and retain GPIO27 high for USB/UART joint download. High confidence serviceability gap. |
| Before release | **Dedicated-supply and PC-debug budgets are not closed.** Only Rd resistors are present on CC; no CC current-advertisement measurement was found. U1 minimum operating VIN is 4.5 V. | Define PC mode from startup, including safe firmware recovery, Wi-Fi/LED/camera loading, inrush, cable drop and permitted current. Confirm dedicated supply/cable capacity. Medium confidence system risk; not a proven brownout. |
| Before ordering, if tuning provision retained | **DNP PCLK capacitors are away from AG32.** Signal-pad distances: C46 28.091 mm, C47 29.425 mm, C57 20.554 mm. | Move to AG32 receiver inputs with short GND connections, matching recorded intent. Keep DNP. High confidence placement; no present 15 pF loading defect while unpopulated. |
| Before BOM lock | **X1 identity conflicts.** Value says CL=12 pF; imported identity/description says 9 pF. C18=C32=12 pF. L1 is on a Bourns-named footprint despite a different manufacturer candidate. | Resolve crystal CL/ESR/drive and load capacitors; compare actual inductor land patterns and exact package suffixes. High confidence metadata mismatch; no proven oscillator or inductor footprint failure. |
| Before assembly order | **Via-in-pad process and tooling must be deliberate.** 204 analyzer-reported via/pad overlaps, 337 total 0.45/0.30 mm vias, no explicit fiducials. | Use filled/capped via-in-pad processing and an agreed fiducial/tooling strategy. Do not treat ordinary tenting as equivalent. High confidence geometry; assembly risk depends on process. |

### Eye-driver and capacitor reasoning

CE disables switching; it does not interrupt the external diode path. A useful illustrative envelope is:

`I_off ≈ max(0, VBUS − Vdiode − ΣVLED) / 25 Ω`

With **assumed**, not measured, values of 5.25 V, 0.20 V and four 1.20 V LED drops, this gives 10 mA. Actual LEDs require their nonlinear I-V curve, temperature limits and residual-capacitor discharge to determine the result. The example demonstrates why a fixed LED count is not a shutdown guarantee. A disconnect must tolerate the boosted node if placed on the output side. A supply-side switch also needs its stored-energy discharge behavior assessed. Existing optical enablement requirements remain open; this review provides no optical-safety acceptance.

LN2115 has 20/22.5/25 V minimum/typical/maximum OVP thresholds. An unplugged eye assembly can drive the output to OVP even though normal four-LED voltage is much lower. A 6.3 V or 10 V capacitor chosen merely because the normal string is low voltage is inappropriate at that node. A 35/50 V class is a starting point for voltage margin, not a selected replacement; effective capacitance and package feasibility still need vendor curves. Nominal 10.1 µF does not demonstrate >10 µF after tolerances and bias.

Source: [LN2115 manufacturer sheet, pp3 and 5](https://wmsc.lcsc.com/wmsc/upload/file/pdf/v2/lcsc/2204251600_NATLINEAR-LN2115B025MR-G_C3007994.pdf). Calculations: [final_checks.py](D:/_esp32/facial_v2_hdl/eda/analysis/full_review_20260912/final_checks.py). Detailed scope: [power_review.md](D:/_esp32/facial_v2_hdl/eda/analysis/full_review_20260912/power_review.md).

## Six-layer layout and signal review

| Physical layer | KiCad name | Current use |
|---|---|---|
| 1 | F.Cu | Signals and local copper |
| 2 | In1.Cu | Ground plane |
| 3 | In2.Cu | Power domains and some tracks |
| 4 | In3.Cu | Signals and copper |
| 5 | In4.Cu | Ground plane |
| 6 | B.Cu | Signals, components and local copper |

Outer signals have nearby ground at the recorded 0.10 mm dielectric spacing. The internal L4 routes are much closer to split L3 power than to L5 ground. L5 still contributes a return path: these signals are not electrically disconnected. The problem is reference changes and current detours. Adding GND vias alone does not remove a split power reference under a long internal segment.

![Native signal routes over nearby power copper](D:/_esp32/facial_v2_hdl/eda/analysis/full_review_20260912/return_paths.png)

The native measurements show a QIO SCK transition at (79.3777,154.0764) mm with the nearest GND via 8.342 mm away. This is nearest-via geometry, not a computed return-loop inductance. PCLK0 crossings also warrant cleanup. Avoid adding length-matching serpentines merely to equalize three independent camera clocks; prioritize reference continuity, clock/data timing and the actual cable.

USB `/D+` and `/D-` main nets contain 60.844 and 61.589 mm of track. Including connector branches and chip-side series-resistor nets gives 67.509 and 68.361 mm of copper sums, respectively, with two signal vias per polarity. These sums include branches and exclude package internals: they are not exact connector-to-die propagation lengths or a compliance test. The 0.745 mm main-net difference is not the principal concern; impedance and reference continuity remain unproven. The saved stackup uses generic FR4 epsilon_r=4.5, 35 µm copper and `dielectric_constraints=no`. This metadata is not proof of an ordered fabricator stackup.

Use the fabricator's actual stackup to determine USB width/spacing. Espressif specifies 90 Ω ±10%, parallel equal-length routing, minimized transitions, ground-return vias at transitions, and a continuous reference. [ESP32-C5 layout guide](https://docs.espressif.com/projects/esp-hardware-design-guidelines/en/latest/esp32c5/pcb-layout-design.html)

U1/U10/U14/U20 have GND vias at their GND pad centers; U2's GND via is 0.029 mm from pad center. Therefore a blanket “missing local ground vias on the ICs” claim is false. U1 input caps are several millimetres away; compacting its VIN/input-cap loop is worthwhile, but center separation alone does not establish unstable operation. Ground return and switch-loop copper require attention together.

## Electrical checks and power tree

`USB VBUS_RAW → Q1 → VBUS → U1/L1 → +3V3 → FB1 → VDD_AG32`

`+3V3 → U19 → +2V8 → three cameras + clock-buffer output domain`

`VBUS → U10/U14/U20 + L2/L3/L4 → face / eye0 / eye1 LED strings`

- U1 TPS54302 pins and BOOT/SW/FB wiring are internally consistent with its named family. R2=100 kΩ, R5=22.1 kΩ gives `0.596 × (1+100/22.1) = 3.293 V`; 6.8 µH, 47 pF feedforward and 100 nF bootstrap agree with the 3.3 V application values. Nominal C6+C7+C8 is 66 µF; effective values are not yet qualified. [TI TPS54302](https://www.ti.com/lit/ds/symlink/tps54302.pdf)
- The ME6206 A28 family table supports the pin-map comparison but does not prove three-camera capacity. At 200 mA it lists up to 400 mV dropout at its specified test conditions; the headline 300 mA condition has more input headroom than this board. Total camera startup/peak load and temperature behavior remain open. [Microne family sheet](https://datasheet.lcsc.com/lcsc/1912111437_MICRONE-Nanjing-Micro-One-Elec-ME6206A15M3G_C236711.pdf)
- R23=12.5 Ω sets nominal face current to 20 mA; R28/R44=25 Ω set eye currents to 10 mA. Normal sense dissipation is 5 mW / 2.5 mW. Ordinary 0603 power capability is adequate here, subject to actual part tolerance and fault conditions.
- L1's recorded 3.3 A thermal/4.3 A saturation candidate needs actual load/temperature acceptance. At 3 A and 40 mΩ maximum DCR, winding loss alone is 0.36 W. L2–L4 have a documented 1.8 A/2.4 A candidate, which is a more comfortable nominal margin against the LN2115 switch limit. Manufacturer land patterns still need binding to these footprints.
- U3 CC1/CC2 have separate 5.1 kΩ Rd resistors; both USB connector polarities route to the corresponding data lines. U2 USBLC6-2SC6 pin1↔6 and pin3↔4 channels, pin2 GND and pin5 VBUS_RAW match the ST diagram. Low-capacitance protection is present; system ESD performance is not tested. [ST USBLC6-2, p1 and layout discussion](https://www.st.com/resource/en/datasheet/usblc6-2.pdf)
- Q1 is a single PMOS power switch. Its orientation supports the intended input-to-load off state; it is not back-to-back reverse-current isolation. Bench-injecting a powered rail while a PC is attached therefore needs an explicit backfeed analysis.
- VBUS_RAW has nominal C9+C10=4.8 µF. The switched VBUS domain includes at least C1+C2+C3=20.1 µF plus other bypass/load paths. A hard PMOS switch and downstream regulator soft-start do not independently establish acceptable USB hot-plug inrush.
- A dedicated supply does not automatically qualify PC mode. If the device uses enhanced Type-C current, the sink must observe the source's advertisement. Rd alone identifies attachment. Keep PC debugging within a defined supported power mode, including startup/recovery, or implement appropriate source-current detection/load control. [USB-IF Type-C functional requirements, §4.6.2.1](https://www.usb.org/sites/default/files/USB%20Type%20C%20Functional%20Test%20Specification%202021%2005%2020.pdf)
- U4's AHCT input family is suitable for 3.3 V logic driving a 5 V status LED buffer; OE is grounded. The assigned SC-70 footprint requires the appropriate five-pin package suffix, not an arbitrary AHCT1G125 package. Its input reset state may produce status-LED glitches; this is not an eye-driver function.
- U15 dual rails and three clock outputs, U18 address straps/reset pullup, U5 supplies/EN, and U6 package supply/ground pins have no identified mapping error in the scoped comparisons. AG32 digital camera/QIO/UART/READY assignments match the source map in the digital supplement. Timing at real cable/module loads remains unmeasured.
- JP3 intentionally remains an open bridge between AG32 pins15/35. Embedded HyperRAM requires closure; no current HyperRAM usage was found. This is a future assembly requirement, not a current streaming blocker.
- C18 and C32 produce 6 pF series equivalent before stray capacitance. This can be plausible for a 9 pF crystal; a label disagreement alone does not prove wrong load capacitors.
- C5 default SPI boot is supported by internal straps; native USB auto-download can work. Hardware GPIO28 access is still needed for dependable recovery if USB is disabled or repurposed. [Espressif USB Serial/JTAG](https://docs.espressif.com/projects/esp-idf/en/v5.4.2/esp32c5/api-guides/usb-serial-jtag-console.html), [C5 boot selection](https://docs.espressif.com/projects/esptool/en/latest/esp32c5/advanced-topics/boot-mode-selection.html)

## DRC, assembly and manufacturing

**Fresh native DRC:** 4 errors, 20 warnings, 0 unconnected items, 0 schematic-parity issues. The four D2 cutout clearances are 0.3500, 0.2467, 0.3154 and 0.3500 mm against the local 0.5000 mm rule. They exceed JLC's published 0.2 mm routed-edge/slot criterion. A narrow D2 exception is supportable; verify cutout fit and retain its dimensions. The 20 silkscreen warnings are accepted as intentional by the user, with the practical consequence that tiny labels may be poorly legible. [JLCPCB capabilities](https://jlcpcb.com/capabilities/pcb-capabilities)

All 337 vias are 0.45 mm diameter / 0.30 mm drill, giving 0.075 mm nominal radial annular ring. The generic IPC/default “challenging DFM” result is not a JLC-specific rejection. JLC currently lists filled/capped via-in-pad as default for boards with at least six layers. Retain that process in the order; unfilled holes under solder paste pose a different assembly risk. Surface finish remains `None` in the project and is not an order selection.

No explicit fiducials are in the design. Arrange panel/board fiducials and tooling with the assembler. The 44 front / 127 back component placements require a deliberate double-sided assembly process. Connector mating direction, four-series eye wiring, camera flex orientation, mounting retention, enclosure clearances, and U.FL cable/antenna placement need physical evidence. WROOM-1U uses an external antenna: do not apply a PCB-antenna keepout rule blindly to its entire module body.

Review-only Gerbers contain 13 layers and separate PTH/NPTH drill files with 345 drill hits. The analyzer finds all expected layers and no alignment issue. D2 footprint-internal Edge.Cuts are present in native DRC/export; the PCB analyzer's top-level rectangle summary alone does not describe the full milled outline. These files are not a production release or assembly rotation/MPN approval.

## Coverage, false positives and limits

171 footprints on 80 × 45 mm, 1.6 mm board; 1,265 track segments; 337 vias; 34 zones; 168 nets. [Component coverage](D:/_esp32/facial_v2_hdl/eda/analysis/full_review_20260912/component_coverage.md) accounts for every reference. Native comparison checked 596 net-bearing pad instances with zero mismatches; ten slash-escaped net names needed normalization. This proves internal agreement, not every physical part's pin identity.

| Analysis | Status / practical limit |
|---|---|
| Schematic analyzer | Completed; native netlist comparisons and targeted raw checks supplement heuristics. |
| PCB full + proximity | Completed; repeated current PCB analysis identical to original snapshot. |
| Native ERC | 0 errors, 134 warnings: 133 pin-to-pin warnings dominated by imported unspecified pin types; one tiny unconnected wire endpoint. Remove the stray segment and deliberately resolve/waive symbol metadata warnings. |
| Native DRC + refill + parity | Repeated 2026-09-13; results above. |
| Cross-analysis / EMC | Completed; plane/reference risks retained, aggregate EMC score rejected as acceptance evidence. No emissions test performed. |
| Thermal | Run at 40 °C ambient, but only U1 assessed; tool estimate ~77.8 °C junction. It does not cover AG32/C5/LN2115/inductor/camera system heat. |
| SPICE | Not run: no ngspice/LTspice/Xyce found by the available simulator check. No transient or loop-stability result claimed. |
| Gerber/drill | Newly exported for review and analyzed; layers complete/aligned. No production BOM/CPL or assembly-rotation validation. |
| Lifecycle | LCSC-only attempt checked zero parts; no meaningful lifecycle/stock conclusion. Repeat after BOM identity normalization. |
| Datasheets | Partial manufacturer-family PDFs in `sources/`; no complete project datasheet/MPN binding. For final procurement variants, pin/electrical/regulator findings remain **consistency only**. No all-parts electrical qualification is claimed. |
| Evidence gate | 10 findings accepted, one with partial machine citation checking, zero quarantined. This validates evidence structure/anchors, not circuit correctness or hardware behavior. |

Rejected/downgraded analyzer findings:

- LED references U9/U11/U12/U13 classified as ICs produce spurious decoupling complaints.
- FPC1 classified as a fuse is a reference-name error; there is no fuse implied by that reference.
- LED sense-return domains are intentional current-sense nodes, not accidental disconnected grounds.
- “Adjacent signal layers” flags treat plane-only layers as signals and overstate the stackup problem. Actual split-reference crossings remain relevant.
- Thermal-via counts for camera connectors are not exposed-pad IC requirements.
- Front paste/copper flash ratio warning counts vias and test copper alongside SMD pads. It does not establish missing stencil apertures.
- Generic board-edge component proximity and via annular-ring heuristics need actual assembler/fabricator criteria, not automatic elevation to board failure.
- Generic test-point percentage is not a good adequacy metric. Twenty-four test points exist; the important missing service access is C5 GPIO28.
- Nominal PDN anti-resonance and board thermal scores use insufficient part/load information to establish a pass or failure.

## Recommended closure order

1. Resolve eye-driver true shutdown and output capacitor requirements; these may change copper/footprints.
2. Put camera-side SCCB voltage on a supported basis, and define source/PC power budgets including camera peaks.
3. Add C5 recovery access, relocate retained PCLK tuning pads, and improve USB/QIO/PCLK references and transition stitching.
4. Bind actual capacitor/resistor/inductor/crystal/package MPNs, validate land patterns, and settle filled-via/stackup/finish/assembly details.
5. Rerun ERC/DRC and review final generated Gerbers/BOM/CPL against those exact parts. Confirm camera/flex/enclosure fit. Hardware bring-up then validates power transients, timing and thermal behavior.

The present review is complete within the available source evidence. Fabrication readiness remains open for the specific items above; their absence is not replaced by ERC/DRC passing or an imported-footprint provenance claim.
