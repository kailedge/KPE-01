#!/usr/bin/env python3
"""Check that the I2C master waits for a clock it released, and gives up if it never comes.

Three core passes plus three timeout-boundary passes, all required:

  pass 1  the pull-ups are driven high throughout. The transfer must complete
          normally: the byte on SDA, the acknowledge slot released, a valid
          STOP, error flag clear, and a bit period of 400 clocks.
  pass 2  SCL is held low for 600 clocks past the master's release on the third
          clock. The master must wait: the bit period that contains the stretch
          must grow by at least 300 clocks, the byte must still be right, a
          valid STOP must follow, and the error flag must stay clear.
  pass 3  timeout - 1 (2870 clocks past release): must succeed with valid STOP
          and error flag clear.
  pass 4  timeout (2871 clocks past release): must abort at bit 2, raise the
          stuck-clock flag on uo_out[1], emit no STOP, and halt.
  pass 5  timeout + 1 (2872 clocks past release): must abort at bit 2, raise
          the stuck-clock flag on uo_out[1], emit no STOP, and halt.
  pass 6  SCL is held low forever from the same point. The master must stop
          rather than hang: the stuck-clock flag on uo_out[1] goes high, no
          STOP is emitted, and the program halts within its bound.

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
PERIOD = -(-CLOCK_HZ // I2C_HZ)          # 400
STRETCH = 600
TIMEOUT_STRETCH = 2871                   # first hold duration past release that trips sclstuck
TOLERANCE = 2


def rows_of(path):
    rows = []
    with open(path) as f:
        header = f.readline()
        if "uio_oe" not in header:
            raise SystemExit("capture has no uio_oe column: %r" % header.strip())
        if "uio_in" not in header:
            raise SystemExit("capture has no uio_in column: %r" % header.strip())
        for line in f:
            p = line.strip().split(",")
            if len(p) >= 6:
                rows.append((int(p[0]), int(p[1], 16), int(p[3], 16), int(p[5], 16)))
    return rows


def scl_edges(rows):
    out = []
    last = (rows[0][2] >> SCL_PAD) & 1 if rows else None
    for c, _uo, oe, _ui in rows:
        b = (oe >> SCL_PAD) & 1
        if b != last:
            out.append((c, b))
            last = b
    return out


def bus_level(oe, uio_in, pad):
    """Effective open-drain wired-AND level for a bidirectional pad."""
    return 0 if ((oe >> pad) & 1) else ((uio_in >> pad) & 1)


def find_stops(rows):
    """Cycles where SDA rises while SCL stays high (valid I2C STOP)."""
    stops = []
    if not rows:
        return stops
    prev_scl = bus_level(rows[0][2], rows[0][3], SCL_PAD)
    prev_sda = bus_level(rows[0][2], rows[0][3], SDA_PAD)
    for c, _uo, oe, uio_in in rows[1:]:
        scl = bus_level(oe, uio_in, SCL_PAD)
        sda = bus_level(oe, uio_in, SDA_PAD)
        if prev_scl == 1 and scl == 1 and prev_sda == 0 and sda == 1:
            stops.append(c)
        prev_scl = scl
        prev_sda = sda
    return stops


def decode_byte_oe(rows, rises):
    sent = 0
    for c in rises[:8]:
        level = 1
        for cc, _uo, oe, _ui in rows:
            if cc <= c:
                level = 0 if (oe >> SDA_PAD) & 1 else 1
            else:
                break
        sent = (sent << 1) | level
    return sent


def run(cap, hexf, csvf, cycles, script):
    argv = [cap, hexf, csvf, cycles] + ([script] if script else [])
    r = subprocess.run(argv, capture_output=True, text=True)
    if r.returncode != 0:
        return None, None, "capture failed: %s" % (r.stderr.strip() or r.stdout.strip())
    return r, rows_of(csvf), None


def parse_halted(stdout):
    for line in stdout.splitlines():
        if line.startswith("halted="):
            return line.split("=")[1].strip().startswith("1")
    return None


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
    pulls = [c for c, b in scl if b == 1]          # the master pulling SCL low
    if len(rises) < 9:
        print("  FAIL only %d clock rises; the transfer did not happen" % len(rises))
        return 1
    periods = [rises[i + 1] - rises[i] for i in range(8)]
    stops = find_stops(rows)
    flag1 = (rows[-1][1] >> ERROR_BIT) & 1
    halted1 = parse_halted(r.stdout)
    print("  plain: %d rises, periods %s, stops=%s, error=%d, halted=%s"
          % (len(rises), periods, stops, flag1, halted1))
    for p in periods:
        if abs(p - PERIOD) > TOLERANCE:
            failures.append("plain transfer bit period %d is outside %d +/- %d"
                            % (p, PERIOD, TOLERANCE))
            break

    sent = decode_byte_oe(rows, rises)
    if sent != want:
        failures.append("plain transfer carried %02x, expected %02x" % (sent, want))
    if flag1 != 0:
        failures.append("plain transfer raised stuck-clock error flag uo_out[1]")
    if len(stops) != 1 or stops[0] <= rises[8]:
        failures.append("plain transfer did not emit exactly one valid STOP after ACK (stops=%s)" % stops)
    if halted1 is not True:
        failures.append("plain transfer did not halt cleanly")

    # ---- pass 2: SCL held low for 600 clocks at the third clock ----
    hold_start = pulls[2]
    mrel = rises[2]
    # Hold SCL low during the master's low phase so there is no glitch on release.
    script = "0:00:03,%d:00:02,%d:00:03" % (hold_start, mrel + STRETCH)
    r, rows, err = run(cap, hexf, csvf.replace(".csv", "_stretch.csv"), cycles, script)
    if err:
        print("  FAIL %s" % err)
        return 1
    scl2 = scl_edges(rows)
    rises2 = [c for c, b in scl2 if b == 0]
    stops2 = find_stops(rows)
    flag2 = (rows[-1][1] >> ERROR_BIT) & 1
    halted2 = parse_halted(r.stdout)
    if len(rises2) < 9:
        failures.append("with a stretched clock the transfer stopped after %d rises"
                        % len(rises2))
    else:
        stretched = [rises2[i + 1] - rises2[i] for i in range(8)]
        print("  stretched: periods %s (the third should be about %d), stops=%s, error=%d, halted=%s"
              % (stretched, PERIOD + STRETCH, stops2, flag2, halted2))
        if stretched[2] < PERIOD + STRETCH // 2:
            failures.append("the master did not wait for the stretched clock: bit period %d, "
                            "expected at least %d" % (stretched[2], PERIOD + STRETCH // 2))
        sent2 = decode_byte_oe(rows, rises2)
        if sent2 != want:
            failures.append("with a stretched clock the bus carried %02x, expected %02x"
                            % (sent2, want))
        if flag2 != 0:
            failures.append("stretched transfer raised stuck-clock error flag uo_out[1]")
        if len(stops2) != 1 or stops2[0] <= rises2[8]:
            failures.append("stretched transfer did not emit exactly one valid STOP after ACK (stops=%s)" % stops2)
        if halted2 is not True:
            failures.append("stretched transfer did not halt cleanly")

    # ---- passes 3-5: timeout boundary (timeout - 1, timeout, timeout + 1) ----
    # timeout - 1 must complete cleanly with valid STOP and error=0
    script = "0:00:03,%d:00:02,%d:00:03" % (hold_start, mrel + TIMEOUT_STRETCH - 1)
    r, rows, err = run(cap, hexf, csvf.replace(".csv", "_timeout_m1.csv"), cycles, script)
    if err:
        print("  FAIL %s" % err)
        return 1
    scl_m1 = scl_edges(rows)
    rises_m1 = [c for c, b in scl_m1 if b == 0]
    stops_m1 = find_stops(rows)
    flag_m1 = (rows[-1][1] >> ERROR_BIT) & 1
    halted_m1 = parse_halted(r.stdout)
    sent_m1 = decode_byte_oe(rows, rises_m1) if len(rises_m1) >= 8 else -1
    print("  timeout-1 (%d): %d rises, byte=%02x, stops=%s, error=%d, halted=%s"
          % (TIMEOUT_STRETCH - 1, len(rises_m1), sent_m1 & 0xFF, stops_m1, flag_m1, halted_m1))
    if len(rises_m1) < 9:
        failures.append("timeout-1 transfer stopped after %d rises" % len(rises_m1))
    if sent_m1 != want:
        failures.append("timeout-1 transfer carried %02x, expected %02x" % (sent_m1, want))
    if flag_m1 != 0:
        failures.append("timeout-1 transfer raised stuck-clock error flag uo_out[1]")
    if len(stops_m1) != 1 or (len(rises_m1) > 8 and stops_m1[0] <= rises_m1[8]):
        failures.append("timeout-1 transfer did not emit exactly one valid STOP after ACK (stops=%s)" % stops_m1)
    if halted_m1 is not True:
        failures.append("timeout-1 transfer did not halt cleanly")

    # timeout and timeout + 1 must both trip sclstuck at bit 2
    for label, stretch_len in (("timeout", TIMEOUT_STRETCH), ("timeout+1", TIMEOUT_STRETCH + 1)):
        script = "0:00:03,%d:00:02,%d:00:03" % (hold_start, mrel + stretch_len)
        tag = label.replace("+", "p")
        r, rows, err = run(cap, hexf, csvf.replace(".csv", "_%s.csv" % tag), cycles, script)
        if err:
            print("  FAIL %s" % err)
            return 1
        scl_t = scl_edges(rows)
        rises_t = [c for c, b in scl_t if b == 0]
        stops_t = find_stops(rows)
        flag_t = (rows[-1][1] >> ERROR_BIT) & 1
        halted_t = parse_halted(r.stdout)
        print("  %s (%d): %d rises, stops=%s, error=%d, halted=%s"
              % (label, stretch_len, len(rises_t), stops_t, flag_t, halted_t))
        if len(rises_t) != 3:
            failures.append("%s expected 3 rises before abort, got %d" % (label, len(rises_t)))
        if flag_t != 1:
            failures.append("%s did not raise the stuck-clock error flag" % label)
        if halted_t is not True:
            failures.append("%s left the program running instead of halting" % label)
        if stops_t:
            failures.append("%s unexpectedly emitted STOP at %s" % (label, stops_t))

    # ---- pass 6: SCL held low forever ----
    script = "0:00:03,%d:00:02" % hold_start
    r, rows, err = run(cap, hexf, csvf.replace(".csv", "_stuck.csv"), cycles, script)
    if err:
        print("  FAIL %s" % err)
        return 1
    flag = (rows[-1][1] >> ERROR_BIT) & 1
    stops3 = find_stops(rows)
    halted = parse_halted(r.stdout)
    print("  stuck clock: error flag %d, stops=%s, halted %s" % (flag, stops3, halted))
    if flag != 1:
        failures.append("a clock that never returned did not raise the stuck-clock flag")
    if halted is not True:
        failures.append("a clock that never returned left the program running instead of halting")
    if stops3:
        failures.append("a clock that never returned unexpectedly emitted STOP at %s" % stops3)

    for msg in failures:
        print("  FAIL %s" % msg)
    if failures:
        return 1
    print("  ok   waits for the released clock, transfers correctly with valid STOP up to "
          "timeout-1, times out at timeout/timeout+1/stuck")
    return 0


if __name__ == "__main__":
    sys.exit(main())
