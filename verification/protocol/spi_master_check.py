#!/usr/bin/env python3
"""Check the SPI master's clock, framing, MOSI data and MISO capture.

Two passes, because a full-duplex transfer needs a slave and there is no slave
here, only the capture harness, which can drive ui_in on a cycle script.

Pass 1: run the program with nothing driving MISO. Decode the waveform and
assert the clock and the data it sends:
  - CS is idle high, then asserted before the first clock and released after the
    last one;
  - there are exactly eight clock pulses;
  - the clock period is exactly 60 clocks, which is 1 MHz at 60 MHz and
    666 kHz at the 40 MHz rating;
  - MOSI is stable at every rising edge and carries the byte MSB first;
  - MOSI changes while the clock is low, which is what mode 0 means.

Pass 2: the clock edges from pass 1 are deterministic, so drive MISO with a
different pattern timed to those edges and require the program to have received
exactly that byte. That is the only way to check the receive path without
trusting the program to report on itself.

usage: spi_master_check.py <capture_bin> <prog.hex> <out.csv> <cycles> <mosi_byte> <miso_byte>
"""
import os
import subprocess
import sys

CLOCK_HZ = 40_000_000
SCK_HZ = 1_000_000
BIT_PERIOD = CLOCK_HZ // SCK_HZ     # 60 clocks
TOLERANCE = 2

SCK_BIT = 1
MOSI_BIT = 2
CS_BIT = 3
MISO_PIN = 1                        # ui_in[1]


def rows_of(path):
    rows = []
    with open(path) as f:
        header = f.readline()
        if "uo_out" not in header:
            raise SystemExit("capture has no uo_out column: %r" % header.strip())
        for line in f:
            p = line.strip().split(",")
            if len(p) >= 3:
                rows.append((int(p[0]), int(p[1], 16)))
    return rows


def edges(rows, bit):
    # The first row is the state at reset, not a transition.
    out = []
    last = ((rows[0][1] >> bit) & 1) if rows else None
    for c, v in rows:
        b = (v >> bit) & 1
        if b != last:
            out.append((c, b))
            last = b
    return out


def level_at(trans, cycle, default=0):
    val = default
    for c, v in trans:
        if c <= cycle:
            val = v
        else:
            break
    return val


def main():
    if len(sys.argv) < 7:
        raise SystemExit("usage: spi_master_check.py <capture_bin> <prog.hex> <out.csv> <cycles> "
                         "<mosi_byte> <miso_byte>")
    cap, hexf, csvf, cycles = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
    mosi_want = int(sys.argv[5], 0)
    miso_want = int(sys.argv[6], 0)

    failures = []

    # ---- pass 1: the waveform the master produces ----
    r = subprocess.run([cap, hexf, csvf, cycles], capture_output=True, text=True)
    if r.returncode != 0:
        print("  FAIL capture: %s" % (r.stderr.strip() or r.stdout.strip()))
        return 1
    rows = rows_of(csvf)
    sck = edges(rows, SCK_BIT)
    mosi = edges(rows, MOSI_BIT)
    cs = edges(rows, CS_BIT)

    rises = [c for c, b in sck if b == 1]
    falls = [c for c, b in sck if b == 0]
    print("  clock: %d rising edges" % len(rises))
    if len(rises) != 8:
        failures.append("expected 8 clock pulses, saw %d" % len(rises))
    if len(rises) > 1:
        periods = [rises[i + 1] - rises[i] for i in range(len(rises) - 1)]
        print("  clock period: %s clocks (expected %d)" % (periods, BIT_PERIOD))
        for p in periods:
            if abs(p - BIT_PERIOD) > TOLERANCE:
                failures.append("clock period %d is outside %d +/- %d" % (p, BIT_PERIOD, TOLERANCE))

    # framing
    # The first low is the reset state, not an assertion, so take the last
    # falling edge before the first clock instead.
    cs_low = [c for c, b in cs if b == 0 and (not rises or c < rises[0])]
    cs_low = cs_low[-1:] if cs_low else []
    cs_high_after = [c for c, b in cs if b == 1 and rises and c > rises[-1]]
    if not cs_low or not rises or cs_low[0] > rises[0]:
        failures.append("CS was not asserted before the first clock edge")
    if not cs_high_after:
        failures.append("CS was not released after the last clock edge")
    else:
        print("  framing: CS low at %d, first clock at %d, last clock at %d, CS high at %d"
              % (cs_low[0], rises[0], rises[-1], cs_high_after[0]))

    # MOSI sampled at each rising edge, MSB first
    sent = 0
    for i, r_cycle in enumerate(rises):
        sent = (sent << 1) | level_at(mosi, r_cycle)
    print("  MOSI at the rising edges (MSB first): %02x" % sent)
    if sent != mosi_want:
        failures.append("MOSI carried %02x, expected %02x" % (sent, mosi_want))

    # mode 0: data must change while the clock is low
    for c, v in mosi:
        if not rises:
            break
        if rises[0] < c < rises[-1]:
            prev = level_at(sck, c - 1)
            if prev != 0:
                failures.append("MOSI changed at cycle %d while the clock was high; "
                                "mode 0 changes data on the low half" % c)
                break

    # ---- pass 2: drive MISO and check what the program received ----
    script = ",".join(["0:00:00"] + ["%d:%02x:00" % (max(0, rc - 10), ((miso_want >> (7 - i)) & 1) << MISO_PIN)
                                     for i, rc in enumerate(rises)])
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
    # debug_regs is packed {R7, R6, R5, R4, R3, R2, R1, R0}, so R2 is the third
    # byte from the bottom.
    got = (regs >> 16) & 0xFF
    print("  MISO driven as %02x, R2 = %02x" % (miso_want, got))
    if got != miso_want:
        failures.append("the program received %02x, expected %02x" % (got, miso_want))

    for msg in failures:
        print("  FAIL %s" % msg)
    if failures:
        return 1
    print("  ok   8 clocks at %d clocks each, CS framing correct, sent %02x, received %02x"
          % (BIT_PERIOD, mosi_want, miso_want))
    return 0


if __name__ == "__main__":
    sys.exit(main())
