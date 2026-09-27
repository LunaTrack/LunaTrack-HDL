# USB differential-impedance check

Date: 2026-09-15

## Geometry extracted from the current PCB

- `/D+` and `/D-` are now 0.15 mm wide on In3.Cu (JLC L4) and 0.16 mm wide on B.Cu (JLC L6).
- The long parallel sections have 0.45 mm center-to-center spacing. The In3 edge-to-edge gap is 0.30 mm (11.81 mil); the B.Cu edge-to-edge gap is 0.29 mm (11.42 mil).
- In3 length is 31.547 mm per net.
- B.Cu length is 29.236 mm for D+ and 29.982 mm for D-.
- Total routed lengths are 60.783 mm (D+) and 61.529 mm (D-), a 0.746 mm mismatch.
- There are two layer transitions per net. The geometry check reports 96.4% GND coverage on In3 for both USB nets; the remaining samples are mainly via/plane-clearance geometry.
- After the 22 ohm series resistors R13/R14, the short ESP32-side USB sections remain on B.Cu at 0.20 mm width and are about 2 mm long; they are widely separated near the resistor/ESP32 escape and are not the dominant impedance section.

## JLC browser-calculator results

The JLCPCB browser calculator was run with rigid 6-layer, 1.6 mm, 0.5 oz inner copper, 1 oz outer copper, explicitly selecting the **JLC06161H-3313** tab (not 3313A), non-coplanar differential pair, and the measured conductor gaps.

- L4/In3, reference above L3 and below L5: at 11.81 mil spacing, 90 ohm requires 6.16 mil (0.156 mm), while 92 ohm requires 5.88 mil (0.149 mm). The current 5.906 mil (0.15 mm) trace is approximately **91.8 ohm**.
- L6/B.Cu, reference above L5: at 11.42 mil spacing, 90 ohm requires 6.62 mil (0.168 mm), while 92 ohm requires 6.19 mil (0.157 mm). The current 6.299 mil (0.16 mm) trace is approximately **91.5 ohm**.

JLC's current user guide says its calculator assumes Nan Ya NP-155F for 4–8-layer calculations. The selected NP-140F datasheet reports a lower 1 GHz permittivity range of approximately 4.0–4.2. The NP-140F correction should move these results only a few percent; the current geometry is therefore plausibly in the low-to-mid 90 ohm range rather than being materially below 90 ohm. JLC's final field solver remains authoritative for the actual pressed board.

## Assessment

The updated pair is now a good nominal 90-ohm design on the correct 3313 stackup. Both layer sections calculate near 92 ohm before the NP-140F correction, comfortably inside a 90 ohm ±10% target. The mixed In2 reference region and two layer transitions still add local variation.

This is a USB 2.0 full-speed ESP32-C5 connection, not a 480 Mbps high-speed PHY. For a short approximately 62 mm route with 22 ohm series resistors and ESD protection, the present geometry is likely usable for a prototype and is not an automatic board-fabrication blocker. It should not be documented as a verified 90-ohm pair, however.

The current 0.15 mm In3 and 0.16 mm B.Cu widths are the appropriate layer-specific choice. Because the two layers have different reference distances, one common width would not make both sections exactly 90 ohm.
