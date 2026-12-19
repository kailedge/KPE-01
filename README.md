# KPE-01: a programmable protocol emulator

KPE-01 is a small, reprogrammable protocol-emulation engine for the Jane Street /
Tiny Tapeout Protocol Emulator competition. The protocol is an instruction
program; the silicon is a general sequencer with pin control, input
synchronisers and edge-wait logic, not a fixed UART or SPI block. A host loads a
program over a serial frame and the part runs it.

Target: IHP SG13G2 (CMOS5L), 8x4 tiles.

Rated operating frequency: 40 MHz.
Typical-corner timing estimate: 64.46 MHz.
Slow-corner timing estimate: 40.10 MHz.
Fast-corner timing estimate: 98.86 MHz.
Frequency estimates are based on post-route static timing analysis across three
process-voltage-temperature corners.
Slow-corner setup margin at the rated 40 MHz: 60 picoseconds.
Status: physically implemented, functionally verified and timing-closed at 40 MHz.
Antenna cleanup is complete: zero violating nets. The Tiny Tapeout precheck
passes 10 of 10 checks on this tree (CI run 50352748413).

The CI checks on the published commit have not run because no runner was
available. They are pending, not a result: the jobs failed before executing a
single step, which you can see in the Actions tab as zero-step failures.

Evidence in the repository, so it does not depend on the Actions tab:

- `reports/gatelevel-simulation.log` - gate-level simulation of the final netlist,
  the project's own test under cocotb and iverilog with the open IHP cell models,
  passing with 0 failures.
- `reports/timing-3corner/` - post-route static timing for all three corners, from
  the build that carries the antenna diodes.
- `reports/release-status.md` - the freeze checklist, what is met, and what is
  still pending.
- `reports/kpe01-paper.pdf` - the project paper, 6 pages: the design, the
  verification method and results, formal and gate-level verification, the
  physical implementation and timing, the project history, and a section on what
  the results do not establish.
60 MHz operation is not currently timing-closed at the slow corner and is not a
supported operating-frequency claim.

**Revision: Rev 0.4**, which is the Rev 0.3 ISA v3 core plus the serial program
loader and the Tiny Tapeout top level.

## Status

| | |
|---|---|
| Core, ISA v3, assembler, reference model | done, verified in two simulators |
| Serial program loader, full loopback | done, verified in two simulators |
| Synthesis against SG13G2 | measured, no timing analysis available |
| Tiny Tapeout precheck, GDS | **not run** |
| Timing closure | **not claimed**; no STA tool exists in this toolchain |

This is not tapeout-ready. See "What is not done" at the end.

## What is verified

Everything below is measured by running the suite in this tree, not estimated.

```
Core differential suite
  DIRECTED:            38 cases, 106 explicit assertions, 0 failures
  DIRECTED vs MODEL:   38 cases compared,                0 failures
  RANDOM DIFFERENTIAL: 300 cases, 61,680 cycles, 11 fields per cycle, 0 failures
  VERILATOR vs CXXRTL: 338 cases compared,               0 failures

Loader loopback, run independently in both simulators
  magic frame accepted
  deliberately short frame: reports error 8, recovers, answers the next command
  LOAD of a 9-word program, both chunks accepted
  READBACK matches the assembled program before COMMIT
  STATUS: no error, not configured, before COMMIT
  COMMIT accepted the program and left configuration mode
  the loaded program drove a dedicated uo_out pin
  the loaded program drove a bidirectional uio pad
```

The reference model is an independent Common Lisp implementation of the ISA. It
shares no code with the RTL, so agreement between them is real evidence rather
than a restatement.

## Quick start

