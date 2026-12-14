# Integration notes: what still has to be built before 18 January

Out of scope for Rev 0.3 by instruction. Written down because this is the
critical path, not because it is designed.

## 1. Tiny Tapeout top-level wrapper

Needs a module that instantiates `kpe01_core`, maps `pins_in`, `pins_out`,
`bidir_*` onto the `uo`/`ui`/`uio` buses, and drives the program port from the
configuration logic. It also has to decide what the design does between reset
and a loaded program: the core sits in `S_STOP` with all outputs released, which
is safe, but the pads still need a defined direction.

Effort: small once the pin budget is fixed, but it gates everything else.

## 2. Physical program loader

The largest unknown. The logical port is 32 data bits plus an 8-bit address plus
a write strobe and a start pulse. None of that exists on the pads. A serial
frame over two or three pins is the obvious route: a command byte, address,
32 data bits, and a CRC. It needs a configuration state machine that owns the
pins until `prog_start`, and a rule for what happens if the host aborts
mid-frame.

Effort: a day of design plus its own verification, and it needs a companion
host-side script to produce frames.

## 3. Pin multiplexing

Configuration and emulation share pads. The wrapper needs an explicit
configuration-mode entry (a dedicated pin, or a magic frame, or a timeout after
reset) and must guarantee that the emulation pins are released, not driving,
while configuration is in progress.

Effort: small, but it interacts with item 2 and with the open-drain contract.

## 4. info.yaml

Straightforward once the wrapper exists: project name, description, source
files, top module, clock pin, and the tile count. The tile count depends on the
memory decision in `docs/memory-decision.md`.

Effort: an hour, but it cannot be written before the wrapper's port names exist.

## 5. GDS and precheck

Tiny Tapeout's flow runs synthesis, place and route, and a precheck that rejects
common mistakes (undriven outputs, latches, multi-driven nets, black boxes). The
submission needs a clean run with logs archived. This is where a hard macro (the
SRAM option) would need layout work the automated flow does not do.

Effort: unknown until the first precheck run; budget several days of iteration.

## Order

Wrapper, then loader and pin multiplexing together, then `info.yaml`, then GDS
and precheck with time left for the precheck to fail at least twice.
