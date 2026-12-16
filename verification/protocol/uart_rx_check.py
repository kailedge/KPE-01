#!/usr/bin/env python3
"""Drive a UART frame into the chip and decode the frame it echoes back.

The receiver under test waits for the start edge, samples eight data bits at
their centres, then transmits the byte it received. This script presents a
frame with exact 6250-clock bit timing, then decodes the echo from the capture
and compares it with what it sent.

Why echo and not a register: the echo is a waveform the chip produced from a
waveform this script produced, so it proves the receive path and the transmit
path agree. A register read would only prove the program ran.

usage: uart_rx_check.py <capture_bin> <prog.hex> <out.csv> <cycles> <byte>
"""
import os
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from uart_tx_check import BIT_PERIOD, decode, transitions  # noqa: E402

RX_PIN = 0        # ui_in[0] is the receive line
FRAME_START = 40000   # well after the loader has finished and the core started


def ui_script(byte, start=FRAME_START, period=BIT_PERIOD):
    """Idle high, then a start bit and eight data bits at exact bit spacing."""
    items = ["0:01:00"]                      # idle high from the first cycle
    level = 0                                # start bit
    items.append("%d:%02x:00" % (start, level))
    for i in range(8):
        level = (byte >> i) & 1
        items.append("%d:%02x:00" % (start + period * (i + 1), level))
    # the stop bit is high and the line stays idle high, so no further entry
    return ",".join(items)


def main():
    if len(sys.argv) < 6:
        raise SystemExit("usage: uart_rx_check.py <capture_bin> <prog.hex> <out.csv> <cycles> <byte>")
    cap, hexf, csvf, cycles, want = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4], int(sys.argv[5], 0)
    script = ui_script(want)
    r = subprocess.run([cap, hexf, csvf, cycles, script], capture_output=True, text=True)
    if r.returncode != 0:
        print("  FAIL capture: %s" % (r.stderr.strip() or r.stdout.strip()))
        return 1

    print("  sent %02x as a %d-clock-per-bit frame starting at cycle %d"
          % (want, BIT_PERIOD, FRAME_START))
    # The echo comes after the frame is received, so look for the first frame
    # that starts after the input frame has finished.
    trans = [t for t in transitions(csvf) if t[0] > FRAME_START + BIT_PERIOD * 10]
    if not trans:
        print("  FAIL the chip never transmitted anything after receiving")
        return 1

    # decode() wants a file; give it a trimmed capture of the echo only
    echo_csv = csvf.replace(".csv", "_echo.csv")
    with open(csvf) as f:
        header = f.readline()
        lines = [l for l in f if l.strip() and int(l.split(",")[0]) > FRAME_START + BIT_PERIOD * 10]
    with open(echo_csv, "w") as f:
        f.write(header)
        f.writelines(lines)

    rc = decode(echo_csv, want)
    if rc != 0:
        return rc
    print("  ok   the chip echoed back the byte it received")
    return 0


if __name__ == "__main__":
    sys.exit(main())
