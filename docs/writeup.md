# KPE-01: submission write-up

**Draft.** The AI-use disclosure in section 8 is a placeholder for the author's
own words and must be approved word for word before this is published.

---

## 1. What this is

KPE-01 is a programmable protocol emulator. Rather than implementing one
protocol in silicon, it runs a program that drives pins, samples pins, waits for
edges with a timeout, and branches. A new protocol is a new program, loaded over
a serial frame at power-up.

The design target is IHP SG13G2, 8x4 Tiny Tapeout tiles.

Rated operating frequency: 40 MHz.
Typical-corner timing estimate: 64.46 MHz.
Slow-corner timing estimate: 40.10 MHz.
Fast-corner timing estimate: 98.86 MHz.
Frequency estimates are based on post-route static timing analysis across three
process-voltage-temperature corners.
Slow-corner setup margin at the rated 40 MHz: 60 picoseconds.
60 MHz operation is not currently timing-closed at the slow corner and is not a
supported operating-frequency claim.

Status: physically implemented, functionally verified and timing-closed at 40 MHz.
Antenna cleanup is complete: zero violating nets. The Tiny Tapeout precheck
passes 10 of 10 checks on this tree (CI run 50352748413).

The problem it addresses: a fixed-function protocol block is obsolete the moment
the protocol revision changes. A sequencer with enough pin control to express the
timing of a protocol is reusable, and the cost of a new protocol becomes a
program rather than a new chip.

## 2. Architecture

```
  ui_in[7:0] ──► synchronisers ──► edge detect ──┐
                                                 ▼
  uio[7:0]  ◄─► pad mux ◄──────────────► core (sequencer + ALU + watchdog)
                        │                        │
                        │                        ▼
                        │                 program store 128 x 32
                        │                        ▲
                        └──► loader ◄────────────┘
                              uio[3:0] in configuration mode
```

- **Program store**: 128 words of 32 bits, flip-flop based. A single read port is
  shared between the core's fetch and the loader's readback, selected by
  `prog_rsel`.
- **Core**: 7-bit PC, 8-bit ALU, pin drive/sample, edge detection with timeout,
  branch, and a runtime watchdog.
- **Loader**: a byte-oriented serial frame engine with CRC-16-CCITT, a staging
  buffer and a commit step that checksums the whole image before starting it.
- **Pad mux**: in configuration mode the pads belong to the loader; after COMMIT
  they belong to the core.

## 3. ISA v3

16-bit instructions. Highlights:

- An 8-bit ALU with register-register (opcode 12) and register-immediate
  (opcode 13) forms.
- `DRIVE` for dedicated outputs and bidirectional pads, `PIN_MODE` for pad
  direction and open-drain, `SAMPLE` and `WAIT_EDGE` with a timeout count.
- A runtime watchdog load (opcode 14), so a protocol wait can be longer than any
  compile-time constant.

Full encoding and semantics: `docs/isa.md`.

## 4. The loader protocol

A full-duplex frame protocol. Every transfer sends one byte and returns one byte,
so the reply to command N is clocked out during the transfer that carries command
N+1. There is no separate reply phase and no discard counter, which removes an
entire class of framing-alignment bug.

Commands: `MAGIC`, `LOAD`, `COMMIT`, `START`, `READBACK`, `STATUS`, `RESET`, and
`IDLE` (`0xFF`, a bare byte carrying no payload and no checksum).

Three decisions shape it:

- **COMMIT also starts the program.** START remains as a separate command that
  restarts from address zero.
- **READBACK reads the staged words before COMMIT.** The core is held stopped
  for the whole of configuration, so a LOAD cannot disturb a running program.
- **The magic frame is required in addition to `cfg_n`.** A floating pad at
  power-up cannot wedge the part in configuration mode.

Reply timing is a contract, not a race: a reply is queued when the command
completes, the shifter loads the next queued byte at the next byte boundary, and
the host reads it on the following transfer. Because a byte is only ever loaded
at a boundary, an idle transfer can only ever return `0xFF`.

Error codes: 1 bad opcode, 2 bad length, 3 CRC mismatch, 4 address out of range,
5 frame timeout, 6 magic frame required, 8 incomplete LOAD payload. Error 7 was
removed because it cannot occur: the loader waits in its data state for the
bytes it was promised, so a short frame times out there and is reported as 8.

Full detail: `docs/loader-protocol.md`.

## 5. Verification

Three independent descriptions of the same behaviour:

1. the RTL,
2. an independent Common Lisp reference model of the ISA, sharing no code with
   the RTL,
3. two independent simulators, Yosys CXXRTL and Verilator.

and two independently written harnesses for the loader.

