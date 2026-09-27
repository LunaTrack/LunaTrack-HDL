# Existing Sub-PCB — Legacy Reference and Optional Bench Fixture

The active production target is now the all-in-one main PCB (option 2). This
file no longer defines a required production inter-board interface. It records
the manufactured board so it is not accidentally treated as a clean reference
design, and it provides constraints if the board is temporarily used to inject
power or exercise legacy LED wiring during development.

## Confirmed from the supplied schematic and photographs

- The populated sub PCB is the USB-C power/front-panel board. It exposes raw USB 5 V and a regulated 3.3 V rail, has a switch, one WS2812 status LED, and two IR-light channels labelled PWM_E and PWM_F.
- The Freenove ESP32-S3-CAM footprint/module is obsolete and is not part of the new main-board schematic.
- The original two LED switches use 8205S devices. They were selected as an expedient low-side switching solution and are not the final LED-driver design.
- The GC0308 camera flex is electrically compatible with the ESP32-CAM camera interface, but its physical pin order is reversed relative to the intended connector orientation. A direct main-board FFC solution is preferred over a separate Type-B reversal cable if connector contact side and trace mapping are verified.

## Production-board decision

The production main PCB owns USB/power entry, both final LED current-control
paths, front-panel/service functions, and the AG32/C5/camera system. Each LED
channel shall have a reviewed current-control circuit, gate pulldown or
equivalent default-off behavior, and a hardware-defined maximum current. Eye
illumination remains disabled until the separate optical-safety gate passes.

Do not copy the old sub-PCB's 8205S paths, tied LED topology, USB protection omissions,
or switch-current arrangement into the production board. Do not short an unknown
8205S footprint: its pads include control and power nodes, and an incorrect
bridge could short 5 V to ground or defeat current limiting.

## Optional bench-fixture checks

These checks are useful only if the old board is used temporarily as a bench
fixture. They are not blockers for the new-board schematic:

With USB disconnected and all legacy 8205S devices removed or isolated:

| Check | Record |
| --- | --- |
| Each eye-LED connector pin | Which 8205S pad, test pad, and labelled net it reaches |
| Each face-LED connector pin | Which 8205S pad, test pad, and labelled net it reaches |
| PWM_E and PWM_F input/test pads | Their legacy FET gate/control node only |
| LED positive supply | Whether it reaches raw 5 V directly and any series resistance |
| Shared LED return | Whether eye and face channels are independent |
| Sub-PCB 3.3 V and raw 5 V | Exact inter-board pads/connectors and measured unloaded voltage |
| WS2812 DIN, 5 V, and ground | Accessible pads and level-shifting requirement if its supply is 5 V |

Do not define production bypass links from this legacy map. Keep all legacy PWM
gate nets disconnected unless a temporary, current-limited bench experiment
explicitly requires them.

## Camera connector release rule

Before committing the camera connector footprint, photograph both FPC faces with pin 1 marked and record: pin count, pitch, exposed-contact side, flex thickness/stiffener thickness, and the complete ESP32-CAM-compatible signal map. The KiCad symbol must name every DVP, SCCB, XCLK, reset, and power pin; the footprint orientation must then be checked against a physical camera before PCB release.
