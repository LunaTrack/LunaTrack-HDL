# Headless FPGA test image

This image is a bring-up aid for the AG32-only stage of the project. It keeps
the generated production `logic/board.v` pin wrapper and the MCU AHB wiring,
but replaces the `facial_v2` implementation with a small deterministic test
design.

The test design does not enter the DVP, DPCM, Rice, or bit-packing pipeline.
After `cam_stabilized` has been synchronized into `SYSCLK`, it generates three
streams of sixteen 1,400-byte chunks. One 16-bit word is emitted every four
`SYSCLK` cycles in round-robin order. The payload is deterministic LFSR data
with marker words at the beginning of every stream/chunk; the existing
`AHB_MEM16_PIPELINE` writes the data into the normal 15-chunk SRAM ring.

`0x60000000` is a read-only diagnostic register. It reports the measured
number of `SYSCLK` cycles between consecutive rising edges of the generated
XCLK signal. A zero value means that two synchronized edges have not yet been
observed. The AG32 address decoder has already selected the `0x60000000`
window, and this image exposes only this one diagnostic register, so the test
slave does not repeat the address decode locally. It captures the read value
in a register and keeps `HREADYOUT` constantly high, matching the no-wait
AHB example while avoiding an MCU clock-enable feedback path. The test wrapper
consumes `mem_ahb` for this register and leaves the production
`logic/facial_v2.v` and `logic/board.bin` untouched.

The normal SRAM probe is deliberately configured as zero-wait inside the test
image. This is a test-image assumption only; it does not change the production
wrapper or the production SRAM/transport behavior.

Host simulation:

```text
powershell -ExecutionPolicy Bypass -File scripts/run_headless_test.ps1
```

FPGA preparation and mapping are separate from production scripts:

```text
powershell -ExecutionPolicy Bypass -File scripts/prepare_headless_logic.ps1
powershell -ExecutionPolicy Bypass -File scripts/map_headless_logic.ps1 `
    -YosysPath C:\path\to\tool-agrv_logic\map\bin\yosys.exe
powershell -ExecutionPolicy Bypass -File scripts/fit_headless_logic.ps1 `
    -Seed 777 -Retry 1 `
    -AgmToolPath C:\path\to\tool-agrv_logic\bin\af_cmd.bat
```

The host simulation and mapping are currently passing. The deterministic fit
is intentionally written to `logic/build/headless_test_fit` and is not
promoted to `logic/board.bin` or flashed. The latest seed-777 fit completed
with 178.763 MHz post-route SYSCLK Fmax, +0.656 ns setup slack and +0.615 ns
hold slack against the 160 MHz constraint. Its worst path is inside the XCLK
period monitor, not the AHB diagnostic path. This is timing-qualified as a
test image, but it remains separate from the production candidate until it is
explicitly selected and flashed.
