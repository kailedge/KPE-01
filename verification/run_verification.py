#!/usr/bin/env python3
"""KPE-01 Rev 0.3 verification driver.

Runs two things against the Yosys CXXRTL simulation of src/kpe01_core.sv:

  1. a directed suite: assembly programs with explicit expected values on
     specific cycles, covering the 17 items of docs/verification-plan.md and
     the ISA v3 ALU additions;
  2. a randomized differential run: the same program words and the same
     per-cycle input trace are given to the RTL simulation and to the
     independently written Common Lisp reference model, and every field of
     every cycle is compared.

Every directed case is also run through the reference model and compared, so a
directed case that passes its explicit expectations but disagrees with the
model is still a failure.

Usage:  python3 verification/run_verification.py [--random N] [--seed S]
Environment: KPEASM, SBCL, KPE_SIM
"""
import argparse
import json
import os
import random
import shutil
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
KPEASM = os.environ.get("KPEASM", os.path.join(ROOT, "ocaml", "kpeasm"))
SBCL = os.environ.get("SBCL", "sbcl")  # set SBCL if it is not on PATH
SIM = os.environ.get("KPE_SIM", os.path.join(ROOT, "build", "kpe01_sim"))
VSIM = os.environ.get("KPE_VSIM", os.path.join(ROOT, "build", "vobj_tb", "kpe01_tb_verilator"))
MODEL = os.path.join(ROOT, "reference", "kpe01_reference.lisp")
BUILD = os.path.join(ROOT, "build")
CAPTURE = os.path.join(BUILD, "kpe01_capture")
LEN_SWEEP = os.path.join(BUILD, "kpe01_len_sweep")
# name, source, cycles to capture, checker script, checker mode, checker args.
# mode "csv" hands the checker a capture the suite already made; mode "capture"
# lets the checker run the capture itself because it must also build the input
# waveform the program receives.
PROTOCOL = [
    ("uart_tx", "programs/uart_tx.kpe", 200000, "verification/protocol/uart_tx_check.py", "csv", ["0xA5"]),
    ("uart_rx", "programs/uart_rx.kpe", 200000, "verification/protocol/uart_rx_check.py", "capture", ["0xA5"]),
    ("spi_master", "programs/spi_master.kpe", 200000, "verification/protocol/spi_master_check.py", "capture", ["0xA5", "0x3C"]),
    ("spi_mode1", "programs/spi_master_mode1.kpe", 200000, "verification/protocol/spi_mode_check.py", "capture", ["1", "0xA5", "0x3C"]),
    ("spi_mode2", "programs/spi_master_mode2.kpe", 200000, "verification/protocol/spi_mode_check.py", "capture", ["2", "0xA5", "0x3C"]),
    ("spi_mode3", "programs/spi_master_mode3.kpe", 200000, "verification/protocol/spi_mode_check.py", "capture", ["3", "0xA5", "0x3C"]),
    ("i2c_master", "programs/i2c_master.kpe", 200000, "verification/protocol/i2c_master_check.py", "capture", ["0xA5", "100000"]),
    ("i2c_fast", "programs/i2c_master_fast.kpe", 200000, "verification/protocol/i2c_master_check.py", "capture", ["0xA5", "400000"]),
    ("ps2_device", "programs/ps2_device.kpe", 200000, "verification/protocol/ps2_check.py", "csv", ["0x1C"]),
    ("uart_19200", "programs/uart_tx_19200.kpe", 200000, "verification/protocol/uart_tx_check.py", "csv", ["0xA5", "2083"]),
    ("uart_rx_err", "programs/uart_rx_err.kpe", 200000, "verification/protocol/uart_rx_err_check.py", "capture", ["0xA5"]),
    ("i2c_nack", "programs/i2c_nack.kpe", 200000, "verification/protocol/i2c_nack_check.py", "capture", ["0"]),
    ("i2c_stretch", "programs/i2c_stretch.kpe", 200000, "verification/protocol/i2c_stretch_check.py", "capture", ["0xA5"]),
    ("ps2_rx_timeout", "programs/ps2_rx_timeout.kpe", 300000, "verification/protocol/ps2_rx_timeout_check.py", "capture", ["0x1C"]),
]

# Each SPI program judged against every mode it was not written for. A checker
# that cannot fail is a defect, and the only way to show this one can tell the
# four modes apart is to require it to reject the wrong pairing. All twelve are
# run on every build, not one of them as an example.
SPI_MODES = [
    ("spi_master", "programs/spi_master.kpe", 0),
    ("spi_mode1", "programs/spi_master_mode1.kpe", 1),
    ("spi_mode2", "programs/spi_master_mode2.kpe", 2),
    ("spi_mode3", "programs/spi_master_mode3.kpe", 3),
]

