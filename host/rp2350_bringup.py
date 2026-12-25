"""RP2350 MicroPython bring-up script for KPE-01 on the Tiny Tapeout demo board.

IMPORTANT: KPE-01 is rated at 40 MHz (60 ps slow-corner setup margin).
The RP2350 MUST clock the design at 40 MHz (120 MHz / 3 = 40 MHz exact).
Do NOT run at the demo board's default 60 MHz.

Usage on a Tiny Tapeout RP2350 demo board (with ttboard or raw machine.Pin):
  1. Copy ``kpe01_loader.py`` (or its framing helpers), this file, and an
     assembled ``.hex`` program (e.g. ``handover.hex``) to the board.
  2. Call ``bring_up("handover.hex")``.
"""

RATED_CLK_HZ = 40_000_000
MAX_SCK_HZ = RATED_CLK_HZ // 8  # 5.0 MHz max per docs/loader-protocol.md

IDLE = 0xFF
ACK = 0x00
CMD_MAGIC = 0x00
CMD_LOAD = 0x01
CMD_COMMIT = 0x02
CMD_READBK = 0x04
CMD_STATUS = 0x05


def crc16_step(crc, data):
    x = crc ^ ((data & 0xFF) << 8)
    for _ in range(8):
        x = ((x << 1) ^ 0x1021) & 0xFFFF if x & 0x8000 else (x << 1) & 0xFFFF
    return x


def crc16_bytes(data):
    c = 0xFFFF
    for b in data:
        c = crc16_step(c, b)
    return c


def crc16_words(words):
    c = 0xFFFF
    for w in words:
        for shift in (0, 8, 16, 24):
            c = crc16_step(c, (w >> shift) & 0xFF)
    return c


def load_hex(path):
    words = []
    with open(path, "r") as f:
        for line in f:
            s = line.split("#", 1)[0].split(";", 1)[0].strip()
            if s:
                words.append(int(s, 16) & 0xFFFFFFFF)
    if not (1 <= len(words) <= 128):
        raise ValueError("program length must be 1..128 words, got %d" % len(words))
    return words


class BitBangSPITransport:
    """Bit-banged SPI mode 0, LSB-first transport over uio[3:0].

    Matches the Tiny Tapeout configuration-mode pinout:
      uio[0] = cfg_n (active low, sampled after reset release)
      uio[1] = sck   (host -> chip)
      uio[2] = sdi   (host -> chip)
      uio[3] = sdo   (chip -> host)
    """

    def __init__(self, pin_sck, pin_sdi, pin_sdo, half_period_us=1):
        self.sck = pin_sck
        self.sdi = pin_sdi
        self.sdo = pin_sdo
        self.half_us = half_period_us
        self.sck.value(0)
        self.sdi.value(0)

    def _delay(self):
        try:
            import time
            time.sleep_us(self.half_us)
        except AttributeError:
            pass

    def xfer_byte(self, tx):
        rx = 0
        for bit in range(8):
            self.sdi.value((tx >> bit) & 1)
            self._delay()
            self.sck.value(1)
            self._delay()
            if self.sdo.value():
                rx |= 1 << bit
            self.sck.value(0)
            self._delay()
        return rx


def send_frame(tx, body, reply_len=1, max_idle=32):
    crc = crc16_bytes(body)
    for b in list(body) + [crc & 0xFF, (crc >> 8) & 0xFF]:
        tx.xfer_byte(b)
    first = IDLE
    for _ in range(max_idle):
        b = tx.xfer_byte(IDLE)
        if b != IDLE:
            first = b
            break
    if first == IDLE:
        raise RuntimeError("timeout waiting for KPE-01 reply")
    out = [first]
    for _ in range(reply_len - 1):
        out.append(tx.xfer_byte(IDLE))
    return out


def configure_clock_40mhz(tt):
    """Configure the Tiny Tapeout RP2350 demo board clock to 40 MHz exactly.

    RP2350 core clock 120 MHz / 3 = 40 MHz. Raises if a board library reports
    a frequency above RATED_CLK_HZ.
    """
    tt.clock_project_PWM(RATED_CLK_HZ)
    if hasattr(tt, "clk_freq_hz") and tt.clk_freq_hz > RATED_CLK_HZ:
        raise RuntimeError("clock %d Hz exceeds rated %d Hz" % (tt.clk_freq_hz, RATED_CLK_HZ))


def bring_up(hex_path, verify=True):
    """Load, verify, commit, and start a KPE-01 program on the TT RP2350 board."""
    from machine import Pin
    from ttboard.demoboard import DemoBoard

    words = load_hex(hex_path)
    tt = DemoBoard.get()
    tt.shuttle.tt_um_kpe01.enable()
    configure_clock_40mhz(tt)

    # Set uio[0]=cfg_n (out 0), uio[1]=sck (out 0), uio[2]=sdi (out 0), uio[3]=sdo (in)
    tt.uio_oe_pico.value = 0b0000_0111
    tt.uio_out.value = 0x00

    # Hold cfg_n low through reset to enter configuration mode.
    tt.reset_project(True)
    tt.clock_project_once(5)
    tt.reset_project(False)
    tt.clock_project_once(2)

    tx = BitBangSPITransport(
        Pin(tt.pins.uio1.id, Pin.OUT),
        Pin(tt.pins.uio2.id, Pin.OUT),
        Pin(tt.pins.uio3.id, Pin.IN),
    )

    if send_frame(tx, [CMD_MAGIC, 0x4B, 0x50, 0x45, 0x31])[0] != ACK:
        raise RuntimeError("MAGIC rejected")

    for off in range(0, len(words), 16):
        chunk = words[off : off + 16]
        body = [CMD_LOAD, off, len(chunk)]
        for w in chunk:
            body += [w & 0xFF, (w >> 8) & 0xFF, (w >> 16) & 0xFF, (w >> 24) & 0xFF]
        if send_frame(tx, body)[0] != ACK:
            raise RuntimeError("LOAD failed at offset %d" % off)

    if verify:
        got = []
        for off in range(0, len(words), 16):
            n = min(16, len(words) - off)
            rep = send_frame(tx, [CMD_READBK, off, n], reply_len=1 + 4 * n)
            if rep[0] != ACK:
                raise RuntimeError("READBACK failed at offset %d" % off)
            raw = rep[1:]
            for i in range(n):
                b0, b1, b2, b3 = raw[4 * i : 4 * i + 4]
                got.append(b0 | (b1 << 8) | (b2 << 16) | (b3 << 24))
        if got != words:
            raise RuntimeError("READBACK mismatch")

    c = crc16_words(words)
    ack = send_frame(tx, [CMD_COMMIT, len(words) & 0xFF, (len(words) >> 8) & 0xFF, c & 0xFF, (c >> 8) & 0xFF])[0]
    if ack != ACK:
        raise RuntimeError("COMMIT failed: 0x%02X" % ack)

    # Release host-driven uio lines so KPE-01 owns all 8 bidirectional pads.
    tt.uio_oe_pico.value = 0x00
    print("KPE-01 running %s (%d words) at 40 MHz" % (hex_path, len(words)))
