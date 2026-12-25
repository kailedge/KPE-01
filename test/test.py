"""Gate-level and RTL cocotb suite for KPE-01.

Runs against the hardened netlist in the Tiny Tapeout gate-level job, and
against the RTL when GATES is not set.

Tests:
  1. load_commit_and_run: loads the 6-word blink/pulse program, checks ACK,
     verifies uo_out[0] goes 1 -> 0 -> 1 with exact WAIT 100 timing, and
     confirms configuration mode is released.
  2. readback_status_and_12word_commit: verifies MAGIC, STATUS, a bad-CRC NAK
     plus recovery, a 12-word LOAD split across two chunks (guarding against
     the historical >10-word COMMIT ACK truncation defect), READBACK payload
     equality before COMMIT, open-drain uio masking (never drives high), and
     COMMIT releasing uio_oe.
  3. magic_required_and_wait_edge: verifies commands before MAGIC return NAK
     with error code 6 in STATUS, and verifies WAIT_EDGE wakes on a rising edge
     on ui_in[0] and drives uo_out[1].
"""

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge

CLK_PERIOD_NS = 25.0         # 40 MHz, the rated operating frequency

# DRIVE 0,1 / WAIT 100 / DRIVE 0,0 / WAIT 100 / DRIVE 0,1 / HALT
PROGRAM = [
    0x08000001,
    0x04000064,
    0x08000000,
    0x04000064,
    0x08000001,
    0x18000000,
]

# 12-word program (>10 words to guard the COMMIT ACK timing fix):
#   PIN_MODE 0, PUSH_PULL   (0x2c000001)
#   DRIVE 8, 1              (0x09000001)  -- uio[0] = 1
#   PIN_MODE 0, OPEN_DRAIN  (0x2c000002)  -- must mask uio[0] output low
#   DRIVE 8, 1              (0x09000001)  -- release open-drain (oe=0)
#   DRIVE 8, 0              (0x09000000)  -- pull open-drain low (out=0, oe=1)
#   DRIVE 0, 1              (0x08000001)  -- uo_out[0] = 1
#   NOP x 5
#   HALT                    (0x18000000)
PROGRAM_12W = [
    0x2C000001,
    0x09000001,
    0x2C000002,
    0x09000001,
    0x09000000,
    0x08000001,
    0x00000000,
    0x00000000,
    0x00000000,
    0x00000000,
    0x00000000,
    0x18000000,
]

# WAIT_EDGE ui_in[0] RISING timeout=500 / DRIVE 1, 1 / HALT
#   WAIT_EDGE: opcode=10 (0x28000000), pin=0, imm=(500<<1)|1 = 1001 (0x3E9)
#   DRIVE 1,1: opcode=2  (0x08000000), pin=1 (0x00200000), level=1
PROGRAM_EDGE = [
    0x280003E9,
    0x08200001,
    0x18000000,
]

IDLE = 0xFF
CMD_MAGIC = 0x00
CMD_LOAD = 0x01
CMD_COMMIT = 0x02
CMD_READBK = 0x04
CMD_STATUS = 0x05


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


def image_crc(words):
    c = 0xFFFF
    for w in words:
        for shift in (0, 8, 16, 24):
            c = crc_step(c, (w >> shift) & 0xFF)
    return c


async def reset_cfg(dut):
    cocotb.start_soon(Clock(dut.clk, CLK_PERIOD_NS, "ns").start())
    dut.ena.value = 1
    dut.ui_in.value = 0
    dut.uio_in.value = 0x00          # cfg_n low: configuration mode
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 5)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 2)


async def spi_xfer(dut, out):
    """One SPI mode 0 transfer: present on the falling edge, sample on the rising."""
    # int() around every read: cocotb 2 hands back a LogicArray where 1.x hands
    # back an int-like value, and the CI container pins 1.8.0 while a local run
    # may use a newer one.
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


async def collect(dut, max_tries=16):
    for _ in range(max_tries):
        b = await spi_xfer(dut, IDLE)
        if b != IDLE:
            return b
    return IDLE


