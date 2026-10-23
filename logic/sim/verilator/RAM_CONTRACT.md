# RAM simulation contract

`alta_ram9k_verilator.sv` models the two RAM configurations instantiated by the
RTL. It is not a general replacement for the vendor primitive. Unsupported
parameters or control inputs terminate simulation with `$fatal`.

| Consumer | Physical ports | Mode | Packed | A/B output registers |
| --- | --- | --- | --- | --- |
| DPCM quantizer ROM | 18 bits, 9-bit addresses | independent / bidir_dual_port | no | yes / no |
| AHB FIFO | 36 bits, 8-bit addresses, four byte enables | read_write / simple_dual_port | no | yes / yes |

Both configurations use `INIT_PORT="a"`, normal write mode, and all clock/reset
enable parameters set to `"yes"`.

## Read edges

For an isolated request on read-port clock edge **E**:

1. **E: request.** `Re` is sampled and the request address is saved. The pending
   flag is set. The output still holds an older value.
2. **E+1: read.** The pending read samples memory into the read-data register.
   An unregistered output (quantizer port B) changes now.
3. **E+2: output.** A registered output takes the read-data register.

On E+1 the address depends on that edge's `Re`. A one-shot (`Re(E)=1`,
`Re(E+1)=0`) uses the address saved on E. A continuous read (`Re` high on both
edges) uses the address presented on E+1, so after startup a registered result
on edge N corresponds to the address presented on N-1.

Reads and output registers sample old values before same-edge writes commit.
The x36 FIFO allows a same-address read and write on different ports; the
active design avoids relying on cross-port collision timing.

## Storage and writes

`INIT_VAL` has 9216 bits. Narrow physical word i is bits `[i*18 +: 18]`. FIFO
word i combines physical INIT words `2*i` (low half) and `2*i+1` (high half).
Each enabled FIFO write commits on its rising edge. Each byte-enable bit
controls nine bits: lanes `[8:0]`, `[17:9]`, `[26:18]`, and `[35:27]`. A zero
mask preserves storage.

## Production input restrictions

Both clock enables must be high, both address stalls low, and both primitive
asynchronous reset inputs low. The quantizer ROM rejects any write request. The
FIFO permits only port A writes and port B reads: `WeB` and `ReA` must stay low.

System reset is external to RAM. It clears pipeline and valid state, not RAM
contents. Consumers must use their valid/control state to reject startup and
reset-era payload.

## Verification

`tb_four_state.sv` (`FOUR_STATE_RAM`) compares both configurations against the
vendor-derived `alta_ram9k_reference` model under `RAM_REFERENCE`. It covers
startup zeros, the one-shot E/E+1/E+2 sequence, initial contents, FIFO writes,
readback, and random production-legal reads and writes.
