# First Power-up Checklist

1. Inspect assembly, polarity, bridges, USB/power entry, antenna, and all
   connector orientations.
2. Physically disconnect cameras/IR (LN2115 CE-low does not ensure zero eye
   current), check rails for low-resistance faults, and verify
   the onboard power tree. If bench injection is used, record the injected
   rail and isolate the onboard converter as documented.
3. Apply power through the current-limit option; record rails, input current, both reset/boot states, and thermal anomalies.
4. Verify both debug/recovery interfaces before application firmware. GPIO28
   recovery access must first be implemented. Start AG32 SWD around 100–500 kHz
   with a short ground-referenced cable; C5 must release SWD pins while the
   external probe owns the bus. Test C5 programming and SWDIO turnaround separately.
5. Verify UART diagnostics, XCLK, then SCCB enumeration one camera at a time. Do not enable eye IR.
6. Bring up UART control, QIO READY/descriptor behavior, one-camera records, then three-camera streaming.
7. Archive PC diagnostics and firmware counters for every test.
8. If QIO/XCLK/DVP integrity cannot be localized with built-in evidence, obtain temporary measurement access before changing the design.

## Measurements to retain from this review

- Dedicated-supply and PC-USB startup current, inrush, cable/load voltage drop,
  and recovery-mode load. Do not combine bench injection and PC USB without
  documented isolation/backfeed handling.
- U19 input/output voltage, aggregate camera startup/peak current and temperature
  while adding cameras one by one; verify 2.8 V SCCB levels and camera DVP levels.
- LN2115 output capacitance behavior, startup/OVP under appropriate controlled
  conditions, current setting and passive/discharge behavior. Normal eyes-on
  intent does not qualify optical exposure; keep initial testing non-exposing.
- Crystal frequency through a buffered observation where practical; actual
  camera clock/data and QIO behavior. PCLK shunt footprints were deliberately
  removed, so do not populate a historical DNP BOM or assume copied 15 pF loads.
