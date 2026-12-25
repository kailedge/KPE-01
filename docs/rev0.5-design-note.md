# Rev 0.5 design note: event capture and a timer

Paper only. No RTL was written for either of these, and none will be before the
18 January deadline. Rev 0.5 is a branch that merges only if the full suite and
the precheck stay green on it; until then this file is a design note, not a plan
of record.

Both subsystems answer the same complaint. A program on this part can observe a
pin only by spending instructions: `SAMPLE` costs two clocks and `WAIT_EDGE`
blocks the sequencer for as long as the edge takes. Anything that has to watch
several lines at once, or measure how long something took, has to be written as
a polling loop that is both slow and awkward. Event capture and a timer are the
two pieces of hardware that remove that.

## 1. Event capture

### Behaviour

Sixteen channels, one per pin: `ui_in[7:0]` and `uio[7:0]`. Each channel
records a transition, its direction, and when it happened, into a small FIFO
that software reads at its own pace.

The capture watches the synchronised pin levels, not the raw pads, so what it
records is what the sequencer sees. That matters: an event that the sequencer
would not have seen is worse than no event, because it would make the capture
and `WAIT_EDGE` disagree about the same edge.

### Timestamp resolution and wrap

One free-running 24-bit counter, incremented every clock. Resolution is one
clock: 25.0 ns at the rated 40 MHz (16.67 ns at the earlier 60 MHz target). It
wraps every 16,777,216 clocks, which is 419.4 ms at 40 MHz (279.6 ms at 60 MHz).

24 bits rather than 16 is deliberate: 16 bits wraps every 1.64 ms at 40 MHz
(1.09 ms at 60 MHz), barely longer than a single 9600 baud byte (10 bits,
1.04 ms), so a program reading a timestamp after a frame could not tell a wrap
from a short interval. 419 ms covers every protocol in this tree with room to
spare.

A wrap is not detectable from the timestamp alone. Software that needs to know
compares two timestamps and treats a smaller second one as a wrap, which is
correct as long as it reads more often than every 279 ms. That limit is stated
here rather than hidden.

### Storage and overflow policy

Eight entries, each 24 bits of timestamp plus 5 bits of channel-and-edge, held
in a 32-bit-wide FIFO.

Overflow policy: the newest event is dropped and a sticky overflow bit is set.
Dropping the newest rather than the oldest is the choice that keeps the record
honest. The oldest entry is the one that explains what led to the burst; the
newest is the one the program can often re-derive by looking at the pin. Either
way the record is incomplete, and the overflow bit is what makes that visible
instead of silent. The bit clears when software writes it.

### Simultaneous events

Two channels can change on the same clock. The capture resolves this by writing
them in ascending channel order, one per clock, so the order is deterministic
and a program can rely on it. If the FIFO has only one entry free, the second
event of the pair is the one dropped and the overflow bit is set.

That is a real limit and it is worth stating plainly: with nine lines changing
in the same clock, the capture records the lowest-numbered ones first and flags
the rest.

### Instructions

Two new opcodes, both using the existing 6-bit opcode field and the existing
A/B layout, so the decoder stays shared:

| Opcode | Mnemonic | A field | B field | Immediate | Semantics |
|---:|---|---|---|---|---|
| 15 | EVENT | - | reg 0-7 | - | Pop the oldest record into the register: bits [4:0] are channel 0-15 and edge, bits [31:5] reserved. Sets Z when the FIFO was empty, in which case the register is unchanged. |
| 16 | EVSTAT | - | reg 0-7 | - | Read the status: bit 0 overflow, bits [4:1] entries currently held. Does not pop. |

The register is eight bits wide, so a 24-bit timestamp cannot be read in one
instruction. Two options, and the note should not pretend one is free:

- Keep `EVENT` as above and add a second read for the timestamp, which means a
  third opcode and a shadow register holding the record being read.
- Or widen the record that `EVENT` returns to 8 bits of timestamp and accept a
  256-clock resolution (4.27 µs), which is too coarse for a 400 kHz I2C bit.

Neither is free. The first costs an opcode and a register; the second costs the
resolution that makes the feature worth having. My preference is the first, and
the extra instruction is `ETIME rd` (opcode 17), which cycles through the
24-bit timestamp of the most recent `EVENT` one byte per read: `[7:0]`,
`[15:8]`, then `[23:16]` (resetting on each `EVENT` pop).

