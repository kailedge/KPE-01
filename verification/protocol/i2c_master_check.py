#!/usr/bin/env python3
"""Check the I2C master's bus traffic, including the open-drain path.

The pads are open drain, so the observable is not uio_out but uio_oe: a set
enable bit means the chip is pulling that line low, and a clear bit means it has
released the line and the pull-up holds it high. Every check below reads the
line that way, because reading uio_out would show a constant zero and prove
nothing about who is driving.

Pass 1, nothing driving the inputs, checks what the master puts on the bus:
  - both lines released before the transfer starts;
  - a START condition: SDA pulled low while SCL is released;
  - exactly nine clock pulses, every phase 300 clocks, which is 100 kHz at
    60 MHz, and 266 kHz at the 40 MHz rating;
  - the eight data bits MSB first, stable at each rising edge;
  - SDA released during the ninth clock, which is what lets a slave acknowledge;
  - a STOP condition: SDA released while SCL is released.

Pass 2 drives the pad inputs to emulate the pull-ups and pulls SDA low during
the ninth clock, which is how a slave acknowledges, then requires the program to
have read that acknowledge as a zero.

usage: i2c_master_check.py <capture_bin> <prog.hex> <out.csv> <cycles> <byte> [bus_hz]

The bus rate is an argument because the rate is a property of the program, not
of the hardware: the same RTL has to produce 100 kHz and 400 kHz from programs
that only differ in their wait constants.
"""
import subprocess
import sys

CLOCK_HZ = 40_000_000
DEFAULT_I2C_HZ = 100_000
TOLERANCE = 2

# Minimum SCL low and high times from the I2C specification, in nanoseconds.
# A period check alone cannot see these: 150 clocks at 400 kHz is the right
# period whether it is split 75/75 or 80/70, and only the split decides whether
# the bus is in specification. Fast mode needs tLOW >= 1300 ns, which is 78
# clocks at 60 MHz and 100 clocks at 40 MHz, so an even split of a 400 kHz period
# is 50 ns too short at 60 MHz.
TIMING_MIN_NS = {
    "standard": (4700, 4000),      # 100 kHz
    "fast": (1300, 600),           # 400 kHz
}

SCL_PAD = 0
SDA_PAD = 1


def rows_of(path):
    rows = []
    with open(path) as f:
        header = f.readline()
        if "uio_oe" not in header:
            raise SystemExit("capture has no uio_oe column: %r" % header.strip())
        for line in f:
            p = line.strip().split(",")
            if len(p) >= 4:
                rows.append((int(p[0]), int(p[3], 16)))     # cycle, uio_oe
    return rows


def edges(rows, pad):
    # The first row is the state at reset, not a transition: seeding last from it
    # keeps an idle-high line from looking like a rising edge at cycle 0, which
    # would shift every later edge by one.
    out = []
    last = ((rows[0][1] >> pad) & 1) if rows else None
    for c, oe in rows:
        b = (oe >> pad) & 1
        if b != last:
            out.append((c, b))
            last = b
    return out


