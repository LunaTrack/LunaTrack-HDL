# GPIO28 correction and SDA relocation — 2026-09-13

Scope: PCB/schematic connectivity and local native DRC, not FPGA or firmware mapping. No design source, board.ve, RTL or build output was modified and no FPGA build was run.

## Results

- `/C5_BOOT` now connects U5 pad15/GPIO28, SW4 pin1 and R46=47 kΩ. R46 connects to +3V3 and SW4 pin2 to GND. U5 pad18/GPIO27 is unconnected externally. This implements the intended GPIO28-low recovery-button wiring, superseding the previous wrong-pin finding. Hardware boot testing remains pending.
- `I2C.SDA` now connects U6 pad34, U19 pin15/SDA, TP17 and R26 (pull-up to +3V3). U6 pad32 is marked unconnected. PCB pad assignments agree with the native schematic XML netlist.
- User-designated physical pin authority `eda/AG32VH407VGT6_Pinout.csv` identifies LQFP100 pad34 as PIN_34_ADC_IN15 and pad32 as PIN_32_ADC_IN7. No power/ground pin substitution or duplicate SDA connection was found in these scoped checks. This is not a qualification of future firmware/peripheral-mux configuration.
- User moved SDA because pin32 is damaged on an existing LQFP breakout module. The pin change is intentional. Updating board.ve/software mapping and rebuilding FPGA logic is explicitly deferred to the user; do not automatically reconcile or rebuild it in another PCB session.

## Zone refill needed

Native DRC on the saved fills reported 38 violations: 4 known D2 copper-edge errors, 21 silk/text warnings, and 13 additional track/via-to-zone clearance/hole-clearance errors around the changed C5_BOOT/SDA routing. These were stale zone-fill artifacts.

Refilling a separate copy with KiCad's native zone filler and rerunning DRC/parity produced **4 known D2 errors, 21 silk/text warnings, 0 unconnected items and 0 schematic-parity issues**. All 13 new errors disappeared without changing routing or rules. Refill zones and save the live PCB before final DRC/export. The source board was not overwritten by the review copy.

## Evidence and limits

Inputs, native XML netlist, original and refilled DRC JSON and the refilled disposable copy are beside this report. The current checks close the two requested connectivity changes; they do not renew the whole-board electrical, thermal, PWM, component or manufacturing review. No generic full analyzer suite or new simulation was necessary for this limited pin relocation check.

- Saved PCB SHA-256: `76470d857b66a0b53d725e81539db4b073309fcdd19eb5a8d44aacc311d6162f`
- Schematic SHA-256: `a8e0cb49791a5781694840dd7ac4932d661da253864171cbdfa317843ee12704`

Confidence: high for observed native connectivity and stale-fill resolution; no hardware operation or future pin-mux implementation result is claimed.
