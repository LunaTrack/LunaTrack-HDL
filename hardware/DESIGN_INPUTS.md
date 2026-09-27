# Main Board Design Inputs

## Remaining input evidence before release

- User identifies a Chinese GC0308 module with a known pin map and one 2.8 V supply. Exact module photographs/dimensions, IO voltage limits/current, XCLK/DVP timing and reset/power-down behavior remain evidence gaps. Downstream SCCB pull-ups are now +2V8. The supplied module uses an ESP32-CAM-compatible FPC signal order but presents the flex in the reverse physical orientation; final connector contact side, pin count, pitch, and pin-1 mapping must be verified before choosing the KiCad footprint.
- ESP32-C5-WROOM-1U datasheet/revision, footprint, U.FL antenna orientation/selection, RF keep-out, and supply-current envelope.
- AG32VH407VGT6 package/footprint/reference circuit, decoupling, boot/debug requirements, and all rails.
- Existing sub-PCB information is retained only as legacy/bench-fixture data:
  raw USB 5 V, a regulated 3.3 V rail, WS2812 status LED, and legacy
  PWM_E/PWM_F paths. Its connector continuity and regulator capability are not
  production inputs for option 2.
- Enclosure, camera placement, cables, connector access, and mounting-hole coordinates.

## Frozen interface intent

- Option 2 is the active target: USB/power entry, protection, conversion,
  front-panel/service, and LED drivers are local to the single main PCB.
- The external `+3V3`/`+5V` points currently present in the schematic are
  provisional bench-injection points. They must not be mistaken for the old
  sub-PCB dependency.
- If option 3 becomes necessary, the possible region-to-region connector must
  carry only explicitly documented power, ground, LED-control, and service
  signals. It must not be a last-minute substitute for current limiting or
  protection.
- AG32 QIO uses PIN_51–56; UART1 uses PIN_40/PIN_42; C5 READY uses PIN_44; PIN_88 feeds one external three-output XCLK buffer.
- Three identical GC0308 SCCB buses use a TCA9548A-class mux subject to voltage compatibility.
- The C5-WROOM-1U U.FL path follows the selected antenna/module RF keep-out rules.
- DNP PCLK shunt footprints were removed by user decision on 2026-09-13.
  Do not reinstate the earlier mandatory tuning-footprint provision.
- Standard six-layer stackup retained; In2.Cu ground under In3.Cu fast buses
  and targeted return vias replace the rejected custom-stackup proposal.
- Dedicated USB supply normally; PC power for debug/update. Define permissible
  loading from startup and recovery, not just application steady state.

## Reserved now

- C5-to-AG32 SWD and external debug paths are routed. C5 GPIO28 recovery access
  was agreed but remains unimplemented; verify boot/reset/recovery on hardware.
- Four series LEDs per eye, normally on with device power. CE is not a physical
  disconnect. Current/thermal/optical qualification remains open; disconnect eye
  assemblies during initial electrical bring-up.
- The selected switching-inductor candidates and their operating assumptions
  are recorded in `PCB_COMPONENT_AND_SIGNAL_DECISIONS.md`; final rail and
  enclosure thermal budgets remain release blockers.

## Board-strategy fallback inputs

- Maximum single-board outline, enclosure clearance, mounting holes, camera
  positions, cable exits, and antenna keep-out must be known before deciding
  whether option 2 fits.
- If option 3 is selected, define a straight post-delivery cut corridor with
  no components, copper, vias, or required traces, plus a real harness or
  connector pinout. Do not put V-cuts, tabs, mouse-bites, milling slots, or
  separation drill patterns in the fabrication files unless the order is
  intentionally changed to a separated panel.
