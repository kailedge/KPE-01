# KPE-01: a programmable protocol emulator

KPE-01 is a small, reprogrammable protocol-emulation engine for the Jane Street /
Tiny Tapeout Protocol Emulator competition. The protocol is an instruction
program; the silicon is a general sequencer with pin control, input
synchronisers and edge-wait logic, not a fixed UART or SPI block. A host loads a
program over a serial frame and the part runs it.

Target: IHP SG13G2 (CMOS5L), 8x4 tiles, 60 MHz.

**Revision: Rev 0.4**, which is the Rev 0.3 ISA v3 core plus the serial program
loader and the Tiny Tapeout top level.

## Status

| | |
|---|---|
| Core, ISA v3, assembler, reference model | done, verified in two simulators |
| Serial program loader, full loopback | done, verified in two simulators |
| Synthesis against SG13G2 | measured: post-route cell area 457,840 um2, 39.3% utilisation of the 8x4 tile |
| Tiny Tapeout precheck, GDS | **passed**: precheck 10/10 checks, GDS built (run 49476450983, see `PROVENANCE.md`) |
| Timing closure | **not claimed**. The precheck-passing build was hardened with the design's own clock deliberately unconstrained, so its internal register-to-register paths were never timed; the clock-constrained build failed setup at the slow corner (details and numbers in `PROVENANCE.md`) |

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

- **GDS and precheck: done.** Run 49476450983 on commit `c25e54c` built the GDS
  and passed all ten precheck checks; `PROVENANCE.md` records the artifacts and
  their hashes. The workflow is red overall only because its viewer job failed
  at checkout.
- **No timing closure.** The GDS above was hardened with the design's own clock
  deliberately unconstrained (`hardening-clock.json`), so its
  register-to-register paths were never timed. A later build that constrained
  `clk` at 16.67 ns failed setup at the slow corner, worst slack -7.534 ns over
  213 endpoints, with hold, DRC and LVS passing; that build produced no
  submitted GDS. See `PROVENANCE.md`. No timing closure is claimed at any clock
  rate.
- **The SRAM macro is not integrated**, only measured.
- **No physical program loader** (the bit-banged host driver), no board bring-up.
- **Licence.** Apache-2.0, in `LICENSE`, with the holder line "Copyright 2026
  Prasad Gopal", confirmed by the author.

## Licence

Apache-2.0, in `LICENSE`, with the holder line "Copyright 2026 Prasad Gopal". The
licence and the holder line are confirmed by the author.

## Provenance of the AI assistance

This design was produced with substantial AI assistance. The AI-use disclosure
in `docs/writeup.md` section 8 is the text the author approved on 14 December
2026, and it appears word for word in the public report.