The toolchain used here is [oss-cad-suite](https://github.com/YosysHQ/oss-cad-suite-build)
(Yosys, Verilator) plus OCaml for the assembler and SBCL for the reference model.

```sh
# assembler
make -C ocaml

# assemble a program
./ocaml/kpeasm programs/handover.kpe build/handover.hex

# core differential suite (directed + reference model + random + two simulators)
python3 verification/run_verification.py --random 300

# loader loopback, both simulators
sh verification/build_loopback.sh
./build/kpe01_loopback          build/handover.hex 4000
./build/vobj/kpe01_loopback_verilator build/handover.hex 4000

# formal properties (SymbiYosys)
sby -f verification/formal/kpe01_core.sby

# synthesis and area against SG13G2
sh synthesis/synth.sh
```

`verification/build_loopback.sh` builds with `-DKPE_DEBUG_PORTS`. The debug ports
are observation-only and are compiled **out** of the submission top, because the
Tiny Tapeout precheck compares the top's port list against `info.yaml`.

## The design

- **ISA v3**: 16-bit instructions, an 8-bit ALU with register-register and
  register-immediate forms, pin drive and sample, edge waits with timeouts, a
  branch, and a runtime watchdog. See `docs/isa.md`.
- **Core**: a 128-word program store, a 7-bit PC, pin input synchronisers, edge
  detection and a watchdog. See `docs/architecture.md`.
- **Loader**: a full-duplex serial frame protocol over `uio[3:0]` in
  configuration mode. Every transfer sends one byte and returns one byte, so a
  reply to command N leaves on the transfer carrying command N+1. See
  `docs/loader-protocol.md`.

### Pad mapping

In configuration mode (`cfg_n` low through reset) `uio[0]` is `cfg_n`, `uio[1]`
`sck`, `uio[2]` `sdi` and `uio[3]` `sdo`. `uio[7:4]` are released. `uo_out` is
held at zero and the core is held stopped.

Once COMMIT succeeds the part leaves configuration mode and the pads belong to
the core: `ui_in` are 8 dedicated inputs, `uo_out` 8 dedicated outputs, `uio` 8
bidirectional pads.

## Measured area

SG13G2 typical, 1.20 V, 25 C, mapped with `abc` against the IHP standard-cell
liberty. These are synthesis numbers, not placed-and-routed numbers.

| Block | Area (um2) |
|---|---:|
| `kpe01_top` wrapper | 355.6 |
| `kpe01_loader` | 31,454.9 |
| `kpe01_core` | 27,462.3 |
| `kpe01_alu` | 1,897.7 |
| `kpe01_progmem` (128x32 flip-flops) | 323,913.3 |
| **Total, submission top** | **380,607.3** |

Debug logic is compiled out of the submission build, so the figure above is
lower than a debug build's. The flip-flop program store is 85% of the design. The alternative measured in
`docs/memory-decision.md` is the `RM_IHPSG13_1P_256x32` SRAM macro at
49,488.5 um2, which would bring the same total to roughly 110,800 um2. The
flip-flop store is the current default; the SRAM variant builds behind a
parameter but the macro is not integrated. That decision is open.

## What is not done

- **No GDS and no precheck run.** `docs/precheck-plan.md` states exactly what
  the first run will execute and what would make it fail.
- **No timing analysis.** The open toolchain here contains no static timing
  analyser. No timing closure is claimed at any clock rate.
- **The SRAM macro is not integrated**, only measured.
- **No physical program loader** (the bit-banged host driver), no board bring-up.
- **Licence.** Apache-2.0, in `LICENSE`, with the holder line "Copyright 2026
  Prasad Gopal", confirmed by the author.

## Licence

Apache-2.0, in `LICENSE`, with the holder line "Copyright 2026 Prasad Gopal". The
licence and the holder line are confirmed by the author.

## Provenance of the AI assistance

This design was produced with substantial AI assistance. `docs/writeup.md`
contains an AI-use disclosure section. That section is a draft awaiting the
author's word-for-word approval, because it is a public claim about his work.

## Where the PDK comes from

The IHP SG13CMOS5L process design kit is not vendored in this repository. It is
open and Apache-2.0 licensed, from IHP-Open-PDK
(https://github.com/IHP-GmbH/IHP-Open-PDK). The synthesis script takes the two
liberty files by path:

    LIB=<pdk>/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/lib/sg13cmos5l_stdcell_typ_1p20V_25C.lib \
    SRAMLIB=<pdk>/ihp-sg13cmos5l/libs.ref/sg13cmos5l_sram/lib/RM_IHPSG13_1P_256x32_c2_bm_bist_typ_1p20V_25C.lib \
    sh synthesis/synth.sh

The hardened build in this repository is produced by the Tiny Tapeout GitHub
action, which supplies the PDK inside its container, so a fresh clone needs the
PDK only to run synthesis locally.
