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

The demo board must be clocked at 40 MHz. The RP2350 on the board generates the
clock by dividing its 120 MHz core clock by a whole number, and 120/3 = 40 MHz
exactly. The board's default 60 MHz is above the frequency this part closes at,
and 60 MHz is not a supported operating frequency.
Status: physically implemented, functionally verified and timing-closed at 40 MHz.
Antenna cleanup is complete: zero violating nets. The Tiny Tapeout precheck
passes 10 of 10 checks on the exact published commit `6660c6e` (CI run
50450294399: gds, precheck, gate-level and docs passed; viewer failed on GitHub
Pages 404 before being disabled). On the current head `bffc94d`, CI run
50865725774 passes all 4 enabled jobs (`gds`, `precheck`, `gl_test`, `docs`)
green. Every job in the workflow now passes; the pages viewer job was disabled
because it deploys to GitHub Pages, which is not enabled for this repository.

The part has not been fabricated. The shuttle is March 2027, so nothing here is a
measurement of silicon: the timing numbers are post-route static analysis and the
gate-level result is simulation against the open PDK cell models.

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
| Synthesis and placed-and-routed area | measured: synthesis areas in Measured area, P&R instance area below them |
| Tiny Tapeout precheck, GDS | done: GDS built, precheck 10 of 10, run 50865725774 (all 4 jobs green) |
| Post-route timing, three corners | done: closed at 40 MHz, 60 ps slow-corner setup margin |
| Fabricated silicon | not done; the shuttle is March 2027 |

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

```
Formal properties, SymbiYosys
  26 configurations, 26 pass
  the watchdog trip is proved from reset with no depth bound (abc pdr)
  the bounded run at depth 40 stays in the suite as its counterpart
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

- **ISA v3**: one 32-bit instruction word per instruction (6-bit opcode, 5-bit A,
  5-bit B, 16-bit immediate) in a 128-word store, an 8-bit ALU with
  register-register and register-immediate forms, pin drive and sample, edge
  waits with timeouts, a branch, and a runtime watchdog. See `docs/isa.md`.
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
liberty. Each row is a separate synthesis of that block as its own top, so the
rows overlap and do not sum to the total: `kpe01_core` is measured without the
instruction store, which has its own row, and `kpe01_alu` is measured on its own
and also sits inside `kpe01_core`. The total is a flattened synthesis of the
submission top `tt_um_kpe01`, not the sum of the rows. These are synthesis
numbers, not placed-and-routed numbers; re-running the same sources with Yosys
0.71 gives 383,635 um2 for that top, about 0.8% higher, so read them as within a
percent rather than exact.

| Block | Area (um2) |
|---|---:|
| `kpe01_top` wrapper | 355.6 |
| `kpe01_loader` | 31,454.9 |
| `kpe01_core` | 27,462.3 |
| `kpe01_alu` | 1,897.7 |
| `kpe01_progmem` (128x32 flip-flops) | 323,913.3 |
| **Total, submission top** | **380,607.3** |

Debug logic is compiled out of the submission build, so the figure above is
lower than a debug build's. These are synthesis areas and count logic only; after
place and route the same design measures 1,165,280 um2 of instance area on a
1724.16 x 710.64 um die (1,225,257 um2), of which 677,219 um2 is standard cells, 488,061 um2 fill
and 126,315 um2 antenna diodes (run 50347760832 at commit 7ca15e4).

The flip-flop program store is 85% of the design. The alternative measured in
`docs/memory-decision.md` is the `RM_IHPSG13_1P_256x32` SRAM macro at
49,488.5 um2, which would bring the same total to roughly 110,800 um2. The
flip-flop store is the current default; the SRAM variant builds behind a
parameter but the macro is not integrated. That decision is open.

## What is not done

- **No fabricated silicon.** The shuttle is March 2027. Every timing number here
  is post-route static analysis and every functional number is simulation.
- **60 MHz is not closed at the slow corner.** The slow-corner estimate is
  40.10 MHz, so 40 MHz is the rated frequency and 60 MHz is not a supported claim.
- **The 60 ps slow-corner setup margin is not generous headroom.** It is the
  principal qualification on the 40 MHz claim.
- **The SRAM macro is not integrated on Rev 0.4**, only measured (a cycle-exact
  prefetch implementation lives on the `rev0.5` branch).
- **No physical board bring-up yet.** Host frame loader and RP2350 bring-up
  scripts live under `host/`.

## Licence

Apache-2.0, in `LICENSE`, with the holder line "Copyright 2026 Prasad Gopal". The
licence and the holder line are confirmed by the author.

## Provenance of the AI assistance

This design was produced with substantial AI assistance. `docs/writeup.md`
contains the AI-use disclosure, in the author's approved words.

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
