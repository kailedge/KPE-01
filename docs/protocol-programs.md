# Protocol programs: the arithmetic behind each bit period

Fourteen programs in KPE assembly, each with a test that decodes the waveform
cycle by cycle rather than trusting that the program assembled. This file
carries the timing arithmetic so a reader can check the numbers against the
clock instead of taking them on trust.

Every one of them was written against a frozen RTL. No program in this file
needed a new instruction, a new port or a change to the core, which is the
evidence that the part is reprogrammable in the sense the competition means:
the behaviour on the pins is decided by the program, not by the silicon.

## The assumptions, stated plainly

- Clock: 60 MHz. That is the Tiny Tapeout board clock as measured, 60 MHz at
  +92 ppm. Nothing here depends on the ppm figure; it is stated so the baud
  error can be computed if anyone wants it.
- UART baud: 9600. 60,000,000 / 9600 = 6250 exactly, so the UART bit period is
  a whole number of clocks and needs no rounding. A baud rate that did not
  divide evenly would force a choice between a fractional wait and a baud error,
  and that choice would be documented here rather than hidden.
- Instruction cost: two clocks per instruction, one fetch and one execute.
  `WAIT n` costs n clocks in the wait state plus those two, so `WAIT n` holds
  the program for exactly n + 2 clocks. Both figures below are confirmed by
  measurement, not assumed: the measured periods came out at exactly the
  computed value on the first correction.

## UART transmitter (`programs/uart_tx.kpe`)

Frame: one start bit low, eight data bits LSB first, one stop bit high, idle
high. Sends 0xA5 once and halts. TX is `uo_out[0]`.

The bit period is the time between two consecutive `DRIVE` instructions that
put a bit on the pin, so every instruction between them counts.

Start bit to first data bit:

    DRIVE (2) + WAIT 6240 (6242) + SET (2) + AND (2) + BRANCH_Z (2) + DRIVE (2)
    = 6250 clocks

One data bit to the next, taken through the loop:

    BRANCH (2) + WAIT 6232 (6234) + SHR (2) + SUB (2) + BRANCH_Z (2)
    + BRANCH (2) + AND (2) + BRANCH_Z (2) + DRIVE (2)
    = 6250 clocks

The two paths through the bit decision are the same length: a one takes
`DRIVE` + `BRANCH`, a zero takes `DRIVE` + `NOP`, four clocks each. That padding
is not tidiness. Without it the bit period would depend on the data, which is a
real UART defect: the receiver samples at a fixed rate and a long run of ones
would drift against it.

The last data bit needs its own padding. Leaving the loop takes `BRANCH_Z` and
goes straight to the stop-bit `DRIVE`, skipping the `BRANCH`, `AND` and
`BRANCH_Z` that every other iteration walks, so without help the last data bit
is six clocks short and the stop edge lands six clocks early. Three `NOP`s on
the exit path put it back on the boundary. This only shows up for a byte whose
last data bit is 0, because otherwise the line is already high and there is no
edge to measure. It was found by running the check against six byte patterns,
not one.

Measured on the real waveform: the start bit and every data bit are 6250 clocks,
and every edge in the frame falls on a whole-number bit boundary counted from
the start edge. The test fails if any edge is off by more than two clocks, so a
loop whose period drifts as it runs cannot pass.

The first version of this program was wrong and the waveform test caught it: it
used `WAIT 6248` for the start bit and `WAIT 6240` in the loop, which measured
6258 clocks per bit, a baud of 9588 rather than 9600. The two paths happened to
agree with each other, so only the measurement against the clock exposed it. The
wait constants are now derived from the instruction count above.

## UART receiver (`programs/uart_rx.kpe`)

RX is `ui_in[0]`. The program blocks in `WAIT_EDGE 0, FALLING, 0` until the
start edge arrives, then waits 1.5 bit periods to land on the centre of bit 0,
samples each bit with `SAMPLE`, and assembles the byte LSB first by shifting the
accumulator right and putting the new bit at the top.

Sampling to the next sampling:

    SAMPLE (2) + SHR (2) + SHL (2) + OR (2) + WAIT 6234 (6236)
    + SUB (2) + BRANCH_Z (2) + BRANCH (2) + SAMPLE (2)
    = 6250 clocks

It then transmits the byte back with the same loop as the transmitter, so the
test can compare the waveform it produced with the waveform the chip produced.
That comparison is the point: a register read would only show that the program
ran, while an echo shows the receive and transmit paths agree on the same clock.

The start-edge wait also means the test does not have to align the frame to a
particular cycle: the receiver synchronises itself to the falling edge. That is
how a real UART works, and it is why the test can present a frame at any time
after the program starts.

Checked with six byte patterns: 0xA5, 0x3C, 0x00, 0xFF, 0x81, 0x55. Each one is
sent as an exact 6250-clock frame, and the echo must decode to the same byte
with every edge on a bit boundary. The patterns are chosen for what they expose:
0x00 and 0xFF are all-zeros and all-ones, which leave the line in one state for
nine bit periods and break any decoder that assumes the start bit is a one-bit
low pulse; 0x55 and 0x3C alternate; 0x81 has the first and last data bits set.