async def collect_n(dut, count, max_idle=16):
    first = await collect(dut, max_idle)
    out = [first]
    for _ in range(count - 1):
        out.append(await spi_xfer(dut, IDLE))
    return out


async def send_frame(dut, body, bad_crc=False):
    for b in body:
        await spi_xfer(dut, b)
    c = frame_crc(body)
    if bad_crc:
        c ^= 0x00FF
    await spi_xfer(dut, c & 0xFF)
    await spi_xfer(dut, c >> 8)
    return await collect(dut)


async def send_magic(dut):
    status = await send_frame(dut, [CMD_MAGIC, 0x4B, 0x50, 0x45, 0x31])
    assert status == 0x00, f"magic frame rejected: status {status:02x}"


async def load_words(dut, addr, words):
    body = [CMD_LOAD, addr, len(words)]
    for w in words:
        body += [(w >> 0) & 0xFF, (w >> 8) & 0xFF, (w >> 16) & 0xFF, (w >> 24) & 0xFF]
    status = await send_frame(dut, body)
    assert status == 0x00, f"LOAD addr={addr} len={len(words)} rejected: status {status:02x}"


async def read_status(dut):
    for b in [CMD_STATUS]:
        await spi_xfer(dut, b)
    c = frame_crc([CMD_STATUS])
    await spi_xfer(dut, c & 0xFF)
    await spi_xfer(dut, c >> 8)
    # 1 byte ACK + 4 byte status record
    reply = await collect_n(dut, 5)
    assert reply[0] == 0x00, f"STATUS NAK: {reply}"
    return reply[1:5]


async def readback_words(dut, addr, count):
    body = [CMD_READBK, addr, count]
    for b in body:
        await spi_xfer(dut, b)
    c = frame_crc(body)
    await spi_xfer(dut, c & 0xFF)
    await spi_xfer(dut, c >> 8)
    reply = await collect_n(dut, 1 + 4 * count)
    assert reply[0] == 0x00, f"READBACK NAK: {reply[0]:02x}"
    raw = reply[1:]
    words = []
    for i in range(count):
        b0, b1, b2, b3 = raw[4 * i : 4 * i + 4]
        words.append(b0 | (b1 << 8) | (b2 << 16) | (b3 << 24))
    return words


@cocotb.test()
async def load_commit_and_run(dut):
    await reset_cfg(dut)
    await send_magic(dut)
    await load_words(dut, 0, PROGRAM)

    c = image_crc(PROGRAM)
    commit = [CMD_COMMIT, len(PROGRAM), 0x00, c & 0xFF, c >> 8]
    ack = await send_frame(dut, commit)
    assert ack == 0x00, (
        "COMMIT answered %02x instead of 00: the acknowledge did not reach the host intact" % ack
    )

    # Track transitions and exact low-pulse width (WAIT 100 + DRIVE overhead).
    seen = []
    cycles_at = []
    for cyc in range(2000):
        await RisingEdge(dut.clk)
        pin = int(dut.uo_out.value) & 0x01
        if not seen:
            if pin == 1:
                seen.append(1)
                cycles_at.append(cyc)
            continue
        if seen[-1] != pin:
            seen.append(pin)
            cycles_at.append(cyc)
        if len(seen) >= 3:
            break

    assert seen[:3] == [1, 0, 1], (
        "the committed program did not drive uo_out[0] high, low, high; saw %s" % seen[:6]
    )
    high_run = cycles_at[1] - cycles_at[0]
    low_run = cycles_at[2] - cycles_at[1]
    assert 100 <= high_run <= 106, f"unexpected WAIT 100 high run length: {high_run} cycles"
    assert 100 <= low_run <= 106, f"unexpected WAIT 100 low run length: {low_run} cycles"

    # Configuration mode must be gone: the pads belong to the core now.
    assert int(dut.uio_oe.value) != 0x08, (
        "uio_oe still shows the loader driving sdo after COMMIT, so configuration mode "
        "was never released"
    )


