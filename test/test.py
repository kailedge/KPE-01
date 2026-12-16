"""Gate-level test: load a program over the serial frame and watch the pins.

This runs against the hardened netlist in the Tiny Tapeout gate-level job, and
against the RTL when GATES is not set, so the same test is proven before it is
asked to judge a netlist.

The program is assembled from this source by the project's own assembler:

        DRIVE 0, 1
        WAIT 100
        DRIVE 0, 0
        WAIT 100
        DRIVE 0, 1
        HALT

and the words below are its output. They are written out rather than assembled
here because the gate-level job runs in a container with no OCaml toolchain; the
comment above is the source of record, and verification/run_verification.py
checks the same program on the RTL with the real assembler.
"""

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge, Timer

CLK_PERIOD_NS = 16.67        # 60 MHz, the clock the timing figures assume

# DRIVE 0,1 / WAIT 100 / DRIVE 0,0 / WAIT 100 / DRIVE 0,1 / HALT
PROGRAM = [
    0x08000001,
    0x04000064,
    0x08000000,
    0x04000064,
    0x08000001,
    0x18000000,
]

IDLE = 0xFF


def crc_step(crc, data):
    x = crc ^ (data << 8)
    for _ in range(8):
        x = ((x << 1) ^ 0x1021) & 0xFFFF if x & 0x8000 else (x << 1) & 0xFFFF
    return x


def frame_crc(body):
    c = 0xFFFF
    for b in body:
        c = crc_step(c, b)
    return c


async def spi_xfer(dut, out):
    """One SPI mode 0 transfer: present on the falling edge, sample on the rising."""
    # int() around every read: cocotb 2 hands back a LogicArray where 1.x hands
    # back an int-like value, and the CI container pins 1.8.0 while a local run
    # may use a newer one. This file has to work on both.
    value = 0
    for bit in range(8):
        uio = int(dut.uio_in.value) & 0xFB
        dut.uio_in.value = uio | (0x04 if (out >> bit) & 1 else 0)
        await ClockCycles(dut.clk, 4)
        dut.uio_in.value = int(dut.uio_in.value) | 0x02
        await ClockCycles(dut.clk, 4)
        if int(dut.uio_out.value) & 0x08:
            value |= 1 << bit
        dut.uio_in.value = int(dut.uio_in.value) & 0xFD
        await ClockCycles(dut.clk, 4)
    return value


async def collect(dut):
    for _ in range(8):
        b = await spi_xfer(dut, IDLE)
        if b != IDLE:
            return b
    return IDLE


async def send_frame(dut, body):
    for b in body:
        await spi_xfer(dut, b)
    c = frame_crc(body)
    await spi_xfer(dut, c & 0xFF)
    await spi_xfer(dut, c >> 8)
    return await collect(dut)


@cocotb.test()
async def load_commit_and_run(dut):
    cocotb.start_soon(Clock(dut.clk, CLK_PERIOD_NS, "ns").start())

    dut.ena.value = 1
    dut.ui_in.value = 0
    dut.uio_in.value = 0x00          # cfg_n low: configuration mode
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 5)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 2)

    status = await send_frame(dut, [0x00, 0x4B, 0x50, 0x45, 0x31])   # 0x00 'K' 'P' 'E' '1'
    assert status == 0x00, "the magic frame was rejected: status %02x" % status

    body = [0x01, 0x00, len(PROGRAM)]
    for w in PROGRAM:
        body += [(w >> 0) & 0xFF, (w >> 8) & 0xFF, (w >> 16) & 0xFF, (w >> 24) & 0xFF]
    status = await send_frame(dut, body)
    assert status == 0x00, "LOAD was rejected: status %02x" % status

    c = 0xFFFF
    for w in PROGRAM:
        for shift in (0, 8, 16, 24):
            c = crc_step(c, (w >> shift) & 0xFF)
    commit = [0x02, len(PROGRAM), 0x00, c & 0xFF, c >> 8]
    ack = await send_frame(dut, commit)
    assert ack == 0x00, (
        "COMMIT answered %02x instead of 00: the acknowledge did not reach the host intact" % ack
    )

    # The program drives pin 0 high, low, then high, with 100-clock waits.
    # The pin is low before the program starts, so the first transition to high
    # is the program's first DRIVE; counting from there is what makes this a
    # check on the program rather than on the reset state.
    seen = []
    for _ in range(2000):
        await RisingEdge(dut.clk)
        pin = int(dut.uo_out.value) & 0x01
        if not seen:
            if pin == 1:
                seen.append(1)
            continue
        if seen[-1] != pin:
            seen.append(pin)
        if len(seen) >= 3:
            break

    assert seen[:3] == [1, 0, 1], (
        "the committed program did not drive uo_out[0] high, low, high; saw %s" % seen[:6]
    )

    # Configuration mode must be gone: the pads belong to the core now.
    assert int(dut.uio_oe.value) != 0x08, (
        "uio_oe still shows the loader driving sdo after COMMIT, so configuration mode "
        "was never released"
    )
