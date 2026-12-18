#!/usr/bin/env python3
"""Check a UART frame on a captured waveform, cycle by cycle.

The capture harness records uo_out on every clock, so this decodes the frame
the way a receiver would: find the start edge, sample eight data bits at their
centres, check the stop bit, and check that every edge in the frame lands on a
whole-number bit boundary counted from the start edge.

What it refuses to accept:
  - any edge that is not within two clocks of a bit boundary, which is how a bit
    period that drifts with the data or with the loop gets caught;
  - a byte other than the one expected;
  - a missing or malformed stop bit;
  - a frame that does not begin on an idle-high line.

The bit period is checked against every edge rather than measured from the
start bit's low run, because that low run is a property of the data and not of
the baud rate: a byte whose first data bit is 0 holds the line low for two bit
periods, and 0x00 holds it low for nine.

usage: uart_tx_check.py <capture.csv> [expected_byte] [bit_period]
"""
import sys

PIN = 0                    # the UART line is bit 0 of uo_out
CLOCK_HZ = 40_000_000
BAUD = 9600
BIT_PERIOD = -(-CLOCK_HZ // BAUD)      # 6250 exactly
TOLERANCE = 2


def transitions(path):
    """Every change of the line, as (cycle, new_value)."""
    out = []
    last = None
    with open(path) as f:
        header = f.readline()
        if "uo_out" not in header:
            raise SystemExit("capture has no uo_out column: %r" % header.strip())
        for line in f:
            parts = line.strip().split(",")
            if len(parts) < 3:
                continue
            cyc = int(parts[0])
            val = (int(parts[1], 16) >> PIN) & 1
            if val != last:
                out.append((cyc, val))
                last = val
    return out


def level_at(trans, cycle):
    val = None
    for cyc, v in trans:
        if cyc <= cycle:
            val = v
        else:
            break
    return val


def decode(path, expected, period=BIT_PERIOD):
    trans = transitions(path)
    if not trans:
        raise SystemExit("FAIL: the line never moved")

    starts = [i for i in range(1, len(trans))
              if trans[i][1] == 0 and trans[i - 1][1] == 1
              and (trans[i][0] - trans[i - 1][0]) >= period // 2]
    if not starts:
        raise SystemExit("FAIL: no start bit found (no falling edge after an idle-high line)")
    i = starts[0]
    start_cycle = trans[i][0]

    bits = [level_at(trans, start_cycle + period * (b + 1) + period // 2) for b in range(8)]
    stop = level_at(trans, start_cycle + period * 9 + period // 2)

    byte = 0
    for b, bit in enumerate(bits):
        if bit:
            byte |= 1 << b

    print("  start bit at cycle %d" % start_cycle)
    print("  data bits (LSB first): %s" % "".join(str(b) for b in bits))
    print("  byte = %02x, stop bit = %s" % (byte, stop))

    failures = []
    reports = []
    for cyc, _v in trans[i + 1:]:
        delta = cyc - start_cycle
        n = max(1, int(round(delta / float(period))))
        err = delta - n * period
        reports.append("%.2f" % (delta / float(period)))
        if abs(err) > TOLERANCE:
            failures.append("edge at cycle %d is %d clocks after the start (%.2f bit periods), "
                            "%+d clocks off a whole boundary" % (cyc, delta, delta / float(period), err))
    print("  edge deltas from the start, in bit periods: %s" % ", ".join(reports))

    if byte != expected:
        failures.append("byte %02x, expected %02x" % (byte, expected))
    if stop != 1:
        failures.append("stop bit was %s, expected 1" % stop)
    for msg in failures:
        print("  FAIL %s" % msg)
    if failures:
        return 1
    print("  ok   frame decodes to %02x with every edge within %d clocks of a %d-clock boundary"
          % (expected, TOLERANCE, period))
    return 0


if __name__ == "__main__":
    if len(sys.argv) < 2:
        raise SystemExit("usage: uart_tx_check.py <capture.csv> [expected_byte] [bit_period]")
    want = int(sys.argv[2], 0) if len(sys.argv) > 2 else 0xA5
    per = int(sys.argv[3]) if len(sys.argv) > 3 else BIT_PERIOD
    sys.exit(decode(sys.argv[1], want, per))
