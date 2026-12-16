# KPE-01 Architecture, Rev 0.4

## 1. Purpose

KPE-01 is a programmable protocol sequencer. The protocol is an instruction
program; the silicon is a general execution engine with pin control, input
synchronisers and edge-wait logic. It contains no fixed UART, SPI or I2C
controller, which is the point: the same silicon emulates any of them.

## 2. Blocks

1. **Program store** - `kpe01_progmem`, asynchronous read, synchronous write.
   Rev 0.4 uses the flip-flop implementation at 128 x 32; see
   `docs/memory-decision.md`.
2. **Sequencer** - `S_STOP`, `S_FETCH`, `S_EXEC`, `S_WAIT`, `S_EDGE`, `S_HALT`.
   Two cycles per instruction that does not wait.
3. **Register file** - eight 8-bit registers.
4. **ALU** - `kpe01_alu`, 8-bit, ADD SUB AND OR XOR SHL SHR.
5. **Pin interface** - 8 dedicated inputs, 8 dedicated outputs, 8 bidirectional
   pads with direction and open-drain control.
6. **Input conditioning** - two-stage synchroniser on all 16 input channels, plus
   a previous-level register that turns a transition into a one-cycle pulse.
7. **Safety** - program bounds, illegal instruction, and the watchdog.

## 3. Clock and reset

Everything is on `clk`. `rst_n` is active-low and asynchronous. Reset clears the
sequencer, the registers, the pin enables, the flags and the watchdog, and loads
the default watchdog limit. The program store is not reset; the host loads it
after power-up.

The synchroniser lowers metastability risk; it does not make asynchronous inputs
metastability-free. Input to instruction latency is two clock edges plus the
sequencer schedule, which test T09 measures at exactly two cycles.

## 4. Cycle semantics

One instruction that does not wait takes two clocks: `S_FETCH` then `S_EXEC`.
`WAIT n` adds `n` `S_WAIT` clocks. `WAIT_EDGE` holds `S_EDGE` until the edge or
the timeout. Every register updates on the same edge from the pre-edge values,
which is what the reference model reproduces.

## 5. Edge detection

While in `S_EDGE` the latched pin is compared against its previous level every
cycle, so any transition that reaches the second synchroniser stage during the
wait is seen. The comparison produces a one-cycle pulse, and the state is
checked every cycle, so a pulse cannot be missed while waiting. A transition
that completed before the instruction started is deliberately not seen: the
instruction waits for the next edge.

Edge and timeout are evaluated in that order in the same cycle, so the edge wins
when both would complete together. Test T12b sets up exactly that coincidence.

## 6. Pin semantics

For open drain, logic one releases the line (`bidir_oe = 0`) and logic zero
drives it low (`bidir_oe = 1`, `bidir_out = 0`). The core never drives a high
level in open-drain mode; the pad wrapper supplies the pull-up. `DRIVE` to a pad
in input mode is an illegal instruction.

## 7. Determinism

The decoder, the state transitions and the pin updates are synchronous.
Asynchronous signals enter only through the synchroniser. The reference model
and the RTL agree on all 61,680 cycles of the randomized differential run, which
is the evidence for this section.

## 8. Explicit exclusions

Rev 0.3 did not contain, and did not claim: the Tiny Tapeout top-level wrapper,
a physical program loader, pin multiplexing, `info.yaml`, the GDS, pad cells, an
SRAM macro integration, timing closure, placement and routing, DRC, LVS, formal
verification, or silicon validation.

Rev 0.4 adds the top-level wrapper (`tt_um_kpe01`), the serial program loader
(`kpe01_loader`), pin multiplexing, `info.yaml` and the formal harnesses. What
Rev 0.4 still does not contain or claim: an SRAM macro integration (the macro is
measured, not instantiated), the GDS, timing closure, placement and routing, DRC,
LVS, and silicon validation.