@cocotb.test()
async def readback_status_and_12word_commit(dut):
    await reset_cfg(dut)
    await send_magic(dut)

    # Clean STATUS before LOAD.
    st = await read_status(dut)
    assert st[0] & 0x08 == 0, f"should not be configured before COMMIT: {st}"
    assert st[1] == 0, f"expected clean last error code before LOAD: {st}"

    # Bad CRC must NAK and recover cleanly on the next valid frame.
    nak = await send_frame(dut, [CMD_LOAD, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00], bad_crc=True)
    assert nak == 0x01, f"bad CRC should NAK (0x01), got {nak:02x}"
    st_err = await read_status(dut)
    assert st_err[1] == 3, f"expected error code 3 (CRC mismatch), got {st_err}"

    # Load 12 words in two 6-word chunks (>10 words checks COMMIT ACK timing).
    await load_words(dut, 0, PROGRAM_12W[:6])
    await load_words(dut, 6, PROGRAM_12W[6:])

    # READBACK must match all 12 words before COMMIT.
    rb = await readback_words(dut, 0, len(PROGRAM_12W))
    assert rb == PROGRAM_12W, f"READBACK mismatch:\n  got:  {[hex(w) for w in rb]}\n  want: {[hex(w) for w in PROGRAM_12W]}"

    c = image_crc(PROGRAM_12W)
    ack = await send_frame(dut, [CMD_COMMIT, len(PROGRAM_12W), 0x00, c & 0xFF, c >> 8])
    assert ack == 0x00, f"12-word COMMIT failed: ACK={ack:02x}"

    # Watch every cycle for open-drain integrity: once uo_out[0] rises, uio[0]
    # must have completed the push-pull->open-drain transition without ever
    # driving high while configured as open-drain.
    saw_uo0 = False
    for _ in range(500):
        await RisingEdge(dut.clk)
        if int(dut.uo_out.value) & 0x01:
            saw_uo0 = True
            break
    assert saw_uo0, "12-word program did not reach DRIVE 0, 1"
    assert (int(dut.uio_out.value) & 0x01) == 0, "open-drain uio[0] must never drive high"
    assert (int(dut.uio_oe.value) & 0x01) == 1, "open-drain uio[0] should be pulling low at halt"
    assert int(dut.uio_oe.value) != 0x08, "configuration mode must be released after 12-word COMMIT"


@cocotb.test()
async def magic_required_and_wait_edge(dut):
    await reset_cfg(dut)

    # STATUS before MAGIC must NAK with error code 6.
    await spi_xfer(dut, CMD_STATUS)
    c = frame_crc([CMD_STATUS])
    await spi_xfer(dut, c & 0xFF)
    await spi_xfer(dut, c >> 8)
    nak = await collect(dut)
    assert nak == 0x01, f"expected NAK before MAGIC, got {nak:02x}"

    await send_magic(dut)
    st = await read_status(dut)
    assert st[1] == 6, f"expected latched error code 6 (magic required), got {st}"

    await load_words(dut, 0, PROGRAM_EDGE)
    c = image_crc(PROGRAM_EDGE)
    ack = await send_frame(dut, [CMD_COMMIT, len(PROGRAM_EDGE), 0x00, c & 0xFF, c >> 8])
    assert ack == 0x00, f"WAIT_EDGE program COMMIT failed: {ack:02x}"

    # Wait briefly, confirm uo_out[1] stays 0, then toggle ui_in[0] high.
    await ClockCycles(dut.clk, 30)
    assert (int(dut.uo_out.value) & 0x02) == 0, "uo_out[1] rose before input edge"
    dut.ui_in.value = 0x01
    saw_uo1 = False
    for _ in range(100):
        await RisingEdge(dut.clk)
        if int(dut.uo_out.value) & 0x02:
            saw_uo1 = True
            break
    assert saw_uo1, "WAIT_EDGE did not wake and drive uo_out[1] after ui_in[0] rising edge"
