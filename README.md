# LunaTrack hardware and AG32 firmware

LunaTrack is an open eye and face tracker for VRChat that you build yourself and fit to your headset. This repository has its boards, the FPGA logic that compresses the camera pictures, and the firmware of the AG32 chip.

| Repository | What it is |
|---|---|
| **This one** | Boards, FPGA logic, AG32 firmware, and the protocol all parts share |
| [LunaTrack-C5](https://github.com/LunaTrack/LunaTrack-C5) | Firmware of the ESP32-C5: Wi-Fi, setup page, updates |
| [LunaTrack-App](https://github.com/LunaTrack/LunaTrack-App) | PC app: tracking models, calibration, output to VRCFaceTracking |

> [!CAUTION]
> **Do not wear a board that was built exactly from this schematic.** Its infrared LEDs sit close to your eyes, and their circuit has a fault that the schematic still contains. See [Known fault](#known-fault-infrared-led-circuit), and read the [safety notice](https://github.com/LunaTrack/LunaTrack-App/blob/main/SAFETY.md).

## How it works

```
3 cameras ──► AG32 FPGA ──► AG32 SRAM ──► AG32 MCU ──► ESP32-C5 ──► PC app
 GC0308       compress      ring per      add header    forward      decode
 224 × 224    pictures      camera        and CRC-32    over Wi-Fi   and track
```

- **FPGA:** one shared pipeline at 160 MHz compresses all three cameras to about 2 bits per pixel, with an error of at most 3 grey levels.
- **AG32 MCU:** sets up the cameras, dims the infrared LEDs and sends the data to the C5 over four-lane SPI.
- **ESP32-C5:** sends the data to the PC over Wi-Fi. It also programs the AG32, so one update covers both chips.

## Boards

| Board | KiCad project | Contents |
|---|---|---|
| Main | `main_pcb` in [`eda/`](eda/), 6 layers | AG32VH407VGT6, ESP32-C5-WROOM-1U (N16R8), USB-C power, three LED drivers, six infrared LEDs for the face |
| Camera, one per eye | `fpc_recv_pcb` in [`eda/fpc_recv_pcb/`](eda/fpc_recv_pcb/), 4 layers | Connects one camera and the infrared LEDs of that eye to the main board with two 10-pin flat cables |

The face camera plugs straight into the main board. The projects need KiCad 10. The 3D models of some parts are not included; [eda/README.md](eda/README.md#3d-models) says how to get them.

The notes in `eda/` and `hardware/` were written before the boards were made. They explain the design, but their open items are not kept up to date.

### Known fault: infrared LED circuit

Q2, Q3 and Q4 (BSS138K) switch the LED strings off and on together with their drivers.

- **What happens:** while a string is switched off, its driver raises the output to as much as 28 V. When the string is switched on again, this discharges through the LEDs. For the eye LEDs, the calculated peak is about 0.9 A instead of 10 mA.
- **When:** at any brightness below 100 %. The firmware allows 50 % at most, so it can happen whenever the LEDs are on.
- **Affected:** Q3 and Q4 drive the eye LEDs, Q2 the face LEDs.

**Make this change before you wear the board:**

| Where | Change |
|---|---|
| Main board | Remove Q2, Q3 and Q4, and bridge drain to source (pads 3 and 2) of each with 0 Ω |
| Each camera board | Put two 620 Ω resistors (size 1206, 0.25 W) in series into the wire from `TP1` (LED supply) to the first LED |

- **What the resistors are for:** the eye LEDs still get 10 mA at most. If the driver fails and puts out 28 V, or an LED wire touches ground, the resistors limit the current to about 20 mA; the LEDs are rated for 30 mA. They only do so in front of the LEDs, not in place of Q3 and Q4.
- **Why two in series:** in such a fault they give off about 0.45 W together, too much for one 0.25 W resistor. If one of them is shorted, the other still limits the current; in parallel, nothing would.
- **How to fit them:** leave room for the heat. Do not wrap them in several layers, and keep them off the face.
- **Check it:** at the highest brightness the firmware allows (50 %), the average voltage across both resistors together must be about 6 V and the voltage at `TP1` about 12 V. Never let `TP1` go above 20 V.
- **Tested on the prototype:** 6.1 V across the resistors and 12.3 V at `TP1` for both eyes, at 50 %. What happens when the driver fails is calculated, not tested. [HW_TEST_BRINGUP.md](docs/HW_TEST_BRINGUP.md#findings-during-bring-up) has the details.

Do not raise the firmware's brightness limit (`LED_DUTY_LIMIT_PERMILLE`), and do not fit other LEDs.

## Repository

| Folder | Contents |
|---|---|
| `logic/rtl/` | FPGA logic in SystemVerilog |
| `logic/sim/` | Simulation, with Verilator and Icarus |
| `src/`, `linker/` | AG32 firmware in C++17, and its flash loader |
| `board.ve` | Clocks and pins of the AG32 |
| `protocol/` | Data and control formats, with test vectors |
| `eda/`, `hardware/` | Boards and design notes |
| `scripts/` | Build, simulation and release |
| `tests/`, `testdata/`, `tools/` | Host tests, their data, and bench tools |

## Build

So far this was only built on Windows, in an MSYS2 UCRT64 shell. You need

- [PlatformIO](https://platformio.org/) with AGM's `AgRV` platform and its packages, from [AGM's release](https://github.com/AGMCU/AGMCU/releases),
- [sv2v](https://github.com/zachjs/sv2v) and Python 3, and
- for the tests: Verilator, Icarus Verilog, CMake 3.24 or newer, Ninja, a C++20 compiler and Node.js.

Copy `.envrc.example` to `.envrc`, fill in the paths, and load it with `source .envrc`. Then run these in the repository's root:

| Step | Command | Result |
|---:|---|---|
| 1 | `scripts/prepare_logic.sh` | AGM's tool scripts and the FPGA top level |
| 2 | `scripts/map_logic.sh` | Synthesised logic |
| 3 | `scripts/fit_batch.sh --batch-tag first` | 36 place-and-route runs, 8 at a time |
| 4 | `scripts/promote_logic.sh --batch-directory logic/build/timing_batch_first` | `logic/board.bin`, from a run that meets the timing |
| 5 | `scripts/ag32_release.sh` | `build/ag32_release/`, which the C5 build takes in |

- **Timing:** a run passes with at least 160 MHz for the system clock and 14 MHz for every camera clock. Placement is partly random, so only a few of the 36 runs pass (3 in our last check). If none does, repeat step 3 with another tag. Never use a `board.bin` that step 4 did not accept.

## Flash

Build the [C5 firmware](https://github.com/LunaTrack/LunaTrack-C5#build-and-flash) with `AG32_RELEASE_DIR` set to `build/ag32_release`, and flash only the C5. It then programs the AG32 by itself. **A new board needs one more step before that.**

### New board: prepare the AG32 once

A blank AG32 does not know where its FPGA image is. A debugger has to write that address into the chip's option bytes; the C5 never writes them. Without this step the C5 cannot program the AG32, and opens the setup page with fault 4.

You need a CMSIS-DAP debugger and `logic/board.bin` from step 4 of the build.

1. Unplug the USB cable of the board. The debugger powers the board too, so never connect both.
2. Connect the debugger to J1 and switch the board on (SW1).
3. Run this in the repository's root. It writes the FPGA image and its address:

   ```sh
   pio run -e release -t logic
   ```

4. Remove the debugger, connect the USB cable and flash the C5.

From then on, updates only need the C5.

## Test

| Command | Checks |
|---|---|
| `scripts/regression.sh` | FPGA logic. Run it after every change in `logic/rtl/`. |
| `scripts/test/test_mcu_transport.sh` | AG32 firmware, on the PC |
| `npm run test:protocol` | Protocol test vectors |
| `scripts/lint_cpp.sh` | Format and common mistakes in the C++ code |

## Documentation

| Topic | Document |
|---|---|
| FPGA build and memory layout | [WORKSPACE.md](WORKSPACE.md) |
| Picture compression | [SHARED_IMAGE_CODEC.md](docs/SHARED_IMAGE_CODEC.md) |
| Camera frame rate and timing | [CAMERA_TIMING.md](docs/CAMERA_TIMING.md) |
| Data from the AG32 to the C5 | [AG32_ESP32C5_TRANSPORT.md](docs/AG32_ESP32C5_TRANSPORT.md) |
| Data and control between C5 and PC | [DATA_RECORD.md](protocol/v2/DATA_RECORD.md), [CONTROL_UDP.md](protocol/v2/CONTROL_UDP.md), [CONFIG_PARAMS.md](protocol/v2/CONFIG_PARAMS.md) |
| Control between C5 and AG32 | [CONTROL_UART.md](protocol/uart/CONTROL_UART.md) |
| Firmware update | [FIRMWARE_UPDATE.md](docs/FIRMWARE_UPDATE.md) |
| First power-up and board tests | [HW_TEST_BRINGUP.md](docs/HW_TEST_BRINGUP.md) |
| Simulation | [VERILATOR_SIMULATION.md](docs/VERILATOR_SIMULATION.md) |
| Rules for code and branches | [AGENTS.md](AGENTS.md) |

## Licence

- **CERN-OHL-P-2.0:** `logic/`, `eda/`, `hardware/` and `board.ve`
- **Apache-2.0:** everything else

[LICENSE](LICENSE) has the details, and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) lists what comes from others.