```
Core differential suite
  DIRECTED:            38 cases, 106 explicit assertions, 0 failures
  DIRECTED vs MODEL:   38 cases compared,                0 failures
  RANDOM DIFFERENTIAL: 300 cases, 61,680 cycles, 11 fields per cycle, 0 failures
  VERILATOR vs CXXRTL: 338 cases compared,               0 failures

Loader loopback (both simulators, separate drivers)
  magic frame accepted
  deliberately short frame: reports error 8, recovers, answers the next command
  LOAD of a 9-word program, both chunks accepted
  READBACK matches the assembled program before COMMIT
  STATUS: no error, not configured, before COMMIT
  COMMIT accepted the program and left configuration mode
  the loaded program drove a dedicated uo_out pin
  the loaded program drove a bidirectional uio pad
```

The loader loopback is a real end-to-end test: it assembles a program with the
OCaml assembler, loads it over the serial frame into a simulated part, reads it
back, commits it, and then checks that the running program toggles both a
dedicated output and a bidirectional pad. The pin waveform is printed as it runs.

```
Commit-length sweep (both simulators, every build)
  32 lengths, 1 to 32 words: ACK reads 00, pads stay with the loader for the
  whole ACK transfer, configuration mode is released afterwards, program reaches
  its HALT

Protocol programs (real RTL, pins captured cycle by cycle and decoded)
  uart_tx     4167 clocks per bit, every edge on a boundary (9599.23 baud at the 40 MHz rating, 0.008 percent error)
  uart_rx     receives and echoes 0xA5 0x3C 0x00 0xFF 0x81 0x55 correctly
  spi_master  mode 0, 8 clocks at exactly 40 clocks (1 MHz at 40 MHz), 0xA5 out, 0x3C in
  i2c_master  100 kHz: START, 9 clocks at 400 clocks each, 0xA5, ACK read, STOP
```

A fourth protocol was written **after the RTL was frozen**, to test the claim that
matters most for this competition: that the chip is reprogrammable rather than a
fixed peripheral. It is a PS/2 device that generates the clock itself and sends
an eleven-bit frame, and it needed no new instruction, no new port and no change
to the core or the loader. Every instruction it uses was already in ISA v3 before
the freeze. The test decodes the captured waveform: eleven falling edges, every
bit period exactly 3200 clocks (12.5 kHz at the 40 MHz rating), start bit 0, the byte 0x1C
least significant bit first, odd parity and a stop bit of 1.

That exercise also exposed two things worth recording, because they are the kind
of thing a user of this chip will hit:
- a register is eight bits wide, so an eleven-bit frame does not fit in one, and
  the first attempt silently lost the stop bit;
- a shift amount is three bits wide, so the largest shift is seven. The
  assembler accepted a shift by ten and the hardware shifted by two. That was a
  defect in the assembler rather than the ISA, and it is fixed: an out-of-range
  shift is now rejected with the field and the legal range named, and the
  rejection is covered by a test rather than assumed.

### Formal verification

SymbiYosys is in the toolchain and the properties are now partly proved. The
inputs are left free, so the solver explores every program and every pin value
rather than the handful a testbench would pick. Reset is modelled as asserted and
then released, because leaving it free starts the design in an uninitialised
state and produces counterexamples about the harness.

| Property | Status |
|---|---|
| No instruction is executed from outside the loaded image | **proved** |
| Running off the end halts the core with the error flag set | **proved** |
| Halt is sticky until reset or a new start | **proved** |
| An error always implies halted | **proved** |
| An open-drain pad is never driven high | **unproved**, solver returned UNKNOWN |
| Configuration mode is not released while a reply is outstanding | **unproved**, solver returned UNKNOWN |
| Watchdog expiry implies halted and error | **not written** |

The two unproved properties are not failures and are not passes: the solver ran
out of budget without deciding, and with `abc pdr` it did not finish inside the
time available. They are recorded as unproven rather than argued.

Formal earned its place once and cost a lot to get there. It found a real defect:
a pad switched to open drain while holding a one from push-pull mode would drive
the line high, which is reachable from the ISA with `DRIVE` then `PIN_MODE`. That
is fixed at the pins, where the open-drain state now masks the output. Against
that, four of the seven harness failures along the way were bugs in the harness
rather than the design: a port missing from an instantiation that became a
floating wire, an uninitialised history register, a monitor comparing against the
free input instead of the value the core latches, and a seven-bit truncation of
the image size that turned 128 into 0. Every Verilog file in the tree now begins
with `default_nettype none`, so the first of those is a compile error rather than
a silent wire.

The commit-length sweep exists because of a real defect. Releasing
configuration mode used to be inferred from a flag plus `tx_done`, so whether
the ACK reached the host depended on how long the commit walk took: programs of
ten words or fewer answered, and eleven or more had the pads handed to the core
mid-byte, which the host read as a `01` NAK. It was invisible because the only
program the loopback had ever loaded was nine words long. The release now comes
from an explicit state that counts the ACK transfer's own falling edges, and the
sweep commits a program at every length on every build so a length-dependent
answer cannot come back.