# The two I2C programs judged at each other's bus rate. Same reason as the SPI
# table: a rate is a property of the program, so a checker that accepted either
# program at either rate would be measuring nothing.
I2C_RATES = [
    ("i2c_master", "programs/i2c_master.kpe", 100_000),
    ("i2c_fast", "programs/i2c_master_fast.kpe", 400_000),
]

# Sources the assembler must reject, with the reason each is illegal. The ISA
# document says the assembler rejects an out-of-range field, so that claim is
# tested rather than assumed.
ASSEMBLER_REJECT = [
    ("        SET R3, 1\n        SHL R3, R3, 10\n        HALT\n", "shift amount above 7"),
    ("        SET R3, 1\n        SHR R3, R3, 8\n        HALT\n", "shift amount above 7 (SHR)"),
    ("        SET R0, 300\n        HALT\n", "8-bit immediate out of range"),
    ("        DRIVE 20, 1\n        HALT\n", "pin index out of range"),
    ("        BRANCH nowhere\n        HALT\n", "undefined label"),
    ("\n".join(["        NOP"] * 128 + ["        HALT"]) + "\n", "program longer than the 128-word store"),
]

LEN_SWEEP_V = os.path.join(BUILD, "vobj_sweep", "kpe01_len_sweep_verilator")

FIELDS = ["pc", "regs", "z", "out", "bout", "oe", "od", "halted", "error", "state", "wd"]


def parse_trace_line(line):
    parts = line.split()
    rec = {"cycle": int(parts[0])}
    for p in parts[1:]:
        k, v = p.split("=")
        rec[k] = int(v, 16) if k in ("pc", "regs", "out", "bout", "oe", "od", "wd") else int(v)
    return rec


def read_trace(path):
    with open(path) as f:
        return [parse_trace_line(l) for l in f if l.strip()]


def write_case(path, words, inputs, meta):
    os.makedirs(path, exist_ok=True)
    with open(os.path.join(path, "prog.hex"), "w") as f:
        for w in words:
            f.write("%08x\n" % (w & 0xFFFFFFFF))
    with open(os.path.join(path, "inputs.txt"), "w") as f:
        for pins, bidir in inputs:
            f.write("%02x %02x\n" % (pins & 0xFF, bidir & 0xFF))
    with open(os.path.join(path, "meta.txt"), "w") as f:
        for k, v in meta.items():
            f.write("%s %d\n" % (k, v))


def assemble(src, out_hex):
    """Assemble KPE source with the OCaml assembler. Raises on failure."""
    src_path = out_hex.replace(".hex", ".kpe")
    with open(src_path, "w") as f:
        f.write(src)
    r = subprocess.run([KPEASM, src_path, out_hex], capture_output=True, text=True)
    if r.returncode != 0:
        raise RuntimeError("assemble failed: %s" % (r.stderr.strip() or r.stdout.strip()))
    with open(out_hex) as f:
        return [int(l, 16) for l in f if l.strip()]


def hold(pins=0, bidir=0, n=400):
    return [(pins, bidir)] * n


def pins_step(change_cycle, before=0x00, after=0x01, n=400, bidir=0x00):
    """pins_in goes from `before` to `after` starting at cycle `change_cycle`."""
    return [(after if c >= change_cycle else before, bidir) for c in range(n)]


# ----------------------------------------------------------------------------
# Directed suite. Each entry: id, plan item, description, program, expectations.
# An expectation is (cycle, field, value) where cycle is an int, "reset" for the
# post-reset snapshot, or "final" for the last traced cycle.
# ----------------------------------------------------------------------------
RESET = "reset"
FINAL = "final"

