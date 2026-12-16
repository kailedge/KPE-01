#!/usr/bin/env python3
"""Require the I2C master to notice a missing acknowledge, and not to invent one.

Two passes, both required:

  pass 1  the pull-ups hold SDA high through the ninth clock, which is a NACK.
          The master must raise its NACK flag (uo_out[1]) and must have read the
          acknowledge bit as a one.
  pass 2  SDA is pulled low through the ninth clock, which is an ACK. The master
          must leave the flag clear and read the bit as a zero.

A program that ignores the acknowledge passes pass 2 and fails pass 1; a program
that always claims a NACK passes pass 1 and fails pass 2. The bus traffic itself
is checked by i2c_master_check.py, so this script only judges the decision the
master made about the ninth clock.

usage: i2c_nack_check.py <capture_bin> <prog.hex> <out.csv> <cycles> <byte>
"""
import os
import subprocess
import sys

SCL_PAD = 0
SDA_PAD = 1
NACK_BIT = 1          # uo_out[1]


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


def scl_rises(rows):
    out = []
    last = (rows[0][2] >> SCL_PAD) & 1 if rows else None
    for c, _uo, oe in rows:
        b = (oe >> SCL_PAD) & 1
        if b == 0 and last == 1:
            out.append(c)
        last = b
    return out


def flag_and_byte(cap, hexf, csvf, cycles, script, label):
    argv = [cap, hexf, csvf, cycles] + ([script] if script else [])
    r = subprocess.run(argv, capture_output=True, text=True)
    if r.returncode != 0:
        return None, None, "capture failed: %s" % (r.stderr.strip() or r.stdout.strip())
    rows = rows_of(csvf)
    flag = (rows[-1][1] >> NACK_BIT) & 1 if rows else None
    regs = None
    for line in r.stdout.splitlines():
        if line.startswith("regs="):
            regs = int(line.split("=")[1], 16)
    if regs is None:
        return None, None, "the capture did not report the register file"
    got = (regs >> 16) & 0xFF          # R2
    print("  %s: NACK flag %d, R2 = %02x" % (label, flag, got))
    return flag, got, None


def main():
    if len(sys.argv) < 6:
        raise SystemExit("usage: i2c_nack_check.py <capture_bin> <prog.hex> <out.csv> "
                         "<cycles> <byte>")
    cap, hexf, csvf, cycles = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
    want = int(sys.argv[5], 0)
    if want != 0:
        raise SystemExit("this check drives an acknowledge, so the byte on the bus does not "
                         "decide the outcome; pass 0 as the byte argument")

    failures = []

    # ---- pass 1: nobody acknowledges ----
    flag, got, err = flag_and_byte(cap, hexf, csvf.replace(".csv", "_nack.csv"), cycles,
                                   "0:00:03", "SDA high at the ninth clock")
    if err:
        print("  FAIL %s" % err)
        return 1
    if flag != 1:
        failures.append("the slave did not acknowledge and the master did not raise the NACK flag")
    if got != 1:
        failures.append("the acknowledge bit was read as %02x, expected 01 (a one is a NACK)" % got)

    # ---- pass 2: the slave acknowledges ----
    rows = rows_of(csvf.replace(".csv", "_nack.csv"))
    rises = scl_rises(rows)
    if len(rises) < 9:
        print("  FAIL only %d clock rising edges; cannot locate the acknowledge clock" % len(rises))
        return 1
    ack_rise = rises[8]
    script = "0:00:03,%d:00:01,%d:00:03" % (max(0, ack_rise - 40), ack_rise + 400)
    flag, got, err = flag_and_byte(cap, hexf, csvf.replace(".csv", "_ack.csv"), cycles,
                                   script, "SDA pulled low at the ninth clock")
    if err:
        print("  FAIL %s" % err)
        return 1
    if flag != 0:
        failures.append("the slave acknowledged and the master still raised the NACK flag")
    if got != 0:
        failures.append("the acknowledge bit was read as %02x, expected 00 (a zero is an ACK)" % got)

    for msg in failures:
        print("  FAIL %s" % msg)
    if failures:
        return 1
    print("  ok   NACK raises the flag, ACK clears it, and the bit read matches in both cases")
    return 0


if __name__ == "__main__":
    sys.exit(main())
