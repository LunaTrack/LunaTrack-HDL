# Main PCB Design Brief — Routed Board Baseline

**Updated:** 2026-09-13 (Asia/Seoul). The schematic and six-layer PCB are routed
and have undergone a full review followed by ground-reference/stitching cleanup.
This is not fabrication approval. Read [PCB_COMPONENT_AND_SIGNAL_DECISIONS.md](PCB_COMPONENT_AND_SIGNAL_DECISIONS.md)
for current decisions, implementation status, exact review hashes and evidence.
It supersedes older capture assumptions; do not restart settled topology choices.

## Product partition and board strategy

- The active target is **option 2: one all-in-one six-layer PCB**. It contains
  power entry/protection, power conversion, front-panel/service circuitry,
  IR current drivers, the bare AG32VH407VGT6, ESP32-C5-WROOM-1U, three GC0308
  camera interfaces, capture transport, and camera-control circuitry.
- The obsolete Freenove ESP32-S3-CAM module is not used. The manufactured
  sub-PCB is legacy hardware and is not required for the production-intent
  design.
- The KiCad schematic remains one design regardless of the board strategy.
  Organize it into functional blocks so that option 3 can be selected later
  without starting a second schematic.
- **Option 3 fallback:** if the all-in-one floorplan cannot satisfy enclosure,
  connector, antenna, or routing constraints, place two electrically distinct
  regions inside one rectangular fabrication outline and separate them after
  delivery. Reserve a component/copper-free corridor and a possible
  inter-region harness interface, but do not add fabrication separation
  features until that fallback is explicitly chosen.
- The main PCB is being designed in KiCad 10 under `eda/`. KiCad source files,
  rather than Gerbers, are the source of truth.

## Power architecture — option 2 target

```text
USB VBUS_RAW → Q1 → VBUS → TPS54302/L1 → +3V3 → AG32/C5 and support circuits
                                           └→ ME6206 A28 → +2V8 cameras/output domain
VBUS → three LN2115 boost channels → face / eye0 / eye1 LED strings
```

- Dedicated USB supply in normal use; PC USB during debugging and updates.
  Converter topology is selected; current, inrush, dropout and thermal budgets
  remain open. The old sub-PCB/TPS63070 concept is superseded.
- The current schematic's external `+3V3` and `+5V` entry points are useful
  bench-injection/test provisions during capture. They are not a frozen
  production inter-board connector.
- The main PCB still requires local decoupling at every IC and camera
  connector, plus appropriately placed local bulk capacitance.
- USB ESD, input protection, power switching, regulator thermal behavior,
  USB-voltage variation, and LED-driver headroom must be reviewed on this
  board before release.
- If option 3 is selected later, the power/front-panel region and the
  compute/camera region must be electrically independent at the cut corridor;
  all required post-cut power and control connections shall use a documented
  harness or board connector.

## IR illumination architecture — current intent

- Three LN2115B025MR-G boost channels, with L2–L4=4.7 µH, are the active design.
- Each eye uses four XL-3216HIRC-850 LEDs in series; R28/R44=25 Ω sets nominal
  10 mA/string. R23=12.5 Ω sets nominal face-channel current of 20 mA; final face
  assembly wiring determines per-emitter current. The old 4 mA eye limit and
  independently regulated/parallel-eye concept are superseded.
- User intends eyes on whenever the device is on. No independent eye-off mode
  is required. CE-low does not break the boost diode's passive current path;
  device power-off is the intended off mechanism. Startup/passive current,
  stored-energy discharge and optical exposure remain unqualified.
- Disconnect eye assemblies for initial electrical bring-up. Normal-use intent
  is not optical-safety acceptance. PWM alone is not a current ceiling.
- Output capacitor pairs are now 2 × 22 µF nominal per channel, still 0603 in
  source; effective capacitance and open-load/OVP voltage margin remain BOM gates.
- Inductor candidates, capacitor/crystal reasoning and exact reference values
  are maintained in `PCB_COMPONENT_AND_SIGNAL_DECISIONS.md`.

## Frozen AG32/C5/camera interface intent

- AG32 QIO SPI: PIN_51 through PIN_56.
- AG32 UART1: PIN_40 and PIN_42.
- C5 `READY`: AG32 PIN_44.
- AG32 PIN_88 is the sole XCLK source; it feeds an external three-output clock
  buffer for the cameras.
- Use three GC0308 camera interfaces and an I2C mux such as TCA9548A for the
  three identical SCCB buses, subject to voltage-compatibility review.
- Preserve C5-to-AG32 SWD routing, boot/reset pads, recovery/debug access,
  QIO/UART/READY/XCLK/DVP test points, and C5 RF/U.FL antenna keep-out.
- GC0308 module needs a single 2.8 V supply per user; downstream SCCB pull-ups
  are now on +2V8. Exact module IO/current/timing data remains unavailable.
- PCLK DNP shunt footprints were removed by user decision; do not restore the
  earlier required tuning provision automatically.
- Keep the standard six-layer option and In2.Cu GND beneath In3.Cu fast signals.
  The final reviewed USB/DVP/QIO return-plane and stitching cleanup is closed;
  custom stackup was rejected on cost. Actual fabrication impedance is still open.
- Keep current SWD routing, start conservatively at 100–500 kHz during bring-up,
  and ensure exclusive external-probe/C5 ownership and correct SWDIO turnaround.

## Still open — do not guess for release

1. Exact camera assembly identity, flex contact side/pin-1/mating geometry,
   module IO limits, camera current/startup and clock/data timing. User knows the
   pin map and single 2.8 V requirement; do not substitute a generic OV module.
2. Dedicated-supply and PC-mode budgets, inrush/cable drop, U19 aggregate-camera
   dropout/thermal margin, and regulator/inductor enclosure performance.
3. Capacitor/resistor BOM and ratings; output MLCC effective capacitance/OVP
   margin; inductor land patterns and exact package variants.
4. C5 GPIO28 recovery access: agreed, but still unrouted at documentation time.
5. Crystal frequency/startup/drive qualification, camera/SWD/QIO hardware tests,
   LED electrical behavior and optical exposure qualification.
6. Final enclosure/flex/connector/U.FL fit, via-in-pad process, assembler tooling,
   final ordered stackup/impedance, and final manufacturing output review.

See `PREORDER_REVIEW.md` for status and evidence. The latest saved PCB at the time
of this documentation update differs in hash from the last reviewed snapshot;
compare it before applying the older review to a release candidate.

## Schematic-to-order gates

- ERC clean or every exception documented; footprint, pin-1, polarity, and
  connector mating orientation reviewed against physical parts.
- Power budget, thermal budget, return paths, antenna keep-out, and all local
  decoupling reviewed.
- Board strategy recorded as option 2 or option 3. If option 3 is selected,
  the post-delivery cut corridor, no-copper/no-component rule, and harness
  pinout are reviewed.
- Native DRC clear or narrowly documented fabrication-specific exceptions; test
  points and first-power-up procedure complete.
- Manufacturing outputs include BOM, placement/centroid, Gerbers, drill,
  fabrication notes, assembly notes, and the completed `PREORDER_REVIEW.md`.