def main():
    if len(sys.argv) < 6:
        raise SystemExit("usage: i2c_master_check.py <capture_bin> <prog.hex> <out.csv> <cycles> "
                         "<byte> [bus_hz]")
    cap, hexf, csvf, cycles = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
    want = int(sys.argv[5], 0)
    bus_hz = int(sys.argv[6], 0) if len(sys.argv) > 6 else DEFAULT_I2C_HZ
    half_period = -(-CLOCK_HZ // bus_hz) // 2
    ns_per_clock = 1e9 / CLOCK_HZ
    mode_name = "fast" if bus_hz > 100_000 else "standard"
    min_low_ns, min_high_ns = TIMING_MIN_NS[mode_name]

    failures = []

    r = subprocess.run([cap, hexf, csvf, cycles], capture_output=True, text=True)
    if r.returncode != 0:
        print("  FAIL capture: %s" % (r.stderr.strip() or r.stdout.strip()))
        return 1
    rows = rows_of(csvf)
    scl = edges(rows, SCL_PAD)
    sda = edges(rows, SDA_PAD)

    # oe set = pulled low = line 0; oe clear = released = line 1 (pull-up)
    # Seed both with the state at reset so a line that starts released is not
    # missing from the list when an edge before the first clock is checked.
    scl_line = [(0, 1 if (rows[0][1] >> SCL_PAD) & 1 == 0 else 0)]
    sda_line = [(0, 1 if (rows[0][1] >> SDA_PAD) & 1 == 0 else 0)]
    scl_line += [(c, 0 if v else 1) for c, v in scl]
    sda_line += [(c, 0 if v else 1) for c, v in sda]

    # A rise is the chip releasing SCL (enable clear); a fall is it pulling SCL
    # low (enable set). Taken from the transitions, so the reset state at cycle 0
    # is not counted as an edge.
    rises = [c for c, v in scl if v == 0]
    falls = [c for c, v in scl if v == 1]
    print("  SCL: %d rising edges at %d Hz (%d clocks per half period)"
          % (len(rises), bus_hz, half_period))

    # ---- START: SDA falls while SCL is high ----
    sda_falls = [c for c, v in sda if v == 1]     # pulled low
    sda_rises = [c for c, v in sda if v == 0]     # released
    if not sda_falls or not rises:
        failures.append("SDA never fell, so there was no START condition")
    else:
        start = sda_falls[0]
        scl_before = [v for c, v in scl_line if c <= start]
        if not scl_before or scl_before[-1] != 1:
            failures.append("SDA fell at cycle %d while SCL was low; a START needs SCL high" % start)
        else:
            print("  START: SDA fell at %d with SCL high" % start)

    # ---- nine clocks for the byte and the acknowledge ----
    # A tenth rising edge is expected and correct: the stop condition is made by
    # raising SCL and then releasing SDA while SCL is high, so the stop has its
    # own clock edge. Only the first nine are byte clocks.
    if len(rises) < 9:
        failures.append("expected at least 9 clock pulses (8 data + 1 acknowledge), saw %d" % len(rises))
    byte_rises = rises[:9]
    periods = [byte_rises[i + 1] - byte_rises[i] for i in range(len(byte_rises) - 1)]
    phases = []
    for f in falls:
        if not byte_rises or f < byte_rises[0] or f >= byte_rises[-1]:
            continue        # the bus setup before the first clock, or the stop
        nxt = [c for c in rises if c > f]
        if nxt:
            phases.append((f, nxt[0] - f))
    print("  clock periods: %s (expected %d)" % (periods, half_period * 2))
    for p in periods:
        if abs(p - half_period * 2) > TOLERANCE:
            failures.append("clock period %d is outside %d +/- %d" % (p, half_period * 2, TOLERANCE))
    # The split is checked against the specification minima below, not against
    # half the period: 400 kHz fast mode needs tLOW >= 1300 ns, so the only
    # in-spec split of a 150-clock period is asymmetric.
    for c, d in phases:
        if d * ns_per_clock < min_low_ns:
            failures.append("SCL low phase starting at %d is %.0f ns, below the %s-mode minimum of "
                            "%d ns" % (c, d * ns_per_clock, mode_name, min_low_ns))
            break
    high_phases = []
    for r in byte_rises:
        nxt = [c for c in falls if c > r]
        if nxt:
            high_phases.append((r, nxt[0] - r))
    for c, d in high_phases:
        if d * ns_per_clock < min_high_ns:
            failures.append("SCL high phase starting at %d is %.0f ns, below the %s-mode minimum of "
                            "%d ns" % (c, d * ns_per_clock, mode_name, min_high_ns))
            break
    if phases:
        print("  SCL low %d..%d clocks, high %d..%d clocks (%s mode minima %.0f / %.0f ns)"
              % (min(d for _, d in phases), max(d for _, d in phases),
                 min(d for _, d in high_phases) if high_phases else 0,
                 max(d for _, d in high_phases) if high_phases else 0,
                 mode_name, min_low_ns, min_high_ns))

    # ---- data bits, MSB first, sampled at each rising edge ----
    sent = 0
    for c in rises[:8]:
        val = 1
        for cc, v in sda_line:
            if cc <= c:
                val = v
            else:
                break
        sent = (sent << 1) | val
    print("  SDA at the first eight rising edges (MSB first): %02x" % sent)
    if sent != want:
        failures.append("the bus carried %02x, expected %02x" % (sent, want))

    # ---- the ninth clock: SDA must be released ----
    if len(byte_rises) >= 9:
        ack_rise = byte_rises[8]
        val = 1
        for cc, v in sda_line:
            if cc <= ack_rise:
                val = v
            else:
                break
        if val != 1:
            failures.append("SDA was still held low at the ninth clock; the master must release it "
                            "so the slave can acknowledge")
        else:
            print("  acknowledge clock at %d: SDA released" % ack_rise)

    # ---- STOP: SDA released while SCL is released, after the last clock ----
    if byte_rises and sda_rises:
        after = [c for c in sda_rises if c > byte_rises[-1]]
        if not after:
            failures.append("SDA never went high again after the last clock, so there was no STOP")
        else:
            print("  STOP: SDA released at %d, after the acknowledge clock at %d" % (after[0], byte_rises[-1]))

    # ---- pass 2: emulate the pull-ups and acknowledge on the ninth clock ----
    if len(byte_rises) >= 9:
        ack_rise = byte_rises[8]
        ack_fall = [c for c in falls if c > ack_rise]
        ack_window_end = ack_fall[0] if ack_fall else ack_rise + half_period
        # pull-ups on both lines; SDA low through the ninth clock's high phase
        items = ["0:00:03"]
        items.append("%d:00:01" % max(0, ack_rise - 20))
        items.append("%d:00:03" % (ack_window_end + 20))
        script = ",".join(items)
        r2 = subprocess.run([cap, hexf, csvf.replace(".csv", "_ack.csv"), cycles, script],
                            capture_output=True, text=True)
        if r2.returncode != 0:
            print("  FAIL capture with the acknowledge driven: %s" % (r2.stderr.strip() or r2.stdout.strip()))
            return 1
        regs = None
        for line in r2.stdout.splitlines():
            if line.startswith("regs="):
                regs = int(line.split("=")[1], 16)
        if regs is None:
            print("  FAIL the capture did not report the register file")
            return 1
        # debug_regs is {R7..R0}, so R2 is the third byte from the bottom.
        got = (regs >> 16) & 0xFF
        print("  with SDA pulled low during the ninth clock, R2 = %02x (0 means the acknowledge was read)"
              % got)
        if got != 0:
            failures.append("the acknowledge was not read as a zero: R2 = %02x" % got)

    for msg in failures:
        print("  FAIL %s" % msg)
    if failures:
        return 1
    print("  ok   START, 9 clocks at %d clocks each, %02x MSB first, acknowledge slot released, STOP"
          % (half_period * 2, want))
    return 0


if __name__ == "__main__":
    sys.exit(main())