## SPI master (`programs/spi_master.kpe`)

Mode 0, MSB first. SCK is `uo_out[1]`, MOSI is `uo_out[2]`, CS is `uo_out[3]`,
MISO is `ui_in[1]`. Mode 0 means the clock idles low, the master changes MOSI
while the clock is low, and both sides sample on the rising edge.

1 MHz SCK at 60 MHz is 60 clocks per bit, 30 per half period. The half-period
wait was found by measurement: the first attempt used `WAIT 21` and `WAIT 22`
and produced 75 clocks per bit, so the wait constants are now 14 each, which
gives exactly 60.

Checked: eight clock pulses at exactly 60 clocks each, CS asserted before the
first and released after the last, MOSI carrying 0xA5 and changing only while
the clock is low, and the receive path checked by driving MISO with a different
byte (0x3C) on the clock edges and requiring the program to have received it.
The MISO drive uses the clock edges measured in a first pass, so the test does
not have to guess when the program samples.

## PS/2 device (`programs/ps2_device.kpe`)

Written after the RTL was frozen, deliberately: it uses only instructions that
already existed, which is the claim the competition is scoring. Nothing in the
core or the loader changed to make it work.

Clock is `uo_out[1]` and data is `uo_out[2]`. PS/2 is two open-drain lines with
pull-ups, and the device generates the clock. A frame is eleven bits: start 0,
eight data bits least significant first, an odd parity bit, and a stop 1. The
data line changes while the clock is high and the host samples on the falling
edge.

12.5 kHz at 60 MHz is 4800 clocks per bit, 2400 per half period. Every bit period
measures exactly 4800.

Two things this program had to work around, both worth knowing:

- A register is eight bits wide, so an eleven-bit frame does not fit in one. The
  eight data bits are shifted out of a register and the start, parity and stop
  bits are sent explicitly. The first attempt tried to build the whole frame in
  a register and silently lost the stop bit, because the shift that should have
  set bit 10 produced zero: a register cannot hold it.
- A shift amount is three bits wide, so the largest shift is seven. The
  assembler accepts `SHL R3, R3, 10` and the hardware shifts by two, which is a
  silent truncation rather than an error. That is a defect in the assembler, not
  in the ISA: the assembler is supposed to reject an out-of-range field. Until it
  does, shifts larger than seven have to be built in steps.

Like the UART, the straight-line paths at the ends of the frame need padding: the
start bit, and the parity and stop bits, are not loop iterations, so they are
short by the instructions the loop spends on its own control. Without the
padding the first bit period is four clocks short and the last two are eight and
fourteen short. The test checks every period, which is how that was found.

## I2C master (`programs/i2c_master.kpe`)

SCL is bidirectional pad 0 and SDA is pad 1, both open drain. That is the point
of the bus: a device can only pull a line low, and a pull-up brings it high when
nobody is pulling. So `DRIVE x, 0` pulls the line low and `DRIVE x, 1` releases
it. Releasing rather than driving high is what lets a slave hold SDA low to
acknowledge without two devices driving against each other.

100 kHz at 60 MHz is 600 clocks per bit, 300 per half period. Every SCL phase
measures exactly 300.

The check reads `uio_oe`, not `uio_out`: with open drain the output value stays
zero and the enable is what says who is pulling the line low. Reading `uio_out`
would show a constant zero and prove nothing.

Checked: both lines released before the transfer, a START with SDA falling while
SCL is high, eight data clocks carrying 0xA5 MSB first, SDA released during the
ninth clock so a slave can acknowledge, the acknowledge read back as zero when
the pad input is pulled low, and a STOP with SDA rising while SCL is high.

Two defects here were found by the test rather than by reading the code:
- The first version produced no STOP edge at all. After the acknowledge clock
  SDA was already released, so releasing it again for the stop changed nothing
  and a real slave would have seen the bus go idle instead of a stop. SDA is now
  pulled low before the stop, while SCL is low, which is a legal data change.
- The first version of the check counted the stop's own clock edge as a ninth
  data clock. A stop is made by raising SCL and then releasing SDA, so it has an
  edge of its own and the byte has nine clocks, not ten.

## SPI modes 1, 2 and 3 (`programs/spi_master_mode{1,2,3}.kpe`)

The same 1 MHz transfer, 60 clocks per bit, with the clock phase and polarity
changed. What changes is which edge carries the data and which edge samples it:

| Mode | CPOL | CPHA | clock idles | master changes data on | slave samples on |
|---|---|---|---|---|---|
| 0 | 0 | 0 | low | trailing (falling) | leading (rising) |
| 1 | 0 | 1 | low | leading (rising) | trailing (falling) |
| 2 | 1 | 0 | high | trailing (rising) | leading (falling) |
| 3 | 1 | 1 | high | leading (falling) | trailing (rising) |

Modes 1 and 3 keep the mode 0 loop shape and move the sample into the second
half of the period: `DRIVE` the clock to its leading level, `WAIT 24` (26
clocks), `DRIVE` it back, `SAMPLE` there, then the loop overhead and `WAIT 4`
(6 clocks). The period is 60 clocks, and the two halves are 30 and 30.