### Area estimate

Method: the cell costs are the measured averages from this design's own
post-synthesis cell report, not a library figure. 4,636 sequential cells occupy
227,112.08 µm², so 49.0 µm² per flip-flop; 13,515 multi-input combinational
cells occupy 190,379.55 µm², so 14.1 µm² per cell.

| Block | Flops | Combinational | Estimate |
|---|---:|---:|---:|
| 16 edge detectors (2 flops each) | 32 | ~40 cells | 2,130 µm² |
| 24-bit timestamp counter | 24 | ~30 cells | 1,600 µm² |
| FIFO, 8 entries x 32 bits | 256 | ~120 cells | 14,240 µm² |
| Control, pointers, overflow | ~20 | ~60 cells | 1,830 µm² |
| **Total** | **~332** | **~250** | **~19,800 µm²** |

That is about 5.2% of the 383,668.9 µm² the part occupies today. It is an
estimate: the real number needs a synthesis run, and the FIFO in particular
could come out 30% either way depending on how the read pointer and the output
mux are written.

### Tests it would need

1. A single edge on one channel, captured with the right channel, the right
   direction and a timestamp that matches a `WAIT` of known length.
2. Two channels changing on the same clock, recorded in ascending order.
3. Overflow: more events than the FIFO holds, with the overflow bit set and
   exactly eight records kept.
4. An empty read, with Z set and the register unchanged.
5. The timestamp wrap, by starting the counter near its maximum.
6. A formal property that no entry is written without a synchronised pin
   transition, which is the property that keeps the capture honest.
7. A regression that the capture and `WAIT_EDGE` agree on the same edge: an
   event recorded for a transition that `WAIT_EDGE` then misses would be a
   defect, and it is the kind that only a combined test finds.

### Risk to what is already verified

The capture taps the synchroniser outputs. The synchroniser is on the path that
`WAIT_EDGE` and `SAMPLE` already depend on, and it is the block whose timing was
hardest to get right. The capture must add a load to it without changing it. The
one-line rule for Rev 0.5: no change to the synchroniser, no change to the edge
detect that feeds `S_EDGE`, and a regression on the existing edge tests before
anything else is attempted.

The second risk is the decoder. Two new opcodes touch the instruction decode
that every other instruction shares, and the ISA has fifteen opcodes that are
all currently exercised. A decode change that narrows an existing case would
show up as a protocol program failing, which is why those programs are the right
regression to run first.

## 2. Timer

### Behaviour

A 16-bit counter that counts clocks, a 16-bit compare value, and a status bit
that sets when the counter equals the compare. Software polls the status instead
of spending instructions counting cycles.

This is not the same thing as `WAIT n`, and the difference is the point: `WAIT`
blocks the sequencer and does nothing else. A timer lets a program measure an
interval while doing other work, which is what a protocol needs in order to
detect a timeout without blocking on it.

### Independence from the sequencer

The counter runs on the clock regardless of the sequencer state: during `WAIT`,
during `WAIT_EDGE`, and during a `HALT`. That is what makes it useful, and it is
what it costs. An independent counter cannot be shared with anything the
sequencer already computes, so it is 32 flops that do nothing else, plus a
16-bit equality comparator that is always toggling.

The alternative, deriving the count from the sequencer's own cycle counter,
would cost almost nothing in area and would stop during `WAIT`, which is exactly
when a program needs it. That alternative is rejected, and the reason is written
down here so it is not re-proposed as an optimisation.

### Instructions

| Opcode | Mnemonic | A field | B field | Immediate | Semantics |
|---:|---|---|---|---|---|
| 18 | TMR | - | reg 0-7 | imm[0] | imm[0]=0 reads the counter's low byte, imm[0]=1 the high byte. |
| 19 | TCMP | reg 0-7 | - | imm[7:0] | Writes one byte of the compare value, imm[0] selecting low or high. |
| 20 | TSTAT | - | reg 0-7 | - | Reads the status: bit 0 = matched, bit 1 = running. Reading clears the match bit. |

