#!/usr/bin/env python3
"""Drive PS/2 frames at the receiver and require it to time out, flag, and recover.

Pass 1  a frame that stops after two clock edges, then 20000 clocks of silence.
        The receiver must raise its error flag (uo_out[1]) instead of waiting
        forever, and must still be listening. A complete, well-formed frame is
        then sent: the receiver must accept it and set the good-frame flag
        (uo_out[2]). This is the pass that fails if the timeout is missing: the
        program never returns to idle, so the second frame is never seen.
Pass 2  a complete frame with the parity bit inverted. The receiver must raise
        the error flag and must not set the good-frame flag. Without this, a
        receiver that accepts everything would pass pass 1.

PS/2 device-to-host timing is 4800 clocks per bit at 12.5 kHz. The host samples
DATA on the falling clock edge, so each bit is presented while CLK is high and
then CLK is driven low.

usage: ps2_rx_timeout_check.py <capture_bin> <prog.hex> <out.csv> <cycles> <byte>
"""
import subprocess
import sys

CLOCK_HZ = 40_000_000
PS2_HZ = 12_500
BIT_PERIOD = -(-CLOCK_HZ // PS2_HZ)      # 4800
HALF = BIT_PERIOD // 2

CLK_PIN = 1          # ui_in[1]
DATA_PIN = 2         # ui_in[2]
ERROR_BIT = 1        # uo_out[1]
GOOD_BIT = 2         # uo_out[2]


def frame_bits(byte, parity_ok=True):
    """Start, eight data bits LSB first, odd parity, stop."""
    bits = [0]
    ones = 0
    for i in range(8):
        b = (byte >> i) & 1
        bits.append(b)
        ones += b
    parity = 1 if ones % 2 == 0 else 0      # odd parity
    if not parity_ok:
        parity ^= 1
    bits.append(parity)
    bits.append(1)
    return bits


def emit(items, start, bits):
    """Append one frame to the script, returning the cycle it ends at."""
    clk_high = (1 << CLK_PIN)
    for i, b in enumerate(bits):
        level = (b << DATA_PIN) | clk_high
        items.append("%d:%02x:00" % (start + i * BIT_PERIOD, level))
        items.append("%d:%02x:00" % (start + i * BIT_PERIOD + HALF, level & ~clk_high))
    end = start + len(bits) * BIT_PERIOD
    items.append("%d:%02x:00" % (end, clk_high | (1 << DATA_PIN)))
    return end


def run(cap, hexf, csvf, cycles, script):
    r = subprocess.run([cap, hexf, csvf, cycles, script], capture_output=True, text=True)
    if r.returncode != 0:
        return None, None, "capture failed: %s" % (r.stderr.strip() or r.stdout.strip())
    return r, csvf, None


def flags(csvf):
    err = 0
    good = 0
    with open(csvf) as f:
        header = f.readline()
        if "uo_out" not in header:
            raise SystemExit("capture has no uo_out column")
        for line in f:
            p = line.strip().split(",")
            if len(p) >= 2:
                v = int(p[1], 16)
                err = max(err, (v >> ERROR_BIT) & 1)
                good = max(good, (v >> GOOD_BIT) & 1)
    return err, good


def main():
    if len(sys.argv) < 6:
        raise SystemExit("usage: ps2_rx_timeout_check.py <capture_bin> <prog.hex> <out.csv> "
                         "<cycles> <byte>")
    cap, hexf, csvf, cycles = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
    want = int(sys.argv[5], 0)

    failures = []

    # ---- pass 1: a frame that stops, then a good one ----
    items = ["0:00:00"]
    bits = frame_bits(want)
    truncated = bits[:3]                       # start plus two data bits
    emit(items, 40000, truncated)
    second = 40000 + len(truncated) * BIT_PERIOD + 20000
    emit(items, second, bits)
    script = ",".join(items)
    r, path, err = run(cap, hexf, csvf.replace(".csv", "_recover.csv"), cycles, script)
    if err:
        print("  FAIL %s" % err)
        return 1
    e, g = flags(path)
    halted = any(l.startswith("halted=1") for l in r.stdout.splitlines())
    print("  truncated frame then a good one: error flag %d, good flag %d, halted %s"
          % (e, g, halted))
    if e != 1:
        failures.append("the receiver did not flag the truncated frame")
    if g != 1:
        failures.append("after the truncated frame the receiver did not accept the next "
                        "frame, so it did not recover")
    if not halted:
        failures.append("the program did not halt after the good frame")

    # ---- pass 2: a complete frame with the wrong parity ----
    items = ["0:00:00"]
    emit(items, 40000, frame_bits(want, parity_ok=False))
    script = ",".join(items)
    r, path, err = run(cap, hexf, csvf.replace(".csv", "_parity.csv"), cycles, script)
    if err:
        print("  FAIL %s" % err)
        return 1
    e, g = flags(path)
    print("  bad parity: error flag %d, good flag %d" % (e, g))
    if e != 1:
        failures.append("a frame with the wrong parity was not flagged")
    if g != 0:
        failures.append("a frame with the wrong parity was accepted as good")

    for msg in failures:
        print("  FAIL %s" % msg)
    if failures:
        return 1
    print("  ok   times out on a broken frame, flags it, accepts the next good one, "
          "and rejects bad parity")
    return 0


if __name__ == "__main__":
    sys.exit(main())
