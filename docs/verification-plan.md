# Verification plan, Rev 0.3

## Method

Two independent checks, both executed by `verification/run_verification.py`.

1. **Directed suite.** 38 assembly programs with 106 explicit expected values on
   named cycles. Programs are assembled by the real OCaml assembler, so the
   assembler is under test as well as the RTL.
2. **Randomized differential.** The same program words and the same per-cycle
   input trace are given to the RTL simulation and to the independently written
   Common Lisp model, and 11 fields are compared on every cycle: PC, all eight
   registers, Z, dedicated pin outputs, bidirectional output, output enable,
   open-drain state, halted, error, sequencer state and the watchdog counter.

Every directed case is also compared cycle by cycle against the model, so a case
that satisfies its explicit expectations but disagrees with the model still
fails.

## Directed coverage

| Item | Test | What it proves |
|---:|---|---|
| 1 | T01 | Reset clears registers, flags, pin enables and open-drain state |
| 2 | T02 | Host writes load the program while stopped |
| 3 | T03 | A write injected during execution is ignored |
| 4 | T04a-e | NOP, SET, CMP, BRANCH, BRANCH_Z and BRANCH_NZ, taken and not taken |
| 5 | T05 | DRIVE to dedicated outputs |
| 6 | T06 | DRIVE to a bidirectional pad in push-pull mode |
| 7 | T07a-b | Open drain drives low, and releases the line |
| 8 | T08 | SAMPLE from a dedicated and a bidirectional input |
| 9 | T09 | Two-stage synchroniser latency, measured at exactly two cycles |
| 10 | T10a-b | WAIT n takes n wait clocks; WAIT 0 behaves as WAIT 1 |
| 11 | T11a-b | WAIT_EDGE completes on a rising and on a falling edge |
| 12 | T12a-b | WAIT_EDGE timeout sets Z, and the edge wins when both land together |
| 13 | T13 | Illegal opcode halts with error |
| 14 | T14a-b | PC running past the program, and a branch target outside it |
| 15 | T15a-b | Program length zero, and a length above the store depth |
| 16 | T16a-b | The watchdog stops a runaway loop, and does not stop a long wait |
| 17 | T17 | HALT holds PC, registers and outputs |
| ALU | T18-T22 | Every ALU operation in both operand forms, and Z from the result |
| ALU | T23-T26 | Reserved fields and an undefined ALU operation are rejected |
| WDOG | T27 | WDOG 0 disables the watchdog |

## Results, seed 20270118

```
DIRECTED:            38 cases, 106 explicit assertions, 0 failures
DIRECTED vs MODEL:   38 cases compared,                0 failures
RANDOM DIFFERENTIAL: 300 cases, 61,680 cycles,
                     11 fields per cycle,             0 failures
VERILATOR vs CXXRTL: 338 cases,                     0 failures
```

The Verilator cross-check runs the same case directories through a second
simulator and compares its trace against the CXXRTL trace with the same 11
fields. It found one real harness flaw on its first run: a randomized case used
`valid_words = 300`, which cannot be expressed on the 8-bit `prog_valid_words`
port at depth 128, and the two simulators truncated it differently. That is a
bad test input rather than a design difference. Both harnesses now reject a
value that does not fit the port, and the generator uses 200.

## What was not run

- No formal verification. The properties sketched in the Rev 0.2
  `kpe01_properties.sv` are not checked by any tool here; yowasp-sby exists but
  no solver was installed or exercised. The property file is kept as a starting
  point, not as evidence.
- No code coverage or toggle coverage.
- No gate-level simulation: the netlist is mapped to SG13G2 cells for area, but
  the gate-level netlist was not re-simulated.
- No assertion of timing.

## Reproducing

```sh
make -C ocaml                      # build the assembler
python3 verification/run_verification.py --random 300 --seed 20270118
```

The RTL simulation binary is built from `verification/sim/kpe01_sim.cc` against
CXXRTL generated from `src/`. The generator command is in
`verification/build_sim.sh`.