Three opcodes rather than one because the register file is eight bits wide and
the timer is sixteen. Pretending otherwise would produce an instruction that
cannot be used.

### Area estimate

Same method as above.

| Block | Flops | Combinational | Estimate |
|---|---:|---:|---:|
| 16-bit counter | 16 | ~10 cells | 925 µm² |
| 16-bit compare | 16 | ~45 cells | 1,420 µm² |
| Status and control | 4 | ~10 cells | 335 µm² |
| **Total** | **36** | **~65** | **~2,700 µm²** |

About 0.7% of 383,668.9 µm². This is the cheap one of the two, and it is the one
I would build first if only one is built.

### Tests it would need

1. The counter advances by exactly the number of clocks a `WAIT` takes,
   including the two clocks of the instruction itself.
2. The compare fires at exactly the programmed delta, not one clock either side.
3. The counter keeps counting through `WAIT_EDGE`, which is the property that
   justifies the area.
4. The match bit clears on read and does not re-assert until the compare value
   changes.
5. A formal property that the counter increments on every clock while not in
   reset.
6. A regression that `WAIT` and the timer agree: a `WAIT 1000` and a timer
   reading must differ by exactly the documented constant, and the test should
   fail if they drift.

### Risk to what is already verified

The timer is the safer of the two. It does not touch the synchroniser, the pin
path or the sequencer's state machine; it is a counter beside the core with
three read/write instructions. The risk is the status bit and the Z flag: every
branch in every program depends on Z, so the timer's match must live in its own
status register and must never write Z. Getting that wrong would break programs
that have nothing to do with the timer, and it would break them silently.

## Headroom, stated plainly

The die is 1,225,257 µm² and synthesis occupies 383,668.9 µm² (31.3%). Post-route
Rev 0.4 measures 1,165,280 µm² of instance area (677,219 µm² standard cells,
488,061 µm² fill, 126,315 µm² antenna diodes) and **does** route cleanly with
zero antenna violations and 10/10 precheck passing — but slow-corner setup
margin at 40 MHz is only **60 ps**.

So the honest constraint on Rev 0.5 is no longer "does not route", it is
**slow-corner timing margin and diode/slew congestion** (1,500 max-slew
violations in `reports/timing-3corner/nom_slow_1p08V_125C/checks.rpt`).
Adding the timer (~2,700 µm²) is small; adding event capture (~19,800 µm²)
should be paired with decoupling `ld_rsel` from the core fetch path or moving
to the `RM_IHPSG13_1P_256x32` SRAM macro (~3.5× smaller than flip-flops).

## The rule this work runs under

Settled by the author on 15 December 2026 and recorded here so it is applied
rather than remembered:

1. **Rev 0.4 is the frozen submission baseline.** Only flow-level configuration
   changes are allowed on it: sizing, routing, density. No RTL, no instruction,
   no port. A change of any other kind waits for the branch.
2. **Rev 0.5 lives on a branch.** It merges only if the full suite stays green
   and a precheck passes on the merged design, with the baseline already banked,
   so a bad merge costs the branch and not the submission.
3. **Every experiment states its measurable claim before it starts**, in this
   file, so the result can be judged against something written down rather than
   interpreted afterwards.

The claims for the three planned subsystems, stated in advance:

| Subsystem | Measurable claim |
|---|---|
| Event capture | Edge-to-capture latency, in clocks, from a synchronised pin transition to a FIFO entry being readable; and timestamp resolution in nanoseconds. |
| Timer | A program can measure an interval of a running signal without spending instructions on it: the interval is read from the timer while the sequencer does other work, and the count matches the measured waveform. |
| Second execution context | A protocol running in one context loses nothing while another runs: the same frame is decoded correctly with a second program active as with the part idle. |

## What has to be true before either is built

1. Rev 0.4 is green: full suite, precheck, GDS, gate-level test.
2. The Rev 0.5 branch carries both subsystems behind a build switch, so the
   Rev 0.4 bitstream can still be produced from the same tree.
3. The area estimates above are replaced by a synthesis number on the branch,
   and the report quotes the measured figure rather than this one.
4. The existing protocol programs still pass unchanged. If any of them needs a
   change to keep working, the change is a defect in the new logic, not in the
   program.