Mode 2 is the one that needs a different loop. CPHA=0 changes the data on the
trailing edge, so the next bit has to be computed during the low half and driven
immediately after the clock rises. The first version computed the bit after the
rising edge, which put every data change about 16 clocks late: the bit period
was right and the data was right, and the mode check rejected it because the
change was not on the edge the mode names. The wait constants are 14 and 14,
which gives 30-clock halves and a 60-clock period.

Measured: all seven bit periods in each mode are exactly 60 clocks, the idle
level is the one CPOL names, and every data change is within six clocks of the
edge CPHA names.

The mode check is the same script for all four modes, parameterised by (CPOL,
CPHA), and the suite runs every program against every mode it was not written
for and requires all twelve pairings to fail. The mode 0 program judged as mode
1 fails on both the change edge and the received byte; the mode 2 program judged
as mode 0 fails on the idle level and the change edge.

## UART at 19200 (`programs/uart_tx_19200.kpe`)

60,000,000 / 19,200 = 3125 exactly, so the second baud rate is also a whole
number of clocks and needs no rounding. The constants scale from the 9600
program by exactly two: `WAIT 3115` after the start bit (3115 + 10 of overhead
= 3125), `WAIT 3107` in the loop (3107 + 18 = 3125), and the same three `NOP`s
on the loop exit, because the exit is six clocks short for the same reason.

Measured: every edge in the frame lands on a 3125-clock boundary counted from
the start edge, and the frame decodes to 0xA5.

A rate that did not divide evenly, such as 38400 (1562.5 clocks), would force a
choice between a fractional wait and a baud error. That choice is not made here.

## I2C at 400 kHz (`programs/i2c_master_fast.kpe`)

400 kHz at 60 MHz is 150 clocks per bit, and the split is deliberately not even.
Fast-mode I2C requires SCL low for at least 1300 ns, which is 78 clocks at
60 MHz, so an even 75/75 split is 50 ns short of the specification even though
its period is exactly right. The program runs 80 clocks low (1333 ns) and 70
clocks high (1167 ns, against a 600 ns minimum).

The first version of this program was split evenly, and the period check passed
it. That is the reason the I2C checker now asserts the specification minima
rather than comparing each half against half the period: a check that only
looks at the period cannot see this defect at all.

Measured: eight bit periods of exactly 150 clocks, SCL low 80 clocks and high
70 clocks on every bit, and the same byte, acknowledge and STOP as the 100 kHz
program.

## UART framing error (`programs/uart_rx_err.kpe`)

The receiver samples the stop bit at the centre of bit 9, which is 9.5 bit
periods after the start edge: 1.5 periods to the centre of bit 0, then eight
more. If the stop bit is not high, the error flag on `uo_out[1]` goes high.

The test runs both cases: a frame with the stop bit held low must raise the flag
with the byte still decoded correctly in R2, and a well-formed frame must leave
the flag clear. Checking the byte as well as the flag separates "the stop bit
was wrong" from "the receiver lost sync", which look identical from the flag
alone.

## I2C NACK (`programs/i2c_nack.kpe`)

Same bus traffic as the 100 kHz master, but the ninth clock is decided rather
than merely observed: SDA high at the sample point means the slave did not
acknowledge, and the master raises `uo_out[1]`. The five instructions that make
that decision come out of the high-phase wait, which drops from 236 to 228 so
the phase stays 300 clocks.

The test drives both answers. With the pull-ups holding SDA high through the
ninth clock the flag must be high and the acknowledge bit must read one; with
SDA pulled low it must be the other way round. A master that never looks passes
the second and fails the first.

## I2C clock stretching (`programs/i2c_stretch.kpe`)

After releasing SCL the master samples the pad until it reads high, up to 240
attempts of six clocks each, before it continues. The poll costs six clocks when
the line is already high, and the high-phase wait is 288 so that the phase is
still 300 clocks on an unstretched bus.

The test drives three cases. A normal transfer must still be 600 clocks per bit.
With SCL held low for 600 clocks after the master releases it, the bit period
must grow by at least half that: measured, it goes from 600 to exactly 1200, and
the byte on the bus is unchanged. With SCL held low forever, the master must
raise the stuck-clock flag and halt rather than wait for a clock that never
comes.

## PS/2 frame timeout (`programs/ps2_rx_timeout.kpe`)

A host-side receiver rather than a device. It waits for a start edge with no
timeout, then waits for each of the next ten edges with a 6000-clock timeout,
which is 1.25 bit periods at 12.5 kHz. On a timeout it raises a sticky error
flag and goes back to waiting, so a device that stalls mid-frame does not take
the part out of service.

The test sends a frame that stops after two clock edges, then 20000 clocks of
silence, then a complete well-formed frame. The receiver must flag the first,
and must accept the second, which is the part that fails if the timeout is
missing: without it the program is still inside the first frame and never sees
the second. A third case sends a complete frame with the parity bit inverted,
which must be flagged and must not be accepted as good.