The protocol programs are checked by decoding the pins, not by reading the
program's registers. Each test captures the waveform on every clock and then
measures it against the arithmetic in `docs/protocol-programs.md`: the bit period
for the baud rate, the clock period for the bus, and every edge against a whole
bit boundary. That is what caught three defects that reading the code would not
have:
- the UART transmitter ran at 6258 clocks per bit, a baud of 9588, because the
  wait constant was wrong;
- the last UART data bit was six clocks short, because leaving the bit loop
  skips three instructions that every other iteration executes, which put the
  stop edge early. This only appears for a byte whose last data bit is zero, so
  a single test byte was not enough to see it;
- the I2C master produced no STOP edge at all, because SDA was already released
  after the acknowledge clock and releasing it again changed nothing.

The fourth defect was in a test rather than in the design, and is worth
recording because it is the failure mode a verification effort is most likely to
hide: the first version of the UART decoder measured the bit period from the
start bit's low run. That low run is a property of the data, not of the baud
rate: a byte whose first data bit is 0 holds the line low for two bit periods,
and 0x00 holds it low for nine. So the check passed 0xA5, mis-measured 0x00, and
would have reported a baud error that did not exist. It now checks every edge
against the expected period instead. The lesson is that a test can measure the
wrong quantity and still look like it is checking something.

A note on method: three defects in this project were found only because the
harness asserted that a signal actually moved. A trace that never changes reads
as "stuck", not as "fine", and an assertion aimed at the wrong pin looks like
coverage. Two of the defects were in the harness rather than the RTL, which is
the expected ratio and the reason the two drivers are written independently.

## 6. Measured results

SG13G2 typical, 1.20 V, 25 C, `abc` against the IHP standard-cell liberty.
Synthesis numbers, not placed-and-routed. Everything below was measured in one
run on this tree, so the figures belong to the same build.

**Headline: the flattened submission top `tt_um_kpe01` measures 383,668.9 um2 of
cell area.** That is 31.3% of the 1,225,257 um2 8x4 die from the tooling's own
tile table, and 38.4% of the round 1 mm2 the competition brief quotes. Both
percentages are cell area before clock tree and routing, so a placed design will
be larger.

The table is per-block, measured by making each block its own top. It is not
additive, and adding it up will not give the headline:

| Block, measured as its own top | Area (um2) |
|---|---:|
| `tt_um_kpe01` (flattened, the headline) | **383,668.9** |
| `kpe01_top` (flattened) | 383,191.3 |
| `kpe01_loader` | 28,555.3 |
| `kpe01_core` (contains the ALU and the program store) | 354,068.6 |
| `kpe01_alu` (inside the core figure above, not additional) | 1,897.7 |
| `kpe01_progmem_ff` (not additive, see below) | 646,333.7 |

Why the numbers do not add up:

- `kpe01_core` contains the ALU and the program store, so listing the ALU and the
  store separately would count them twice. `kpe01_loader` plus `kpe01_core`
  comes to 382,623.9, which is 1,045.0 um2 below the flattened top: flattening
  lets `abc` share logic across the boundary that each block had to build for
  itself.
- `kpe01_progmem_ff` measured alone is larger than the whole design, which looks
  absurd until you see why: in isolation `abc` maps its read multiplexer without
  the surrounding sharing, so the same 4,096 flip-flops cost far more there than
  in context. In the flattened design the sequential elements are 227,063.1 um2,
  59.2% of the total, and that is the number to trust for the store's real cost.

The flip-flop program store dominates the design. The measured alternative is the
`RM_IHPSG13_1P_256x32` SRAM macro at 49,488.5 um2, which would bring the total to
roughly 110,800 um2, a 3.5x reduction. See `docs/memory-decision.md`.

An earlier revision of this document quoted 380,607 um2 as the total. That was a
measurement of an earlier tree, before the loader gained the explicit commit
state; the figure above supersedes it and both were produced by the flow
described here.

No timing analysis has been run and no timing closure is claimed. The open
toolchain used here contains no static timing analyser.

## 7. What is not done

- No GDS, no Tiny Tapeout precheck run. `docs/precheck-plan.md` states exactly
  what the first run executes and what would make it fail.
- No static timing analysis.
- Formal verification covers four core properties. Three more are written or
  planned and remain unproved: the open-drain property and the loader ACK
  property returned UNKNOWN, and the watchdog property is not written. See the
  table in section 5.
- The SRAM macro is measured but not integrated.
- No board bring-up and no physical host driver.

## 8. AI-use disclosure

This project was built with substantial AI assistance, and I want to be specific about what that means rather than leave it as a footnote. The architecture, the instruction set and the trade-offs were developed in a back-and-forth between me and several large language models, which I used to test and challenge my own design decisions. The RTL, the OCaml assembler, the Common Lisp reference model, the verification harnesses and the documentation were largely written by an AI assistant working under my direction, from my specifications and decisions. I set the architecture, the ISA, the loader protocol and the memory trade-off, reviewed the work, and decided what counted as done. The verification results in this document are produced by running the code in this repository, and every number quoted here can be reproduced by the commands in the README. Where the design is not verified, this document says so.