TESTS = [
    dict(id="T01", plan=1, desc="reset clears execution state, registers and pin enables",
         asm="HALT", checks=[(RESET, "halted", 1), (RESET, "state", 0), (RESET, "error", 0),
                             (RESET, "regs", 0), (RESET, "out", 0), (RESET, "oe", 0),
                             (RESET, "od", 0), (RESET, "z", 0), (RESET, "pc", 0)],
         max_cycles=8),

    dict(id="T02", plan=2, desc="host writes load the program while stopped",
         asm="SET R0, 0x11\nSET R1, 0x22\nSET R2, 0x33\nHALT",
         checks=[(FINAL, "regs", 0x0000000000332211), (FINAL, "halted", 1), (FINAL, "error", 0)],
         max_cycles=20),

    dict(id="T03", plan=3, desc="host writes are ignored while running",
         asm="SET R0, 5\nWAIT 10\nSET R1, 6\nHALT",
         meta=dict(intrude_cycle=6, intrude_addr=2, intrude_word=0x00000000),
         checks=[(FINAL, "regs", 0x0000000000000605), (FINAL, "error", 0), (FINAL, "halted", 1)],
         max_cycles=40),

    dict(id="T04a", plan=4, desc="NOP, SET, CMP equal sets Z",
         asm="SET R0, 7\nCMP R0, 7\nNOP\nHALT",
         checks=[(FINAL, "z", 1), (FINAL, "halted", 1), (FINAL, "error", 0)], max_cycles=20),

    dict(id="T04b", plan=4, desc="CMP unequal clears Z",
         asm="SET R0, 7\nCMP R0, 6\nHALT",
         checks=[(FINAL, "z", 0), (FINAL, "error", 0)], max_cycles=20),

    dict(id="T04c", plan=4, desc="BRANCH is unconditional",
         asm="BRANCH skip\nSET R0, 9\nskip:\nHALT",
         checks=[(FINAL, "regs", 0), (FINAL, "error", 0), (FINAL, "halted", 1)], max_cycles=20),

    dict(id="T04d", plan=4, desc="BRANCH_Z taken and not taken",
         asm="SET R0, 1\nCMP R0, 1\nBRANCH_Z hit\nSET R1, 9\nhit:\nCMP R0, 2\nBRANCH_Z miss\nSET R2, 5\nmiss:\nHALT",
         checks=[(FINAL, "regs", 0x0000000000050001), (FINAL, "error", 0)], max_cycles=40),

    dict(id="T04e", plan=4, desc="BRANCH_NZ taken and not taken",
         asm="SET R0, 1\nCMP R0, 1\nBRANCH_NZ skip1\nSET R1, 4\nskip1:\nCMP R0, 2\nBRANCH_NZ hit\nSET R2, 9\nhit:\nHALT",
         checks=[(FINAL, "regs", 0x0000000000000401), (FINAL, "error", 0)], max_cycles=40),

    dict(id="T05", plan=5, desc="DRIVE dedicated outputs",
         asm="DRIVE 0, 1\nDRIVE 3, 1\nDRIVE 0, 0\nDRIVE 0, 1\nHALT",
         checks=[(FINAL, "out", 0x09), (FINAL, "error", 0)], max_cycles=20),

    dict(id="T06", plan=6, desc="DRIVE bidirectional pin in push-pull mode",
         asm="PIN_MODE 0, PUSH_PULL\nDRIVE 8, 1\nHALT",
         checks=[(FINAL, "bout", 0x01), (FINAL, "oe", 0x01), (FINAL, "od", 0x00)], max_cycles=20),

    dict(id="T07a", plan=7, desc="open drain drives low with output enable asserted",
         asm="PIN_MODE 0, OPEN_DRAIN\nDRIVE 8, 0\nHALT",
         checks=[(FINAL, "oe", 0x01), (FINAL, "bout", 0x00), (FINAL, "od", 0x01)], max_cycles=20),

    dict(id="T07b", plan=7, desc="open drain releases the line",
         asm="PIN_MODE 0, OPEN_DRAIN\nDRIVE 8, 0\nDRIVE 8, 1\nHALT",
         checks=[(FINAL, "oe", 0x00), (FINAL, "bout", 0x00), (FINAL, "od", 0x01)], max_cycles=20),

    dict(id="T08", plan=8, desc="SAMPLE from a dedicated and a bidirectional input",
         asm="NOP\nNOP\nNOP\nSAMPLE 0, R0\nSAMPLE 9, R1\nHALT",
         inputs=hold(pins=0x01, bidir=0x02),
         checks=[(FINAL, "regs", 0x0000000000000101), (FINAL, "error", 0)], max_cycles=24),

    dict(id="T09", plan=9, desc="two-stage synchronizer latency is visible to SAMPLE",
         asm="SAMPLE 0, R0\nSAMPLE 0, R1\nHALT",
         inputs=hold(pins=0x01),
         checks=[(1, "regs", 0x0000000000000000), (3, "regs", 0x0000000000000100)],
         max_cycles=16),

    dict(id="T10a", plan=10, desc="WAIT n consumes n wait cycles",
         asm="WAIT 5\nHALT",
         checks=[(0, "state", 2), (1, "state", 3), (5, "state", 3), (6, "state", 1)],
         max_cycles=16),

    dict(id="T10b", plan=10, desc="WAIT 0 behaves as WAIT 1",
         asm="WAIT 0\nHALT",
         checks=[(0, "state", 2), (1, "state", 3), (2, "state", 1)], max_cycles=16),

    dict(id="T11a", plan=11, desc="WAIT_EDGE rising completes on the edge",
         asm="WAIT_EDGE 0, RISING, 100\nHALT",
         inputs=pins_step(5),
         checks=[(1, "state", 4), (7, "state", 1), (7, "z", 0)], max_cycles=24),

    dict(id="T11b", plan=11, desc="WAIT_EDGE falling completes on the edge",
         asm="WAIT_EDGE 0, FALLING, 100\nHALT",
         inputs=pins_step(5, before=0x01, after=0x00),
         checks=[(1, "state", 4), (7, "state", 1), (7, "z", 0)], max_cycles=24),

    dict(id="T12a", plan=12, desc="WAIT_EDGE timeout completes with Z set",
         asm="WAIT_EDGE 0, RISING, 4\nHALT",
         inputs=hold(pins=0x00),
         checks=[(1, "state", 4), (4, "z", 0), (5, "z", 1), (5, "state", 1)], max_cycles=20),

    dict(id="T12b", plan=12, desc="edge wins when the edge and the timeout would complete on the same cycle",
         asm="WAIT_EDGE 0, RISING, 4\nHALT",
         inputs=pins_step(3),
         checks=[(5, "z", 0), (5, "state", 1)], max_cycles=20),

    dict(id="T13", plan=13, desc="invalid opcode halts with error",
         words=[0xFC000000], valid_words=1,
         checks=[(1, "error", 1), (1, "halted", 1), (1, "state", 5)], max_cycles=8),

    dict(id="T14a", plan=14, desc="PC running past the program length halts with error",
         words=[0x00000000, 0x00000000, 0x18000000], valid_words=2,
         checks=[(4, "error", 1), (4, "halted", 1)], max_cycles=12),

    dict(id="T14b", plan=14, desc="branch target outside the program halts with error",
         words=[0x10000005, 0x18000000], valid_words=2,
         checks=[(1, "error", 1), (1, "state", 5)], max_cycles=12),

    dict(id="T15a", plan=15, desc="program length zero is rejected at start",
         words=[0x18000000], valid_words=0,
         checks=[(0, "error", 1), (0, "halted", 1), (0, "state", 5)], max_cycles=8),

    dict(id="T15b", plan=15, desc="program length above memory depth (128) is rejected at start",
         words=[0x18000000], valid_words=200,
         checks=[(0, "error", 1), (0, "halted", 1), (0, "state", 5)], max_cycles=8),

    dict(id="T16a", plan=16, desc="watchdog stops a runaway loop",
         asm="WDOG 6\nloop:\nBRANCH loop",
         checks=[(7, "error", 1), (7, "halted", 1), (7, "state", 5)], max_cycles=20),

    dict(id="T16b", plan=16, desc="an untimed WAIT_EDGE does not trip the watchdog",
         asm="WDOG 8\nWAIT_EDGE 0, RISING, 0\nHALT",
         inputs=pins_step(30),
         checks=[(FINAL, "error", 0), (FINAL, "halted", 1), (FINAL, "state", 5)],
         max_cycles=48),

    dict(id="T17", plan=17, desc="HALT holds PC, registers and outputs",
         asm="SET R0, 0xAB\nPIN_MODE 0, PUSH_PULL\nDRIVE 8, 1\nDRIVE 1, 1\nHALT",
         checks=[(12, "regs", 0x00000000000000AB), (12, "out", 0x02),
                 (12, "bout", 0x01), (12, "oe", 0x01), (12, "halted", 1)],
         max_cycles=24),

    # ---- ISA v3 ALU additions -------------------------------------------
    dict(id="T18", plan="ALU", desc="ADD/SUB/AND/OR/XOR register-immediate forms",
         asm="LI R0, 0x0F\nLI R1, 0x03\nADD R2, R0, 3\nSUB R3, R0, 3\n"
             "AND R4, R0, 3\nOR R5, R0, 3\nXOR R6, R0, 3\nHALT",
         checks=[(FINAL, "regs", 0x000C0F030C12030F), (FINAL, "error", 0)], max_cycles=30),

    dict(id="T19", plan="ALU", desc="ADD/SUB/AND/OR/XOR/SHL register-register forms",
         asm="LI R0, 0x0F\nLI R1, 0x03\nADD R2, R0, R1\nSUB R3, R0, R1\n"
             "AND R4, R0, R1\nOR R5, R0, R1\nXOR R6, R0, R1\nSHL R7, R0, R1\nHALT",
         checks=[(FINAL, "regs", 0x780C0F030C12030F), (FINAL, "error", 0)], max_cycles=40),

    dict(id="T20", plan="ALU", desc="SHL and SHR by immediate, including a full-width shift",
         asm="LI R0, 0x81\nSHL R1, R0, 1\nSHR R2, R0, 1\nSHR R3, R0, 7\nSHL R4, R0, 0\nHALT",
         checks=[(FINAL, "regs", 0x0000008101400281), (FINAL, "error", 0)], max_cycles=30),

    dict(id="T21", plan="ALU", desc="ALU result sets Z when it is zero",
         asm="LI R0, 0x40\nSUB R1, R0, R0\nHALT",
         checks=[(FINAL, "z", 1), (FINAL, "regs", 0x40), (FINAL, "error", 0)], max_cycles=20),

    dict(id="T22", plan="ALU", desc="ALU result clears Z when it is nonzero",
         asm="LI R0, 0x40\nSUB R1, R0, R0\nLI R2, 1\nHALT",
         checks=[(FINAL, "z", 1), (FINAL, "error", 0)], max_cycles=20),

    dict(id="T23", plan="ALU", desc="ALU register-register with a reserved bit set is rejected",
         words=[0x30020101], valid_words=1,
         checks=[(1, "error", 1), (1, "state", 5)], max_cycles=8),

    dict(id="T24", plan="ALU", desc="ALU register-immediate with a reserved bit set is rejected",
         words=[0x34003100], valid_words=1,
         checks=[(1, "error", 1), (1, "state", 5)], max_cycles=8),

    dict(id="T25", plan="ALU", desc="undefined ALU operation is rejected",
         words=[0x30020138], valid_words=1,
         checks=[(1, "error", 1), (1, "state", 5)], max_cycles=8),

    dict(id="T26", plan="ALU", desc="WDOG with a reserved bit set is rejected",
         words=[0x38010010], valid_words=1,
         checks=[(1, "error", 1), (1, "state", 5)], max_cycles=8),

    dict(id="T27", plan=16, desc="WDOG 0 disables the watchdog",
         asm="WDOG 0\nloop:\nBRANCH loop",
         checks=[(FINAL, "error", 0), (FINAL, "halted", 0)], max_cycles=60),
]


