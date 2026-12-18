#!/usr/bin/env python3
"""Check an SPI master program against the mode it claims, from the waveform.

One checker for all four SPI modes, because the modes differ only in two bits
and a checker per mode would let the same mistake pass in three of them.

Mode is (CPOL, CPHA):
  CPOL 0: the clock idles low, so the leading edge is the rising edge.
  CPOL 1: the clock idles high, so the leading edge is the falling edge.
  CPHA 0: the slave samples on the leading edge; the master changes data on the
          trailing edge.
  CPHA 1: the master changes data on the leading edge; the slave samples on the
          trailing edge.

What this asserts, and each one fails on its own:
  1. the clock idles at the level CPOL says, before the first edge and after the
     last one;
  2. exactly eight clock pulses, and the period between consecutive leading
     edges is the bit period the program claims (60 clocks, 1 MHz at 60 MHz and
     666 kHz at the 40 MHz rating);
  3. CS is asserted before the first leading edge and released after the last
     trailing edge;
  4. MOSI carries the expected byte, MSB first, sampled at the edges CPHA says
     the slave samples on;
  5. every MOSI transition is within EDGE_WINDOW clocks of the edge CPHA says
     the master changes on. This is the assertion that separates the modes: a
     program written for mode 0 changes data on the trailing edge, so it fails
     this check under mode 1 even though its clock and its data are both fine;
  6. with MISO driven, the byte the program received is the byte that was
     driven, read from the register file, not from anything the program says
     about itself.

usage: spi_mode_check.py <capture_bin> <prog.hex> <out.csv> <cycles> <mode> <mosi_byte> <miso_byte>
"""
import subprocess
import sys

CLOCK_HZ = 40_000_000
SCK_HZ = 1_000_000
# Declared bit period per mode, in clocks at the 40 MHz rating.
# Modes 0, 1 and 2 run at 1 MHz: 40 clocks exactly.
# Mode 3 is the approved exception: its loop body costs 43 cycles before any
# wait, so 1 MHz (40 clocks) is not reachable at this rating. The project owner
# accepted 784 kHz for mode 3 on 18 December 2026, which is 40 MHz / 51 = 784 kHz
# at a 51-clock bit period. Nothing else about mode 3 changes.
MODE_BIT_PERIOD = {0: 40, 1: 40, 2: 40, 3: 51}
BIT_PERIOD = CLOCK_HZ // SCK_HZ
PERIOD_TOLERANCE = 2
EDGE_WINDOW = 6                      # a data change is allowed this near its edge

SCK_BIT = 1
MOSI_BIT = 2
CS_BIT = 3
MISO_PIN = 1                         # ui_in[1]


def rows_of(path):
    rows = []
    with open(path) as f:
        header = f.readline()
        if "uo_out" not in header or "ui_in" not in header:
            raise SystemExit("capture header is not the expected one: %r" % header.strip())
        cols = header.strip().split(",")
        i_uo = cols.index("uo_out")
        i_ui = cols.index("ui_in")
        for line in f:
            p = line.strip().split(",")
            if len(p) > max(i_uo, i_ui):
                rows.append((int(p[0]), int(p[i_uo], 16), int(p[i_ui], 16)))
    return rows


def transitions(rows, getter):
    out = []
    if not rows:
        return out
    last = getter(rows[0])
    for r in rows:
        v = getter(r)
        if v != last:
            out.append((r[0], v))
            last = v
    return out


def level_at(trans, cycle, default):
    val = default
    for c, v in trans:
        if c <= cycle:
            val = v
        else:
            break
    return val


