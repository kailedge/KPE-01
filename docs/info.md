## Frequency

Rated operating frequency: 40 MHz.
Typical-corner timing estimate: 64.46 MHz.
Slow-corner timing estimate: 40.10 MHz.
Fast-corner timing estimate: 98.86 MHz.
Frequency estimates are based on post-route static timing analysis across three
process-voltage-temperature corners.
Slow-corner setup margin at the rated 40 MHz: 60 picoseconds.
60 MHz operation is not currently timing-closed at the slow corner and is not a
supported operating-frequency claim.

The demo board must be clocked at 40 MHz. The RP2350 on the board generates the
clock by dividing its 120 MHz core clock by a whole number, and 120/3 = 40 MHz
exactly. The board's default 60 MHz is above the frequency this part closes at,
and 60 MHz is not a supported operating frequency.

Status: physically implemented, functionally verified and timing-closed at 40 MHz.
Antenna cleanup is complete: zero violating nets. The Tiny Tapeout precheck
passes 10 of 10 checks on commit `bffc94d` (CI run 50865725774; all 4 active
jobs green).

## How it works

KPE-01 is a reprogrammable protocol emulation engine. It is not a fixed
peripheral: it holds a program in an on-chip store, and the program decides what
the pins do. That is the point of the competition it was built for, where the
same silicon has to speak UART for one task and SPI or I2C for the next.

The engine is a small sequencer with an 8-bit ALU, a 128-word program store,
8 dedicated inputs, 8 dedicated outputs and 8 bidirectional pads. Programs are
loaded at run time over a serial frame and are kept when the part is idle, so a
board can be reconfigured without a bitstream.

Loading happens in configuration mode, entered by holding `uio[0]` (cfg_n) low
through reset. In that mode `uio[0]` is cfg_n, `uio[1]` is sck, `uio[2]` is sdi
and `uio[3]` is sdo, and the part speaks SPI mode 0. A five-byte magic frame
arms it, then LOAD frames write words, READBACK reads them back, and COMMIT
verifies a CRC over the whole image and hands the pins to the core. COMMIT also
starts the program. From that moment `ui_in` are the 8 dedicated inputs,
`uo_out` the 8 dedicated outputs and `uio` the 8 bidirectional pads, which can
be push-pull or open drain per pad.

The ISA is deliberately small: wait, drive, sample, branch, compare, halt, and a
register ALU with add, subtract, and, or, xor, shifts and compares. Anything a
protocol needs is built from those. The three worked examples in the repository
are a UART transmitter and receiver at 9600 baud, an SPI master and an I2C master
at 100 kHz using the open-drain path, each with a test that decodes the waveform
rather than trusting the source.

SPI: 1 MHz in modes 0, 1 and 2; 784 kHz in mode 3, the rate its loop achieves at
the rated frequency.

## How to test

The part comes up in configuration mode with `uio[0]` low. Hold it low through
reset and clock a magic frame over SPI mode 0 (mode 0: the part presents on the
falling edge of sck, the host samples on the rising edge):

    byte 0: 0x00
    bytes 1-4: "KPE1"
    then the CRC-16/CCITT of those five bytes, low byte first

The status byte comes back on a following transfer, `0x00` meaning accepted.
Send LOAD frames of the form `0x01, address, count`, then four bytes per word,
little endian, each frame followed by its CRC. Send COMMIT as
`0x02, word_count, 0x00, crc_low, crc_high` with the CRC over the whole image.
A `0x00` acknowledge means the image was accepted and the program has started.

The simplest program to prove the part is alive drives a dedicated output:

        DRIVE 0, 1
        WAIT 100
        DRIVE 0, 0
        WAIT 100
        DRIVE 0, 1
        HALT

`uo_out[0]` then goes high, low, high and stays there. A receiver test is
stronger: load `programs/uart_rx.kpe`, send a byte into `ui_in[0]` as a 9600 baud
frame at 4167 clocks per bit (8N1, LSB first), which is 9599.23 baud at the 40 MHz
rating, an error of 0.008 percent, and the part echoes it back on `uo_out[0]`.

## External hardware

None required for the simplest test: an LED on a dedicated output, or a USB
serial adapter on a pin for the UART examples. The UART, SPI and I2C programs
drive ordinary pins at 3.3 V logic levels, so any adapter or sensor that speaks
those protocols at the stated rates works without extra parts. The I2C example
needs pull-up resistors on SCL and SDA, as the bus requires.
