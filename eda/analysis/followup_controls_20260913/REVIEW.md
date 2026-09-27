# Face disconnect, debugger mapping, boot button and L1 follow-up

2026-09-13. Scoped review of the saved schematic/PCB changes. No KiCad source edits.

## Disposition

- Face Q4 disconnect wiring is consistent with the eye-channel topology and addresses the prior ordinary output-capacitor discharge path during PWM-low.
- J1 assignments match the user's custom AG32 debugger signal rows, including UART TX/RX crossing. It is not a standard generic Cortex 10-pin assignment. Mating orientation remains a physical connector check.
- **Fix required: SW4 is on GPIO27, not GPIO28.** It does not implement the intended C5 USB/UART boot recovery while GPIO28 remains high/unconnected.
- The L1 via additions connect local SW and +3V3 copper. This is consistent with the TPS54302 layout example, not an automatic switch-node-via error. Thermal/current qualification is still separate.
- J1 pin2 connects the debugger's stated 5 V output directly to USB VBUS_RAW. Isolate one 5 V feed if AG32 debugger and powered C5 USB are used together.

## Boot-select wiring: actual error

Native schematic and PCB both connect `/C5_BOOT` to U5 pad18/GPIO27, SW4 pin1 and R46=47 kΩ. R46 pulls up to +3V3; SW4 pulls the node to GND. U5 pad15/GPIO28 remains unconnected.

For normal C5 USB/UART joint download, GPIO28 must be low at reset release and GPIO27 high. GPIO27 is ignored for normal SPI boot when GPIO28 is high. Thus this is a functional strap error despite passing DRC/parity.

Move the `/C5_BOOT` button/pull-up connection from U5 pad18 to **pad15/GPIO28**, leaving GPIO27 in its required high state. The 47 kΩ external pull-up may remain on the button net. Recovery procedure: hold BOOT, assert/release C5_RST/EN, then release BOOT. C5 native USB/JTAG operation does not remove the usefulness of this recovery path.

Evidence: [Espressif C5 boot selection](https://docs.espressif.com/projects/esptool/en/latest/esp32c5/advanced-topics/boot-mode-selection.html), native `netlist.xml`, PCB U5/SW4/R46 pads. Confidence: high for wrong-pin finding; hardware recovery remains untested.

## Face NMOS

Q4 AO3400A gate/pad1 connects `/PWM_F`, U10 CE/pin4, R22=47 kΩ pulldown and U6 pin16. Drain/pad3 connects `/LED_F_VSS`, at the final LED cathode. Source/pad2 connects U10 FB/pin3 and R21=12.5 Ω to GND. C35/C37 remain on `/LED_F_VDD` to real GND, 22 µF each.

This matches the intended low-side disconnect: body diode opposes normal return current with Q4 off, the sense resistor remains referenced to GND, and CE falls with the gate. At nominal 20 mA, sense voltage is 0.25 V and nominal VGS is approximately 3.05 V for a 3.3 V gate. The source path is not bypassed in the netlist/PCB.

The earlier CE-only face discharge example no longer describes the updated circuit: Q4 now interrupts that ordinary capacitor-to-LED current path. All three channels still require qualification of actual PWM frequency/minimum duty, turn-on transients, effective capacitor values, and VDS margin. No new validated control-loop simulation was run; the topology conclusion follows from the new connections and the preceding MOSFET review.

## Custom AG32 debugger

User specifies a male 2×5 debugger with these rows:

```text
5V  | 3V3
RXD | SWD
TXD | CLK
GND | GND
3V3 | RST
```

Current J1 is a `PinSocket_2x05_P2.54mm_Vertical_SMD` on B.Cu:

| Debugger signal | J1 pad | Board net |
| --- | ---: | --- |
| 5 V | 2 | VBUS_RAW |
| 3.3 V, first row | 1 | NC |
| RXD | 4 | AG32_UART0_TX → U6 pin68 |
| SWD | 3 | SWDIO → U6 pin72 |
| TXD | 6 | AG32_UART0_RX → U6 pin69 |
| CLK | 5 | SWCLK → U6 pin76 |
| GND | 8 and 7 | GND |
| 3.3 V, last row | 10 | NC |
| RST | 9 | AG32_nRST → U6 pin14 |

These assignments are consistent with the supplied row functions and debugger-relative TX/RX naming. The connector is used only for AG32; C5 uses USB/JTAG. No 3.3 V debugger output is tied to the board's 3.3 V rail. Verify pin1, row order and facing/mating orientation physically; drawings viewed into two mating faces are mirrored, and B.Cu placement must not be read as a top-side mating view. Native DRC parity establishes schematic/PCB agreement, not cable orientation.

J1 pin2 and USB VBUS share VBUS_RAW without a source-isolation element between them. Since the user calls the debugger pins outputs, simultaneous powered debugger 5 V and USB 5 V would parallel the supplies. Keep one feed disconnected, omit the debugger 5 V contact, or add a normally open link/source-isolation arrangement if both data/debug connections are needed together. Keep GND connected. The downstream Q1 switch does not isolate two sources already joined on its input net.

## L1 copper and vias

Within 5 mm of the unchanged L1 center, the prior-to-current delta is:

- +3V3 vias: 8 → 11.
- SW-node vias: 0 → 9.
- GND vias: 1 → 1.

This radius is a repeatable local counting window, not the complete power-net via count. A wider local rectangle contains 12 SW vias and 9 output vias, all intersecting same-net filled copper on F.Cu and B.Cu.

The SW region now has about 31.79 mm² of F.Cu filled-zone copper in addition to the existing 26.70 mm² B.Cu zone. Zone area excludes the separate pad/track area and is not a thermal-resistance calculation. This gives a local parallel electrical/heat-spreading path; no quantified temperature improvement is claimed.

TI's layout guidance calls for a short/wide SW path, sufficient capacitor vias and separated feedback routing. Its Figure 7-16 explicitly includes vias to additional SW-node copper. Therefore do not reject these vias solely because they are on SW. Keep this copper local rather than spreading the high-dv/dt node across the board; check actual thermal and switching behavior at the final load. This does not close the previously open L1 land-pattern/current/thermal budget.

Source: [TPS54302 Rev C, §7.4 and Figure 7-16](https://www.ti.com/lit/ds/symlink/tps54302.pdf). Geometry evidence: `l1_via_delta.json` and native filled polygons. Confidence: high for connectivity and area; thermal/EMI outcome remains engineering inference.

## Checks and limits

Native DRC/parity: **4 existing D2 copper-edge errors, 21 silk/text warnings, 0 unconnected, 0 schematic parity issues**. Compared with the last review, one text-height warning was added; no new copper-clearance error was reported.

Ran schematic analyzer, PCB full analyzer, cross-analysis, EMC heuristics, native netlist export, raw-comment review, native DRC/parity, component-pad comparison, local via/filled-copper comparison and current manufacturer boot/layout document checks. Generic cross/EMC outputs do not establish whole-board electrical or EMC acceptance. No new native ERC, production Gerber/BOM/CPL, thermal or transient simulation was performed for this delta. Prior PWM frequency, actual capacitor qualification and hardware measurement gaps remain open.

Source hashes:

- PCB: `14bfc7b6e21d0893579a056dc4a34282c01596fb35dd7812c161a1c8d2c2b80f`
- Schematic: `1eef86de8dcfde9593afab21d06f95a42f46bfb120a94c4a39955e27263a513d`

Frozen inputs and full input hashes are beside this report. These scoped results do not renew every previous whole-board review finding.