def main():
    if len(sys.argv) != 8:
        raise SystemExit("usage: spi_mode_check.py <capture_bin> <prog.hex> <out.csv> "
                         "<cycles> <mode> <mosi_byte> <miso_byte>")
    cap, hexf, csvf, cycles = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
    mode = int(sys.argv[5], 0)
    mosi_want = int(sys.argv[6], 0)
    miso_want = int(sys.argv[7], 0)
    if mode not in (0, 1, 2, 3):
        raise SystemExit("mode must be 0, 1, 2 or 3, not %r" % sys.argv[5])

    cpol = mode >> 1
    cpha = mode & 1
    idle = cpol
    leading_level = 1 - cpol            # the level the clock reaches on the leading edge
    trailing_level = cpol

    failures = []

    # ---- pass 1: the waveform the master produces ----
    r = subprocess.run([cap, hexf, csvf, cycles], capture_output=True, text=True)
    if r.returncode != 0:
        print("  FAIL capture: %s" % (r.stderr.strip() or r.stdout.strip()))
        return 1
    rows = rows_of(csvf)
    sck = transitions(rows, lambda x: (x[1] >> SCK_BIT) & 1)
    mosi = transitions(rows, lambda x: (x[1] >> MOSI_BIT) & 1)
    cs = transitions(rows, lambda x: (x[1] >> CS_BIT) & 1)

    # The clock is driven to its idle level before CS is asserted, so the edges
    # that belong to the transfer are the ones taken while CS is low. Without
    # this window that first drive counts as a clock edge and every mode with
    # CPOL=1 is decoded one bit out of phase.
    cs_assert = None
    cs_release = None
    for c, b in cs:
        if b == 0 and cs_assert is None:
            cs_assert = c
        elif b == 1 and cs_assert is not None and cs_release is None:
            cs_release = c
    if cs_assert is None:
        failures.append("CS was never asserted")
        cs_assert = 0
    if cs_release is None:
        failures.append("CS was never released")
        cs_release = rows[-1][0] if rows else 0

    leading = [c for c, b in sck if b == leading_level and cs_assert < c < cs_release]
    trailing = [c for c, b in sck if b == trailing_level and cs_assert < c < cs_release]
    print("  mode %d (CPOL=%d, CPHA=%d): %d leading edges, %d trailing edges in the "
          "transfer" % (mode, cpol, cpha, len(leading), len(trailing)))

    # 1. idle level, read at the moment CS is asserted and after it is released
    if not sck:
        failures.append("the clock never moved")
    else:
        at_assert = level_at(sck, cs_assert, idle)
        if at_assert != idle:
            failures.append("the clock sits at %d when CS is asserted, but mode %d "
                            "requires the idle level %d" % (at_assert, mode, idle))
        after = level_at(sck, cs_release, idle)
        if after != idle:
            failures.append("the clock sits at %d when CS is released, but mode %d "
                            "requires the idle level %d" % (after, mode, idle))

    # 2. pulse count and period
    if len(leading) != 8:
        failures.append("expected 8 clock pulses, saw %d" % len(leading))
    if len(leading) > 1:
        periods = [leading[i + 1] - leading[i] for i in range(len(leading) - 1)]
        want = MODE_BIT_PERIOD[mode]
        print("  bit period: %s clocks (expected %d, %.0f kHz at %d Hz)"
              % (periods, want, CLOCK_HZ / want / 1000.0, CLOCK_HZ))
        for p in periods:
            if abs(p - want) > PERIOD_TOLERANCE:
                failures.append("bit period %d is outside %d +/- %d"
                                % (p, want, PERIOD_TOLERANCE))

    # 3. framing
    if leading:
        if not cs_assert < leading[0]:
            failures.append("CS was not asserted before the first clock edge")
        if not cs_release > leading[-1]:
            failures.append("CS was not released after the last clock edge")
        print("  framing: CS low at %d, first clock at %d, last clock at %d, CS high at %d"
              % (cs_assert, leading[0], leading[-1], cs_release))

    # 4. the byte on MOSI, sampled where the slave samples it
    sample_edges = leading if cpha == 0 else trailing
    change_edges = trailing if cpha == 0 else leading
    if len(sample_edges) < 8:
        failures.append("only %d sample edges, expected 8" % len(sample_edges))
    sent = 0
    for e in sample_edges[:8]:
        sent = (sent << 1) | level_at(mosi, e, idle)
    print("  MOSI at the %s edges (MSB first): %02x"
          % ("leading" if cpha == 0 else "trailing", sent))
    if sent != mosi_want:
        failures.append("MOSI carried %02x at the sample edges, expected %02x"
                        % (sent, mosi_want))

    # 5. every data change belongs to the edge CPHA names
    stray = []
    for c, _v in mosi:
        if leading and c <= leading[0]:
            continue                    # the first bit is set up before the first edge
        if not any(abs(c - e) <= EDGE_WINDOW for e in change_edges):
            stray.append(c)
    if stray:
        failures.append("%d MOSI change(s) not within %d clocks of a %s edge, first at "
                        "cycle %d: mode %d changes data on the %s edge"
                        % (len(stray), EDGE_WINDOW,
                           "trailing" if cpha == 0 else "leading", stray[0], mode,
                           "trailing" if cpha == 0 else "leading"))

    # ---- pass 2: drive MISO and check what the program received ----
    if sample_edges:
        script = ",".join(["0:00:00"] + ["%d:%02x:00" % (max(0, e - 10),
                                                         ((miso_want >> (7 - i)) & 1) << MISO_PIN)
                                         for i, e in enumerate(sample_edges[:8])])
        r2 = subprocess.run([cap, hexf, csvf.replace(".csv", "_miso.csv"), cycles, script],
                            capture_output=True, text=True)
        if r2.returncode != 0:
            print("  FAIL capture with MISO driven: %s" % (r2.stderr.strip() or r2.stdout.strip()))
            return 1
        regs = None
        for line in r2.stdout.splitlines():
            if line.startswith("regs="):
                regs = int(line.split("=")[1], 16)
        if regs is None:
            print("  FAIL the capture did not report the register file")
            return 1
        got = (regs >> 16) & 0xFF       # R2
        print("  MISO driven as %02x, R2 = %02x" % (miso_want, got))
        if got != miso_want:
            failures.append("the program received %02x, expected %02x" % (got, miso_want))

    for msg in failures:
        print("  FAIL %s" % msg)
    if failures:
        return 1
    want = MODE_BIT_PERIOD[mode]
    print("  ok   mode %d: 8 clocks at %d clocks each (%.0f kHz), idle level %d, data changes "
          "on the %s edge, sent %02x, received %02x"
          % (mode, want, CLOCK_HZ / want / 1000.0, idle, "trailing" if cpha == 0 else "leading",
             mosi_want, miso_want))
    return 0


if __name__ == "__main__":
    sys.exit(main())
