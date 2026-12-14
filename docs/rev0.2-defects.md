# Defects found in Rev 0.2 and what Rev 0.3 does about them

Each item was found by reading the Rev 0.2 tree and, where possible, by running
it. Nothing here is speculative: the RTL and the documents were compared field
by field and the RTL was exercised.

## 1. The watchdog kills long protocol waits

Rev 0.2 counted every clock in `S_FETCH`, `S_EXEC`, `S_WAIT` and `S_EDGE`
against a 1,000,000-cycle limit. At 60 MHz that is about 16 ms, so any
`WAIT_EDGE` with a zero timeout that waits longer than 16 ms halted the chip with
`error=1`. The state that exists specifically to wait was the state that the
safety limit destroyed.

Fixed: the counter now advances only in `S_FETCH` and `S_EXEC`. `WAIT` and
`WAIT_EDGE` are bounded by the ISA itself, so they are excluded. The default
limit is 65535 counted cycles (about 1.09 ms at 60 MHz, roughly 32,700
instructions), and the new `WDOG` instruction loads any 16-bit limit at run time
with `WDOG 0` disabling the watchdog entirely.

Test: T16b runs `WDOG 8` followed by an untimed `WAIT_EDGE` that is satisfied 30
cycles later. It must not halt with an error, and it does not. T16a shows a
runaway loop still tripping at the limit.

## 2. A halted or faulted core cannot be reprogrammed

`prog_we` was gated on `state == S_STOP`. `S_HALT` is also a stopped state, so
after a `HALT` or any error the host could not load a new program without a full
reset. For a device whose whole purpose is being reprogrammed, that is a defect,
not a policy.

Fixed: writes are accepted in `S_STOP` and `S_HALT`.

## 3. A running program's bounds depend on a live host input

`instr` and the bounds checks read `prog_valid_words` directly. A host that left
the port driven could change the program length under a running program.

Fixed: `prog_valid_words` is validated at start and latched into
`valid_words_q`; every bounds check and the instruction read use the latch.

## 4. The Rev 0.2 RTL does not parse in Yosys

`import kpe01_pkg::*;` inside a module body is rejected by the Yosys 0.71
SystemVerilog front end (`syntax error, unexpected TOK_IMPORT`). The package and
the module could not be elaborated at all, so no Rev 0.2 simulation or synthesis
was possible with an open-source toolchain.

Fixed: Rev 0.3 uses explicit `kpe01_pkg::NAME` scoping.

## 5. The supplied testbench is inconsistent with its own comments

`verification/tb_kpe01_core.sv` comments the first word as "opcode 7, reg 1" and
then writes `0x1C010007`, which is in fact `SET R1, 7`. The words happen to be
correct; the comments are not. There was also no way to run it: no simulator was
provided or available.

Fixed: Rev 0.3 replaces the unrun testbench with a simulation harness that is
actually built and executed, and with a test suite whose expected values are
derived in the table rather than in prose.

## 6. Housekeeping

`tools/__pycache__/check_hex.cpython-313.pyc` was shipped inside the manifest.
Rev 0.3 does not ship build artefacts. `tools/check_hex.py` rejected opcodes
above 11; it now accepts 0-14.

## Defects found in Rev 0.3 during its own verification

Recorded because the engineering standard is that failures are reported.

- A three-bit literal `3'd8` truncates to zero, so the Rev 0.3 check
  `alu_rs2 < 3'd8` was always false and every ALU register-register instruction
  halted as illegal. Found by the randomized differential run on its first
  execution, fixed by deleting a check that a three-bit field cannot fail.
- The reference model's synchronizer commit read the freshly written stage-1
  value instead of the previous one, collapsing the two-stage synchronizer to
  one stage. Found by the same run, fixed by capturing the old stages first.
- The reference model accepted `DRIVE` to a bidirectional pad configured as an
  input. The RTL correctly rejects it. Found by the same run.
