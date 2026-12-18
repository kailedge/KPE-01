#!/usr/bin/env python3
"""Decode a PS/2 device frame from a captured waveform.

PS/2 device-to-host: the device generates the clock, changes the data line while
the clock is high, and the host samples on the falling edge. The frame is eleven
bits: start 0, eight data bits least significant first, an odd parity bit, and a
stop bit of 1.

usage: ps2_check.py <capture.csv> [expected_byte]
"""
import sys

CLOCK_HZ = 40_000_000
PS2_HZ = 12_500
BIT_PERIOD = -(-CLOCK_HZ // PS2_HZ)      # 4800 clocks
TOLERANCE = 2

CLK_BIT = 1
DATA_BIT = 2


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
    out = []
    last = (rows[0][1] >> bit) & 1
    for c, v in rows:
        b = (v >> bit) & 1
        if b != last:
            out.append((c, b))
            last = b
    return out


def main():
    if len(sys.argv) < 2:
        raise SystemExit("usage: ps2_check.py <capture.csv> [expected_byte]")
    want = int(sys.argv[2], 0) if len(sys.argv) > 2 else 0x1C
    rows = rows_of(sys.argv[1])
    clk = edges(rows, CLK_BIT)
    data = edges(rows, DATA_BIT)

    falls = [c for c, b in clk if b == 0]
    rises = [c for c, b in clk if b == 1]
    print("  clock: %d falling edges, %d rising" % (len(falls), len(rises)))

    failures = []
    if len(falls) < 11:
        failures.append("expected at least 11 falling edges (one per frame bit), saw %d" % len(falls))

    # The frame starts at the first falling edge; the idle before it is longer.
    frame_falls = falls[-11:] if len(falls) >= 11 else falls
    periods = [frame_falls[i + 1] - frame_falls[i] for i in range(len(frame_falls) - 1)]
    print("  bit periods: %s (expected %d)" % (periods, BIT_PERIOD))
    for p in periods:
        if abs(p - BIT_PERIOD) > TOLERANCE:
            failures.append("bit period %d is outside %d +/- %d" % (p, BIT_PERIOD, TOLERANCE))

    bits = []
    for c in frame_falls:
        val = 1
        for cc, v in data:
            if cc <= c:
                val = v
            else:
                break
        bits.append(val)
    print("  bits sampled at the falling edges: %s" % "".join(str(b) for b in bits))

    if len(bits) == 11:
        start, databits, parity, stop = bits[0], bits[1:9], bits[9], bits[10]
        byte = 0
        for i, b in enumerate(databits):
            if b:
                byte |= 1 << i
        ones = sum(databits) + parity
        print("  start=%d byte=%02x parity=%d stop=%d (ones incl. parity: %d)"
              % (start, byte, parity, stop, ones))
        if start != 0:
            failures.append("start bit was %d, expected 0" % start)
        if stop != 1:
            failures.append("stop bit was %d, expected 1" % stop)
        if ones % 2 != 1:
            failures.append("parity is not odd: %d ones including the parity bit" % ones)
        if byte != want:
            failures.append("byte %02x, expected %02x" % (byte, want))
    for msg in failures:
        print("  FAIL %s" % msg)
    if failures:
        return 1
    print("  ok   PS/2 frame: start, %02x LSB first, odd parity, stop, %d clocks per bit"
          % (want, BIT_PERIOD))
    return 0


if __name__ == "__main__":
    sys.exit(main())