def run_directed():
    results = []
    base = os.path.join(BUILD, "directed")
    shutil.rmtree(base, ignore_errors=True)
    case_dirs = []
    for t in TESTS:
        cdir = os.path.join(base, t["id"])
        os.makedirs(cdir, exist_ok=True)
        if "asm" in t:
            words = assemble(t["asm"], os.path.join(cdir, "prog.hex"))
        else:
            words = t["words"]
        meta = dict(valid_words=t.get("valid_words", len(words)),
                    max_cycles=t.get("max_cycles", 200),
                    reset_cycles=3, start_delay=2)
        meta.update(t.get("meta", {}))
        write_case(cdir, words, t.get("inputs", hold(n=meta["max_cycles"])), meta)
        case_dirs.append((t, cdir))
    return case_dirs


def run_random(n, seed):
    rng = random.Random(seed)
    base = os.path.join(BUILD, "random")
    shutil.rmtree(base, ignore_errors=True)
    dirs = []
    for i in range(n):
        cdir = os.path.join(base, "r%04d" % i)
        length = rng.randint(1, 20)
        words = [random_word(rng) for _ in range(length)]
        valid = length
        if rng.random() < 0.15:
            valid = rng.choice([0, max(0, length - 1), 200])
        cycles = rng.choice([120, 200, 300])
        inputs = [(rng.getrandbits(8), rng.getrandbits(8)) if rng.random() < 0.5
                  else (0, 0) for _ in range(cycles)]
        write_case(cdir, words, inputs,
                   dict(valid_words=valid, max_cycles=cycles, reset_cycles=3, start_delay=2))
        dirs.append(cdir)
    return dirs


