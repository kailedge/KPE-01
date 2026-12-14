# Protocol programs: the arithmetic behind each bit period

Three programs in KPE assembly, each with a test that decodes the waveform
cycle by cycle rather than trusting that the program assembled. This file
carries the timing arithmetic so a reader can check the numbers against the
clock instead of taking them on trust.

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
