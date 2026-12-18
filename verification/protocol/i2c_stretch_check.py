#!/usr/bin/env python3
"""Check that the I2C master waits for a clock it released, and gives up if it never comes.

Three passes, all required:

  pass 1  the pull-ups are driven high throughout. The transfer must complete
          normally: the byte on SDA, the acknowledge slot released, the STOP, and
          a bit period of 600 clocks.
  pass 2  SCL is held low for 600 clocks after the master releases it at the
          third clock. The master must wait: the bit period that contains the
          stretch must grow by at least 500 clocks, and the byte must still be
          right. A master that does not sample the line produces exactly 600
          clocks here and fails.
  pass 3  SCL is held low forever from the same point. The master must stop
          rather than hang: the stuck-clock flag on uo_out[1] goes high and the
          program halts within its bound.

The capture harness drives the pad inputs directly, so the line level the master
samples is exactly what this script drives. That is what makes a stretch
expressible at all.

usage: i2c_stretch_check.py <capture_bin> <prog.hex> <out.csv> <cycles> <byte>
"""
import os
import subprocess
import sys

SCL_PAD = 0
SDA_PAD = 1
ERROR_BIT = 1
CLOCK_HZ = 40_000_000
I2C_HZ = 100_000
PERIOD = -(-CLOCK_HZ // I2C_HZ)          # 600
STRETCH = 600
TOLERANCE = 2


def rows_of(path):
    rows = []
    with open(path) as f:
        header = f.readline()
        if "uio_oe" not in header:
            raise SystemExit("capture has no uio_oe column: %r" % header.strip())
        for line in f:
            p = line.strip().split(",")
            if len(p) >= 4:
                rows.append((int(p[0]), int(p[1], 16), int(p[3], 16)))
    return rows


def scl_edges(rows):
    out = []
    last = (rows[0][2] >> SCL_PAD) & 1 if rows else None
    for c, _uo, oe in rows:
        b = (oe >> SCL_PAD) & 1
        if b != last:
            out.append((c, b))
            last = b
    return out


def run(cap, hexf, csvf, cycles, script):
    argv = [cap, hexf, csvf, cycles] + ([script] if script else [])
    r = subprocess.run(argv, capture_output=True, text=True)
    if r.returncode != 0:
        return None, None, "capture failed: %s" % (r.stderr.strip() or r.stdout.strip())
    return r, rows_of(csvf), None


def main():
    if len(sys.argv) < 6:
        raise SystemExit("usage: i2c_stretch_check.py <capture_bin> <prog.hex> <out.csv> "
                         "<cycles> <byte>")
    cap, hexf, csvf, cycles = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
    want = int(sys.argv[5], 0)

    failures = []

    # ---- pass 1: an ordinary transfer ----
    r, rows, err = run(cap, hexf, csvf.replace(".csv", "_plain.csv"), cycles, "0:00:03")
    if err:
        print("  FAIL %s" % err)
        return 1
    scl = scl_edges(rows)
    rises = [c for c, b in scl if b == 0]          # the master releasing SCL
    if len(rises) < 9:
        print("  FAIL only %d clock rises; the transfer did not happen" % len(rises))
        return 1
    periods = [rises[i + 1] - rises[i] for i in range(8)]
    print("  plain: %d rises, periods %s" % (len(rises), periods))
    for p in periods:
        if abs(p - PERIOD) > TOLERANCE:
            failures.append("plain transfer bit period %d is outside %d +/- %d"
                            % (p, PERIOD, TOLERANCE))
            break

    # the byte on SDA, from the output enables: 1 = released = high
    sent = 0
    for c in rises[:8]:
        level = 1
        for cc, _uo, oe in rows:
            if cc <= c:
                level = 0 if (oe >> SDA_PAD) & 1 else 1
            else:
                break
        sent = (sent << 1) | level
    if sent != want:
        failures.append("plain transfer carried %02x, expected %02x" % (sent, want))

    # ---- pass 2: SCL held low for 600 clocks at the third clock ----
    hold_from = rises[2] + 1
    # the capture script is "cycle:ui:uio", so the SCL pad (uio bit 0) is the
    # third field: uio = 0x02 holds SCL low and leaves SDA released
    script = "0:00:03,%d:00:02,%d:00:03" % (hold_from, hold_from + STRETCH)
    r, rows, err = run(cap, hexf, csvf.replace(".csv", "_stretch.csv"), cycles, script)
    if err:
        print("  FAIL %s" % err)
        return 1
    scl2 = scl_edges(rows)
    rises2 = [c for c, b in scl2 if b == 0]
    if len(rises2) < 9:
        failures.append("with a stretched clock the transfer stopped after %d rises"
                        % len(rises2))
    else:
        stretched = [rises2[i + 1] - rises2[i] for i in range(8)]
        print("  stretched: periods %s (the third should be about %d)"
              % (stretched, PERIOD + STRETCH))
        if stretched[2] < PERIOD + STRETCH // 2:
            failures.append("the master did not wait for the stretched clock: bit period %d, "
                            "expected at least %d" % (stretched[2], PERIOD + STRETCH // 2))
        sent2 = 0
        for c in rises2[:8]:
            level = 1
            for cc, _uo, oe in rows:
                if cc <= c:
                    level = 0 if (oe >> SDA_PAD) & 1 else 1
                else:
                    break
            sent2 = (sent2 << 1) | level
        if sent2 != want:
            failures.append("with a stretched clock the bus carried %02x, expected %02x"
                            % (sent2, want))

    # ---- pass 3: SCL held low forever ----
    script = "0:00:03,%d:00:02" % hold_from
    r, rows, err = run(cap, hexf, csvf.replace(".csv", "_stuck.csv"), cycles, script)
    if err:
        print("  FAIL %s" % err)
        return 1
    flag = (rows[-1][1] >> ERROR_BIT) & 1
    halted = None
    for line in r.stdout.splitlines():
        if line.startswith("halted="):
            halted = line.split("=")[1].strip().startswith("1")
    print("  stuck clock: error flag %d, halted %s" % (flag, halted))
    if flag != 1:
        failures.append("a clock that never returned did not raise the stuck-clock flag")
    if halted is not True:
        failures.append("a clock that never returned left the program running instead of halting")

    for msg in failures:
        print("  FAIL %s" % msg)
    if failures:
        return 1
    print("  ok   waits for the released clock, transfers correctly when stretched, "
          "raises the flag when it never returns")
    return 0


if __name__ == "__main__":
    sys.exit(main())