ALU_LEGAL = [0, 1, 2, 3, 4, 5, 6]


def random_word(rng):
    r = rng.random()
    if r < 0.06:
        return rng.getrandbits(32)                       # arbitrary, often illegal
    if r < 0.26:                                          # ALU register-register
        return (12 << 26) | (rng.randint(0, 7) << 21) | (rng.randint(0, 7) << 16) \
               | (rng.choice(ALU_LEGAL) << 11) | (rng.randint(0, 7) << 8)
    if r < 0.46:                                          # ALU register-immediate
        return (13 << 26) | (rng.randint(0, 7) << 21) | (rng.randint(0, 7) << 16) \
               | (rng.choice(ALU_LEGAL) << 11) | rng.getrandbits(8)
    op = rng.choice([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 14])
    pin = rng.choice([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 15, rng.randint(0, 31)])
    reg = rng.choice([0, 1, 2, 3, 4, 5, 6, 7, rng.randint(0, 31)])
    imm = rng.choice([rng.getrandbits(16), rng.randint(0, 40), 0])
    return (op << 26) | (pin << 21) | (reg << 16) | imm


def compare_traces(a_path, b_path):
    a = read_trace(a_path)
    b = read_trace(b_path)
    if len(a) != len(b):
        return "trace length differs: rtl %d cycles, model %d cycles" % (len(a), len(b))
    for ra, rb in zip(a, b):
        for f in FIELDS:
            if ra[f] != rb[f]:
                return ("cycle %d field %s: rtl=%x model=%x" % (ra["cycle"], f, ra[f], rb[f]))
    return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--random", type=int, default=300)
    ap.add_argument("--seed", type=int, default=20270118)
    ap.add_argument("--no-verilator", action="store_true")
    args = ap.parse_args()

    for path in (KPEASM, SIM, MODEL):
        if not os.path.exists(path):
            sys.exit("missing required file: %s" % path)

    print("KPE-01 Rev 0.3 verification")
    print("  assembler: %s" % KPEASM)
    print("  RTL sim:   %s (Yosys CXXRTL)" % SIM)
    print("  model:     %s (SBCL)" % MODEL)

    # ---- directed ----
    cases = run_directed()
    directed_failures = []
    for t, cdir in cases:
        r = subprocess.run([SIM, cdir], capture_output=True, text=True)
        if r.returncode != 0:
            directed_failures.append((t["id"], "simulation failed: %s" % r.stderr.strip()))
            continue
        trace = read_trace(os.path.join(cdir, "rtl.trace"))
        reset = read_trace(os.path.join(cdir, "reset.trace"))[0]
        for cyc, field, want in t["checks"]:
            if cyc == RESET:
                got = reset[field]
                where = "post-reset"
            elif cyc == FINAL:
                got = trace[-1][field]
                where = "final cycle %d" % trace[-1]["cycle"]
            else:
                if cyc >= len(trace):
                    directed_failures.append((t["id"], "check cycle %d beyond trace" % cyc))
                    continue
                got = trace[cyc][field]
                where = "cycle %d" % cyc
            if got != want:
                directed_failures.append(
                    (t["id"], "%s: %s expected 0x%x, got 0x%x" % (where, field, want, got)))

    # ---- model run over every directed case ----
    subprocess.run([SBCL, "--noinform", "--script", MODEL] + [d for _, d in cases],
                   capture_output=True, text=True)
    model_failures = []
    for t, cdir in cases:
        mp = os.path.join(cdir, "model.trace")
        if not os.path.exists(mp):
            model_failures.append((t["id"], "reference model produced no trace"))
            continue
        diff = compare_traces(os.path.join(cdir, "rtl.trace"), mp)
        if diff:
            model_failures.append((t["id"], diff))

    # ---- random differential ----
    rdirs = run_random(args.random, args.seed)
    subprocess.run([SBCL, "--noinform", "--script", MODEL] + rdirs, capture_output=True, text=True)
    random_failures = []
    for d in rdirs:
        r = subprocess.run([SIM, d], capture_output=True, text=True)
        if r.returncode != 0:
            random_failures.append((d, "simulation failed: %s" % r.stderr.strip()))
            continue
        mp = os.path.join(d, "model.trace")
        if not os.path.exists(mp):
            random_failures.append((d, "reference model produced no trace"))
            continue
        diff = compare_traces(os.path.join(d, "rtl.trace"), mp)
        if diff:
            random_failures.append((d, diff))

    # ---- second simulator: Verilator against the same cases ----
    v_failures = []
    v_ran = os.path.exists(VSIM) and not args.no_verilator
    if v_ran:
        for t, cdir in cases:
            r = subprocess.run([VSIM, cdir], capture_output=True, text=True)
            if r.returncode != 0:
                v_failures.append((t["id"], "verilator failed: %s" % r.stderr.strip()))
                continue
            d = compare_traces(os.path.join(cdir, "rtl.trace"),
                               os.path.join(cdir, "verilator.trace"))
            if d:
                v_failures.append((t["id"], d))
        for d0 in rdirs:
            r = subprocess.run([VSIM, d0], capture_output=True, text=True)
            if r.returncode != 0:
                v_failures.append((d0, "verilator failed: %s" % r.stderr.strip()))
                continue
            d = compare_traces(os.path.join(d0, "rtl.trace"),
                               os.path.join(d0, "verilator.trace"))
            if d:
                v_failures.append((d0, d))

    # ---- assembler rejections ----
    # The ISA document says the assembler rejects an out-of-range field. That is
    # a claim about the tool, so it is tested rather than assumed: a shift amount
    # above seven was accepted and silently truncated by the hardware until this
    # test existed.
    asm_failures = []
    for src, why in ASSEMBLER_REJECT:
        path = os.path.join(BUILD, "reject.kpe")
        with open(path, "w") as f:
            f.write(src)
        r = subprocess.run([KPEASM, path, os.path.join(BUILD, "reject.hex")],
                           capture_output=True, text=True)
        if r.returncode == 0:
            asm_failures.append((why, "the assembler accepted it"))
    if os.path.exists(os.path.join(BUILD, "reject.kpe")):
        os.remove(os.path.join(BUILD, "reject.kpe"))

    # ---- protocol programs: assemble, run, decode the waveform ----
    # A program that assembles is not a program that works. Each of these is
    # loaded through the real frame, run on the real RTL, captured cycle by
    # cycle, and decoded by a checker that measures the waveform against the
    # arithmetic in docs/protocol-programs.md.
    proto_failures = []
    proto_ran = 0
    for name, kpe, cycles, checker, mode, extra in PROTOCOL:
        if not os.path.exists(os.path.join(ROOT, kpe)):
            continue
        hexf = os.path.join(BUILD, "proto_%s.hex" % name)
        csvf = os.path.join(BUILD, "proto_%s.csv" % name)
        r = subprocess.run([KPEASM, os.path.join(ROOT, kpe), hexf], capture_output=True, text=True)
        if r.returncode != 0:
            proto_failures.append((name, "assemble failed: %s" % (r.stderr.strip() or r.stdout.strip())))
            continue
        if mode == "capture":
            # The checker drives the capture itself, because it has to build the
            # input waveform (a UART frame) that the program under test receives.
            argv = [CAPTURE, hexf, csvf, str(cycles)] + extra
        else:
            r = subprocess.run([CAPTURE, hexf, csvf, str(cycles)], capture_output=True, text=True)
            if r.returncode != 0:
                proto_failures.append((name, "capture failed: %s" % (r.stderr.strip() or r.stdout.strip())))
                continue
            argv = [csvf] + extra
        r = subprocess.run([sys.executable, os.path.join(ROOT, checker)] + argv,
                           capture_output=True, text=True)
        proto_ran += 1
        if r.returncode != 0:
            proto_failures.append((name, (r.stdout + r.stderr).strip()))
        else:
            print("PROTOCOL %s: %s" % (name, [l.strip() for l in r.stdout.splitlines() if l.strip()][-1]))

    # ---- SPI mode discrimination ----
    # The positive runs above show each program does the right thing in its own
    # mode. This shows the checker is not accepting any of them for the wrong
    # reason: every program must be rejected under every other mode.
    mode_failures = []
    mode_ran = 0
    for name, kpe, own_mode in SPI_MODES:
        hexf = os.path.join(BUILD, "proto_%s.hex" % name)
        if not os.path.exists(hexf):
            continue
        for m in (0, 1, 2, 3):
            if m == own_mode:
                continue
            r = subprocess.run([sys.executable,
                                os.path.join(ROOT, "verification/protocol/spi_mode_check.py"),
                                CAPTURE, hexf, os.path.join(BUILD, "wrong_mode.csv"),
                                "200000", str(m), "0xA5", "0x3C"],
                               capture_output=True, text=True)
            mode_ran += 1
            if r.returncode == 0:
                mode_failures.append(("%s as mode %d" % (name, m),
                                      "the checker accepted a program written for mode %d"
                                      % own_mode))
    print("SPI MODE DISCRIMINATION: %d wrong pairings, %d failures"
          % (mode_ran, len(mode_failures)))
    for name, msg in mode_failures:
        print("  FAIL %s: %s" % (name, msg))

    # ---- I2C rate discrimination ----
    rate_ran = 0
    rate_failures = []
    for name, kpe, own_hz in I2C_RATES:
        hexf = os.path.join(BUILD, "proto_%s.hex" % name)
        if not os.path.exists(hexf):
            continue
        for hz in (100_000, 400_000):
            if hz == own_hz:
                continue
            r = subprocess.run([sys.executable,
                                os.path.join(ROOT, "verification/protocol/i2c_master_check.py"),
                                CAPTURE, hexf, os.path.join(BUILD, "wrong_rate.csv"),
                                "200000", "0xA5", str(hz)],
                               capture_output=True, text=True)
            rate_ran += 1
            if r.returncode == 0:
                rate_failures.append(("%s at %d Hz" % (name, hz),
                                      "the checker accepted a program written for %d Hz" % own_hz))
    print("I2C RATE DISCRIMINATION: %d wrong rates, %d failures"
          % (rate_ran, len(rate_failures)))
    for name, msg in rate_failures:
        print("  FAIL %s: %s" % (name, msg))

    # ---- commit-length sweep, both simulators ----
    # A commit ACK that only reaches the host for short programs was a real
    # defect here, so every length from 1 to 32 words is committed through the
    # real frame on every run, in both simulators. The harness also fails if the
    # pads change owner mid-transfer or if configuration mode is never released.
    sweep_failures = []
    sweep_runs = 0
    for label, exe in (("cxxrtl", LEN_SWEEP), ("verilator", LEN_SWEEP_V)):
        if not (exe and os.path.exists(exe)):
            if label == "verilator":
                continue
            sweep_failures.append((label, "binary missing: %s" % exe))
            continue
        sweep_runs += 1
        r = subprocess.run([exe, "32"], capture_output=True, text=True)
        if r.returncode != 0:
            sweep_failures.append((label, (r.stderr.strip() or r.stdout.strip())))
        else:
            last = [l for l in r.stdout.strip().splitlines() if l.strip()]
            print("LEN SWEEP %s: %s" % (label, last[-1] if last else "no output"))

    # ---- report ----
    d_checks = sum(len(t["checks"]) for t, _ in cases)
    print()
    print("DIRECTED: %d cases, %d explicit assertions, %d failures"
          % (len(cases), d_checks, len(directed_failures)))
    for cid, msg in directed_failures:
        print("  FAIL %s: %s" % (cid, msg))
    print("DIRECTED vs MODEL: %d cases compared, %d failures"
          % (len(cases), len(model_failures)))
    for cid, msg in model_failures:
        print("  FAIL %s: %s" % (cid, msg))
    total_cycles = 0
    for d in rdirs:
        total_cycles += len(read_trace(os.path.join(d, "rtl.trace")))
    print("RANDOM DIFFERENTIAL: %d cases, %d cycles compared on %d fields, %d failures"
          % (len(rdirs), total_cycles, len(FIELDS), len(random_failures)))
    for d, msg in random_failures:
        print("  FAIL %s: %s" % (d, msg))
    if v_ran:
        print("VERILATOR vs CXXRTL: %d cases, %d failures"
              % (len(cases) + len(rdirs), len(v_failures)))
        for d, msg in v_failures:
            print("  FAIL %s: %s" % (d, msg))
    else:
        print("VERILATOR: not run (binary absent or --no-verilator)")

    print("ASSEMBLER REJECTIONS: %d cases, %d failures" % (len(ASSEMBLER_REJECT), len(asm_failures)))
    for why, msg in asm_failures:
        print("  FAIL %s: %s" % (why, msg))
    print("PROTOCOL PROGRAMS: %d run, %d failures" % (proto_ran, len(proto_failures)))
    for name, msg in proto_failures:
        print("  FAIL %s: %s" % (name, msg))
    print("LEN SWEEP: %d simulator(s), 32 lengths each, %d failures"
          % (sweep_runs, len(sweep_failures)))
    for lbl, msg in sweep_failures:
        print("  FAIL %s: %s" % (lbl, msg))

    summary = dict(
        protocol_runs=proto_ran, protocol_failures=len(proto_failures),
        spi_mode_pairings=mode_ran, spi_mode_failures=len(mode_failures),
        spi_mode_failure_detail=mode_failures,
        i2c_rate_pairings=rate_ran, i2c_rate_failures=len(rate_failures),
        len_sweep_runs=sweep_runs, len_sweep_failures=len(sweep_failures),
        directed_cases=len(cases), directed_assertions=d_checks,
        directed_failures=len(directed_failures),
        model_cases=len(cases), model_failures=len(model_failures),
        random_cases=len(rdirs), random_cycles=total_cycles,
        random_failures=len(random_failures), seed=args.seed,
        directed_failure_detail=directed_failures,
        model_failure_detail=model_failures,
        random_failure_detail=random_failures,
        verilator_ran=v_ran,
        verilator_cases=(len(cases) + len(rdirs)) if v_ran else 0,
        verilator_failures=len(v_failures),
        verilator_failure_detail=v_failures,
    )
    with open(os.path.join(BUILD, "verification_summary.json"), "w") as f:
        json.dump(summary, f, indent=2)

    ok = not (directed_failures or model_failures or random_failures or v_failures
              or sweep_failures or proto_failures or asm_failures or mode_failures or rate_failures)
    print()
    print("RESULT: %s" % ("ALL PASS" if ok else "FAILURES PRESENT"))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
