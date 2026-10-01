# Lightweight RAM simulation contract

`alta_ram9k_verilator.sv` is a simulation model for the three configurations
currently instantiated by the synthesizable RTL. It is not a general AGM RAM
replacement. Unsupported parameter sets and unsupported default control use
terminate simulation with `$fatal`, independently of Verilator's `--assert`.

| Consumer | Physical ports | Mode | Packed | A/B output registers |
| --- | --- | --- | --- | --- |
| DPCM quantizer | 18 bits, 9-bit addresses, two byte enables | independent / bidir_dual_port | no | yes / no |
| Bitpacker control/context ROM | 18 bits, 9-bit addresses, two byte enables | independent / bidir_dual_port | yes | yes / yes |
| AHB FIFO | 36 bits, 8-bit addresses, four byte enables | read_write / simple_dual_port | no | yes / yes |

The remaining supported primitive parameters are `INIT_PORT="a"`, normal
write mode, and all clock/reset enable parameters set to `"yes"`.
The simulation-only `SIM_CONTROL_TEST` parameter defaults to zero.

## Read edges and address selection

An edge below means a rising edge of the corresponding read-port clock. Before
the edge, its inputs are stable; observations are made after nonblocking updates.
For an isolated request on edge **E**:

1. **E: request.** `Re` is sampled and the request address is saved. The pending
   read flag is set. The current output is still an older/unowned value.
2. **E+1: read.** The previous pending flag causes memory to be sampled into the
   read-data register. An unregistered output (quantizer port B) changes now.
3. **E+2: output.** A registered output takes the previous read-data register.
   The requested word is now visible on quantizer A, both packed ROM outputs,
   or the FIFO outputs. Both x36 outputs alias the same registered B read.

Address selection on **E+1** depends on that edge's `Re`:

- **One-shot:** `Re(E)=1`, `Re(E+1)=0` uses the address saved on E.
- **Continuous:** `Re(E)=Re(E+1)=1` uses the new address presented on E+1.
  Consequently, after startup, the registered result on edge N corresponds to
  the address presented on N-1. A queued prior-address interpretation would
  change the codec's alignment and is not equivalent to this model.

Read and output registers sample old values before same-edge writes commit.
The model's valid x36 A-write/B-read same-address case is covered explicitly by
`directed_same_address_fifo_read_write` in `test_ram.cpp`: E queues B's read;
E+1 reads the old word and writes lanes 0 and 2 on tied clock edges; E+2 outputs
the old word and reads the updated word; E+3 outputs the new word, preserving
disabled lanes 1 and 3. Each lane is nine bits, including its ninth bit. Every
intermediate sample also agrees with the independent scalar reference. This
defines simulation ordering, not hardware collision-timing qualification; the
active design avoids relying on cross-port read/write collision behavior.
Port clocks may be independent or tied together.

### Short registered-output waveform example

Here `M[a]` means the initialized word at physical address a; `old` is the
previous owned output. Both examples start with an empty pending pipeline.
Values are sampled immediately after each rising edge, with no writes.

| Edge | One-shot Re/address | One-shot read register / output | Continuous Re/address | Continuous read register / output |
| --- | --- | --- | --- | --- |
| E | 1 / 0x12 | old / old | 1 / 0x12 | old / old |
| E+1 | 0 / 0x34 | M[0x12] / old | 1 / 0x34 | M[0x34] / old |
| E+2 | 0 / 0x56 | M[0x12] / M[0x12] | 1 / 0x56 | M[0x56] / M[0x34] |

An unregistered output follows the read-register column instead. The directed
same-address FIFO read/write case in `test_ram.cpp` separately queues a read on
E, then reads and partially writes its address on E+1: E+2 returns the old word
and E+3 returns the merged new word, preserving disabled nine-bit lanes.

## Storage, initialization and writes

`INIT_VAL` has exactly 9216 bits and defaults to `9216'b0`. Narrow physical word
i takes bits `[i*18 +: 18]`. Packed mode replaces address bit 8: A accesses
`{0, AddressA[7:0]}` and B accesses `{1, AddressB[7:0]}`; it does not concatenate
two logical port outputs into one word. Each table has 16 useful result bits.

FIFO word i combines physical INIT words 2*i and 2*i+1, low half first. Each
enabled A write commits on its rising clock edge. Each byte-enable bit controls
**nine** bits, including the ninth bit: lanes `[8:0]`, `[17:9]`, `[26:18]`, and
`[35:27]`. A zero mask preserves storage; partial masks preserve disabled lanes.

## Default production input restrictions

Both clock enables must be high, both address stalls must be low, and both
primitive asynchronous reset inputs must be low. Narrow configurations are
ROMs: any A or B write request is rejected. The x36 configuration permits only
A writes and B reads: `WeB` and `ReA` must always be low, even in control-test
mode. Read-enable bubbles are modeled by the edge rules above.

System reset is external to RAM. It clears pipeline/FIFO ownership and valid
bits, rather than RAM contents. In particular, it does not initialize the FIFO
payload or discard a RAM output based on its value. Consumers must use their
valid/control state to reject startup and reset-era payload.

## Explicit control-test extension

Only dedicated test instances may set `SIM_CONTROL_TEST=1`; `ram_wrapper.sv`
does so explicitly for its independent scalar/vendor-derived reference stress.
Production RTL does not set it. The extension allows clock-enable holds,
address stalls, narrow writes and narrow asynchronous reset using the existing
`alta_ram9k_icarus.sv` compatibility semantics:

- A disabled clock enable holds that port's address/read/output pipeline and
  suppresses its write. E+1/E+2 count enabled edges in this mode.
- Address stall holds the saved address. Writes use that held address. Narrow
  continuously asserted reads still use the current physical input address;
  narrow one-shot reads use the saved request. A new request address is saved
  only when `Re` is high and the address stall is low.
- For x36, a continuously asserted B read selects the held read address when
  stalled; a one-shot uses its previous address register. The A write address
  is likewise held while stalled.
- Narrow asynchronous reset clears saved addresses, pending flags and read/
  output registers, without clearing memory. The x36 compatibility branch
  ignores primitive reset inputs; its test wrapper ties them low.
- Simultaneous same-physical-address narrow dual writes are rejected, regardless
  of byte masks. Per-port monitors compare actual write timestamps and effective
  addresses, so either clock-event scheduling order detects a collision. Events
  separated by even one simulation precision step are not simultaneous. Packed
  ports occupy different physical halves and cannot collide with each other.

This extension does not claim general equivalence to every original SDK control
or collision mode. The default production restrictions avoid those modes.

## Reference evidence and limits

The C++ test compares all six wrapper outputs with an independent scalar model,
with explicit startup/one-shot E/E+1/E+2 assertions while `nrst=0`: FIFO writes
are suppressed, INIT is retained, and read payload is not discarded by reset.
The default short Icarus suite additionally compares them with the existing
vendor-derived compatibility model, including the extended controls.

`test_four_state.sh --alta-sim-model-path PATH/alta_sim.v` selects an independent
original SDK comparison. It preserves the extracted primitive bodies and delays,
and exercises the active continuously-read, unstalled, enabled configurations,
with ROM writes/reset tied off. The first two read edges have unowned startup
payload and are excluded: the SDK's delayed initial read pulses can expose an
initial word earlier. After startup the active results agree. This is not a
claim of arbitrary one-shot/reset/stall equivalence to the SDK, nor hardware
timing qualification.
