#!/usr/bin/env python3
"""Drive a UART frame with a broken stop bit and require the error to be raised.

Two passes, and both have to hold, so neither a program that always raises the
flag nor one that never raises it can pass:

  pass 1  a frame whose stop bit is low. The framing error flag (uo_out[1]) must
          be high, and the received byte in R2 must still be the byte that was
          sent. A flag that goes high because the receiver lost sync is not the
          same thing as one that goes high because the stop bit was wrong, and
          only checking the byte separates them.
  pass 2  a well-formed frame. The flag must be low and the byte must be right.

The stop bit is sampled at the centre of bit 9, which is 9.5 bit periods after
the start edge, so the level driven from 9 bit periods onwards is the level the
receiver sees as the stop bit.

usage: uart_rx_err_check.py <capture_bin> <prog.hex> <out.csv> <cycles> <byte>
"""
import os
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from uart_tx_check import BIT_PERIOD  # noqa: E402

RX_PIN = 0            # ui_in[0] is the receive line
ERROR_BIT = 1         # uo_out[1] is the framing error flag
FRAME_START = 40000   # well after the loader has finished and the core started


def ui_script(byte, stop_level, start=FRAME_START, period=BIT_PERIOD):
    """Idle high, a start bit, eight data bits, then a stop bit at stop_level."""
    items = ["0:01:00"]
    items.append("%d:00:00" % start)
    for i in range(8):
        level = (byte >> i) & 1
        items.append("%d:%02x:00" % (start + period * (i + 1), level))
    items.append("%d:%02x:00" % (start + period * 9, stop_level))
    return ",".join(items)


def run_case(cap, hexf, csvf, cycles, byte, stop_level, label):
    script = ui_script(byte, stop_level)
    r = subprocess.run([cap, hexf, csvf, cycles, script], capture_output=True, text=True)
    if r.returncode != 0:
        return None, None, "capture failed: %s" % (r.stderr.strip() or r.stdout.strip())

    # the flag is the settled level of uo_out[1] at the end of the run
    flag = None
    with open(csvf) as f:
        header = f.readline()
        if "uo_out" not in header:
            return None, None, "capture has no uo_out column"
        for line in f:
            p = line.strip().split(",")
            if len(p) >= 2:
                flag = (int(p[1], 16) >> ERROR_BIT) & 1
    regs = None
    for line in r.stdout.splitlines():
        if line.startswith("regs="):
            regs = int(line.split("=")[1], 16)
    if regs is None:
        return None, None, "the capture did not report the register file"
    got = (regs >> 16) & 0xFF       # R2
    print("  %s: error flag %d, R2 = %02x" % (label, flag, got))
    return flag, got, None


def main():
    if len(sys.argv) < 6:
        raise SystemExit("usage: uart_rx_err_check.py <capture_bin> <prog.hex> <out.csv> "
                         "<cycles> <byte>")
    cap, hexf, csvf, cycles = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
    want = int(sys.argv[5], 0)

    failures = []

    flag, got, err = run_case(cap, hexf, csvf.replace(".csv", "_bad.csv"), cycles, want, 0,
                              "stop bit low")
    if err:
        print("  FAIL %s" % err)
        return 1
    if flag != 1:
        failures.append("a frame with no stop bit did not raise the framing error flag")
    if got != want:
        failures.append("the byte on the bad frame decoded as %02x, expected %02x" % (got, want))

    flag, got, err = run_case(cap, hexf, csvf.replace(".csv", "_good.csv"), cycles, want, 1,
                              "stop bit high")
    if err:
        print("  FAIL %s" % err)
        return 1
    if flag != 0:
        failures.append("a well-formed frame raised the framing error flag")
    if got != want:
        failures.append("the byte on the good frame decoded as %02x, expected %02x" % (got, want))

    for msg in failures:
        print("  FAIL %s" % msg)
    if failures:
        return 1
    print("  ok   bad frame raises the flag with the byte intact, good frame leaves it clear")
    return 0


if __name__ == "__main__":
    sys.exit(main())
