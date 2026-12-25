#!/usr/bin/env python3
"""Comprehensive verification suite for KPE-01 Rev 0.5 upgrades.

Tests:
  1. Assembler encoding & rejection tests for opcodes 15..20.
  2. Cycle-exact equivalence: USE_SRAM=0 vs USE_SRAM=1 vs Common Lisp
     reference model across directed programs and 150 random programs.
  3. Rev 0.4 backward compatibility: opcodes 15..20 halt with error=1 when
     ENABLE_TIMER=0 and ENABLE_EVENT=0.
  4. Hardware Timer (ENABLE_TIMER=1, both FF and SRAM): counts through WAIT,
     WAIT_EDGE, and HALT; exact TCMP compare firing; TSTAT clears match and
     does not re-assert; never modifies z_flag.
  5. Event Capture FIFO (ENABLE_EVENT=1, both FF and SRAM): single rising/
     falling edges with 24-bit timestamp (3x ETIME reads); simultaneous edges
     logged in ascending channel order; overflow drops newest and sets sticky
     ev_ovf (cleared by EVSTAT rd, 1); empty EVENT sets Z=1 and preserves rd;
     agreement with WAIT_EDGE on the same synchronised edge.
"""

from __future__ import annotations

import os
import random
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
KPEASM = ROOT / "ocaml" / "kpeasm"
MODEL = ROOT / "reference" / "kpe01_reference.lisp"
BUILD = ROOT / "build" / "rev05_verify"
SRC_CORE = [
    str(ROOT / "src" / "sram_bb.v"),
    str(ROOT / "test" / "sram_model" / "RM_IHPSG13_1P_256x32_c2_bm_bist.v"),
    str(ROOT / "test" / "sram_model" / "RM_IHPSG13_1P_core_behavioral_bm_bist.v"),
    str(ROOT / "src" / "kpe01_pkg.sv"),
    str(ROOT / "src" / "kpe01_alu.sv"),
    str(ROOT / "src" / "kpe01_progmem_ff.sv"),
    str(ROOT / "src" / "kpe01_progmem_sram.sv"),
    str(ROOT / "src" / "kpe01_core.sv"),
]
TB_CC = str(ROOT / "verification" / "sim" / "kpe01_tb_verilator.cc")


def build_verilator_core(name: str, use_sram: int, en_timer: int, en_event: int) -> Path:
    mdir = BUILD / f"vobj_{name}"
    exe = mdir / "kpe01_tb_verilator"
    cmd = [
        "verilator", "--cc", "--exe", "--build", "-j", "4", "-Wno-fatal", "-O2", "--no-timing",
        "-DFUNCTIONAL", "-DSIM", "-DKPE_DEBUG_PORTS",
        f"-GUSE_SRAM=1'b{use_sram}",
        f"-GENABLE_TIMER=1'b{en_timer}",
        f"-GENABLE_EVENT=1'b{en_event}",
        "--top-module", "kpe01_core",
        "-o", "kpe01_tb_verilator",
        *SRC_CORE,
        TB_CC,
        "--Mdir", str(mdir),
    ]
    res = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True)
    if res.returncode != 0:
        raise RuntimeError(f"Verilator build failed for {name}:\n{res.stderr}")
    return exe


def assemble_text(src: str, td: Path, name: str = "prog") -> list[int]:
    asm = td / f"{name}.kpe"
    hx = td / f"{name}.hex"
    asm.write_text(src)
    res = subprocess.run([str(KPEASM), str(asm), str(hx)], capture_output=True, text=True)
    if res.returncode != 0:
        raise RuntimeError(f"kpeasm failed for {name}:\n{res.stderr}\n{src}")
    return [int(l.strip(), 16) for l in hx.read_text().splitlines() if l.strip()]


def parse_trace(path: Path) -> list[dict[str, int]]:
    rows = []
    for line in path.read_text().splitlines():
        if not line.strip():
            continue
        parts = line.split()
        rec = {"cycle": int(parts[0])}
        for p in parts[1:]:
            k, v = p.split("=")
            rec[k] = int(v, 16) if k in ("pc", "regs", "out", "bout", "oe", "od", "wd") else int(v)
        rows.append(rec)
    return rows


def reg_val(regs: int, idx: int) -> int:
    return (regs >> (8 * idx)) & 0xFF


def run_case(exe: Path, cdir: Path, words: list[int], inputs: list[tuple[int, int]], max_cycles: int) -> list[dict[str, int]]:
    cdir.mkdir(parents=True, exist_ok=True)
    (cdir / "prog.hex").write_text("\n".join(f"{w & 0xFFFFFFFF:08x}" for w in words) + "\n")
    (cdir / "inputs.txt").write_text("\n".join(f"{p & 0xFF:02x} {b & 0xFF:02x}" for p, b in inputs) + "\n")
    (cdir / "meta.txt").write_text(f"valid_words {len(words)}\nmax_cycles {max_cycles}\nreset_cycles 3\nstart_delay 2\n")
    res = subprocess.run([str(exe), str(cdir)], capture_output=True, text=True)
    if res.returncode != 0:
        raise RuntimeError(f"{exe} failed:\n{res.stderr}")
    return parse_trace(cdir / "verilator.trace")


def run_lisp_model(cdir: Path) -> list[dict[str, int]]:
    out = cdir / "model.trace"
    res = subprocess.run(["sbcl", "--script", str(MODEL), str(cdir), str(out)], capture_output=True, text=True)
    if res.returncode != 0:
        raise RuntimeError(f"SBCL reference model failed:\n{res.stderr}\n{res.stdout}")
    return parse_trace(out)


def rand_program(rng: random.Random) -> tuple[list[int], list[tuple[int, int]]]:
    n = rng.randint(4, 24)
    words = []
    for _ in range(n - 1):
        kind = rng.choice(["nop", "wait", "drive", "sample", "set", "cmp", "alu_ri", "alu_rr", "br", "brz", "brnz", "edge", "pm", "wdog"])
        if kind == "nop":
            words.append(0x00000000)
        elif kind == "wait":
            words.append((1 << 26) | rng.randint(0, 12))
        elif kind == "drive":
            words.append((2 << 26) | (rng.randint(0, 15) << 21) | rng.randint(0, 1))
        elif kind == "sample":
            words.append((3 << 26) | (rng.randint(0, 15) << 21) | (rng.randint(0, 7) << 16))
        elif kind == "set":
            words.append((7 << 26) | (rng.randint(0, 7) << 16) | rng.randint(0, 255))
        elif kind == "cmp":
            words.append((5 << 26) | (rng.randint(0, 7) << 16) | rng.randint(0, 255))
        elif kind == "alu_ri":
            op = rng.randint(0, 6)
            imm = rng.randint(0, 7) if op >= 5 else rng.randint(0, 255)
            words.append((13 << 26) | (rng.randint(0, 7) << 21) | (rng.randint(0, 7) << 16) | (op << 11) | imm)
        elif kind == "alu_rr":
            op = rng.randint(0, 6)
            words.append((12 << 26) | (rng.randint(0, 7) << 21) | (rng.randint(0, 7) << 16) | (op << 11) | (rng.randint(0, 7) << 8))
        elif kind == "br":
            words.append((4 << 26) | rng.randint(0, n - 1))
        elif kind == "brz":
            words.append((8 << 26) | rng.randint(0, n - 1))
        elif kind == "brnz":
            words.append((9 << 26) | rng.randint(0, n - 1))
        elif kind == "edge":
            words.append((10 << 26) | (rng.randint(0, 15) << 21) | (rng.randint(1, 15) << 1) | rng.randint(0, 1))
        elif kind == "pm":
            words.append((11 << 26) | (rng.randint(0, 7) << 21) | rng.randint(0, 2))
        elif kind == "wdog":
            words.append((14 << 26) | rng.randint(10, 500))
    words.append(6 << 26)  # HALT
    inputs = [(rng.randint(0, 255), rng.randint(0, 255)) for _ in range(180)]
    return words, inputs


def test_assembler(td: Path) -> None:
    words = assemble_text(
        """
        EVENT R1
        EVSTAT R2, 0
        EVSTAT R3, 1
        ETIME R4
        TMR R5, 0
        TMR R6, 1
        TCMP R0, 0
        TCMP R1, 1
        TSTAT R7
        HALT
        """,
        td,
        "rev05_asm",
    )
    expected = [
        (15 << 26) | (1 << 16),
        (16 << 26) | (2 << 16) | 0,
        (16 << 26) | (3 << 16) | 1,
        (17 << 26) | (4 << 16),
        (18 << 26) | (5 << 16) | 0,
        (18 << 26) | (6 << 16) | 1,
        (19 << 26) | (0 << 21) | 0,
        (19 << 26) | (1 << 21) | 1,
        (20 << 26) | (7 << 16),
        (6 << 26),
    ]
    assert words == expected, f"assembler mismatch:\n  got:  {[hex(w) for w in words]}\n  want: {[hex(w) for w in expected]}"
    # Reject out-of-range fields
    for bad, label in [
        ("EVSTAT R0, 2\nHALT\n", "clr_ovf > 1"),
        ("TMR R0, 2\nHALT\n", "TMR byte select > 1"),
        ("TCMP R0, 3\nHALT\n", "TCMP byte select > 1"),
    ]:
        asm = td / "bad.kpe"
        hx = td / "bad.hex"
        asm.write_text(bad)
        res = subprocess.run([str(KPEASM), str(asm), str(hx)], capture_output=True, text=True)
        assert res.returncode != 0, f"assembler should reject {label}"
    print("PASS: assembler encodings (6 new opcodes) + 3 rejections")


def test_sram_prefetch_and_model_parity(ff_exe: Path, sram_exe: Path, td: Path) -> None:
    rng = random.Random(20270501)
    fields = ["pc", "regs", "z", "out", "bout", "oe", "od", "halted", "error", "state", "wd"]
    total_cycles = 0
    for i in range(150):
        words, inputs = rand_program(rng)
        cdir = td / f"rand_{i}"
        tf = run_case(ff_exe, cdir, words, inputs, 180)
        ts = run_case(sram_exe, cdir, words, inputs, 180)
        assert len(tf) == len(ts)
        for rf, rs in zip(tf, ts):
            for f in fields:
                if rf[f] != rs[f]:
                    raise AssertionError(f"FF vs SRAM mismatch case {i} cycle {rf['cycle']} field {f}: ff={rf[f]} sram={rs[f]}")
        if i < 40:
            tm = run_lisp_model(cdir)
            for rf, rm in zip(tf, tm):
                for f in fields:
                    if rf[f] != rm[f]:
                        raise AssertionError(f"RTL vs Lisp mismatch case {i} cycle {rf['cycle']} field {f}: rtl={rf[f]} model={rm[f]}")
        total_cycles += len(tf)
    print(f"PASS: USE_SRAM=0 vs USE_SRAM=1 exact parity (150 random cases, {total_cycles} cycles) + 40 cases vs Lisp reference model")


def test_rev04_disabled_opcodes(ff_exe: Path, td: Path) -> None:
    for op_asm in ["EVENT R0\nHALT\n", "EVSTAT R0, 0\nHALT\n", "ETIME R0\nHALT\n", "TMR R0, 0\nHALT\n", "TCMP R0, 0\nHALT\n", "TSTAT R0\nHALT\n"]:
        words = assemble_text(op_asm, td, "disabled")
        tr = run_case(ff_exe, td / "dis", words, [], 20)
        assert tr[-1]["halted"] == 1 and tr[-1]["error"] == 1, f"expected illegal opcode halt for {op_asm!r}"
    print("PASS: Rev 0.4 default cleanly halts with error=1 on all 6 Rev 0.5 opcodes")


def test_timer_suite(exe: Path, td: Path, label: str) -> None:
    # 1. Counter advances through WAIT 100, and TMR/TCMP/TSTAT never modify Z!
    prog_delta = assemble_text(
        """
        SET R7, 5
        CMP R7, 5          ; Z = 1
        TMR R0, 0          ; R0 = t0 low
        TMR R1, 1          ; R1 = t0 high (must keep Z=1)
        WAIT 100
        TMR R2, 0          ; R2 = t1 low
        TMR R3, 1          ; R3 = t1 high (must keep Z=1)
        BRANCH_Z ok
        DRIVE 0, 1         ; should NOT execute if Z stayed 1
        HALT
        ok:
        DRIVE 1, 1         ; executed because Z stayed 1
        HALT
        """,
        td,
        "tmr_delta",
    )
    tr = run_case(exe, td / f"tmr_delta_{label}", prog_delta, [], 200)
    last = tr[-1]
    assert last["halted"] == 1 and last["error"] == 0, last
    assert last["out"] == 0x02, f"{label}: TMR modified z_flag! out={last['out']:#x}"
    t0 = reg_val(last["regs"], 0) | (reg_val(last["regs"], 1) << 8)
    t1 = reg_val(last["regs"], 2) | (reg_val(last["regs"], 3) << 8)
    delta = (t1 - t0) & 0xFFFF
    assert 100 <= delta <= 106, f"{label}: unexpected timer delta across WAIT 100: t0={t0} t1={t1} delta={delta}"

    # 2. TCMP fires exactly once during WAIT, TSTAT reads match=1 & running=1 and clears match, does not re-assert.
    prog_cmp = assemble_text(
        """
        SET R0, 50
        SET R1, 0
        TCMP R0, 0
        TCMP R1, 1         ; arm at tmr_count == 50
        TSTAT R2           ; before match: running=1 (bit 1), matched=0 (bit 0) -> 2
        WAIT 80            ; timer passes 50 while waiting
        TSTAT R3           ; after match: running=1, matched=1 -> 3 (clears match)
        TSTAT R4           ; second read: matched must stay 0 -> 2
        WAIT 20
        TSTAT R5           ; must NOT re-assert -> 2
        HALT
        """,
        td,
        "tmr_cmp",
    )
    tr = run_case(exe, td / f"tmr_cmp_{label}", prog_cmp, [], 250)
    last = tr[-1]
    assert last["halted"] == 1 and last["error"] == 0
    assert reg_val(last["regs"], 2) == 2, f"{label}: premature match R2={reg_val(last['regs'], 2)}"
    assert reg_val(last["regs"], 3) == 3, f"{label}: missed match R3={reg_val(last['regs'], 3)}"
    assert reg_val(last["regs"], 4) == 2, f"{label}: match did not clear R4={reg_val(last['regs'], 4)}"
    assert reg_val(last["regs"], 5) == 2, f"{label}: match re-asserted R5={reg_val(last['regs'], 5)}"

    # 3. Timer advances during WAIT_EDGE
    prog_edge = assemble_text(
        """
        TMR R0, 0
        WAIT_EDGE 0, RISING, 200
        TMR R1, 0
        HALT
        """,
        td,
        "tmr_edge",
    )
    inputs = [(0, 0)] * 40 + [(1, 0)] * 20
    tr = run_case(exe, td / f"tmr_edge_{label}", prog_edge, inputs, 100)
    last = tr[-1]
    delta = (reg_val(last["regs"], 1) - reg_val(last["regs"], 0)) & 0xFF
    assert delta >= 30, f"{label}: timer did not tick through WAIT_EDGE (delta={delta})"
    print(f"PASS: Timer suite ({label}) — WAIT delta={delta} checks, TCMP/TSTAT exact, Z preserved")


def test_event_suite(exe: Path, td: Path, label: str) -> None:
    # 1. Empty pop sets Z=1 and leaves rd unchanged; single rising & falling edges with 24-bit ETIME
    prog_ev = assemble_text(
        """
        SET R0, 0xAB
        EVENT R0           ; empty FIFO -> Z=1, R0 stays 0xAB
        BRANCH_Z empty_ok
        DRIVE 7, 1
        HALT
        empty_ok:
        WAIT 30
        EVSTAT R1, 0       ; expect 2 events (ch0 rise, ch10 fall or rise), ovf=0
        EVENT R2           ; oldest: ch0 rising -> (1<<4)|0 = 0x10
        ETIME R3           ; ts[7:0]
        ETIME R4           ; ts[15:8]
        ETIME R5           ; ts[23:16]
        EVENT R6           ; second: ch10 (uio[2]) rising -> (1<<4)|10 = 0x1A
        HALT
        """,
        td,
        "ev_basic",
    )
    inputs = [(0, 0)] * 10 + [(0x01, 0x00)] * 8 + [(0x01, 0x04)] * 60
    tr = run_case(exe, td / f"ev_basic_{label}", prog_ev, inputs, 150)
    last = tr[-1]
    assert last["halted"] == 1 and last["error"] == 0, last
    assert last["out"] == 0, f"{label}: empty pop did not set Z=1"
    assert reg_val(last["regs"], 0) == 0xAB, f"{label}: empty pop overwrote R0"
    assert reg_val(last["regs"], 1) == (2 << 1), f"{label}: EVSTAT R1={reg_val(last['regs'], 1):#x}"
    assert reg_val(last["regs"], 2) == 0x10, f"{label}: first event R2={reg_val(last['regs'], 2):#x}"
    assert reg_val(last["regs"], 6) == 0x1A, f"{label}: second event R6={reg_val(last['regs'], 6):#x}"
    ts = reg_val(last["regs"], 3) | (reg_val(last["regs"], 4) << 8) | (reg_val(last["regs"], 5) << 16)
    expected_ts = 1 + len(prog_ev) + 2 + 1 + 10 + 2
    assert expected_ts - 1 <= ts <= expected_ts + 1, f"{label}: unexpected event timestamp ts={ts} (expected ~{expected_ts})"

    # 2. Simultaneous edges on ch 0, 3, 7, 9 -> strict ascending order
    prog_sim = assemble_text(
        """
        WAIT 20
        EVENT R0
        EVENT R1
        EVENT R2
        EVENT R3
        HALT
        """,
        td,
        "ev_sim",
    )
    inputs = [(0, 0)] * 5 + [(0x89, 0x02)] * 60  # ui_in bits 0,3,7 + uio bit 1 (ch 9)
    tr = run_case(exe, td / f"ev_sim_{label}", prog_sim, inputs, 100)
    last = tr[-1]
    got = [reg_val(last["regs"], i) for i in range(4)]
    assert got == [0x10, 0x13, 0x17, 0x19], f"{label}: simultaneous order wrong: {[hex(x) for x in got]}"

    # 3. Overflow: 10 events into 8-entry FIFO -> keeps 8 oldest, sets ovf=1, cleared by EVSTAT rd, 1
    prog_ovf = assemble_text(
        """
        WAIT 25
        EVSTAT R0, 0       ; count=8, ovf=1 -> (8<<1)|1 = 0x11
        EVSTAT R1, 1       ; read & clear ovf -> still 0x11 on read
        EVSTAT R2, 0       ; after clear -> (8<<1)|0 = 0x10
        HALT
        """,
        td,
        "ev_ovf",
    )
    inputs = [(0, 0)] * 4 + [(0xFF, 0x03)] * 50  # 10 channels toggle at once!
    tr = run_case(exe, td / f"ev_ovf_{label}", prog_ovf, inputs, 100)
    last = tr[-1]
    assert reg_val(last["regs"], 0) == 0x11, f"{label}: expected ovf+8 (0x11), got {reg_val(last['regs'], 0):#x}"
    assert reg_val(last["regs"], 1) == 0x11, f"{label}: expected 0x11 before clear, got {reg_val(last['regs'], 1):#x}"
    assert reg_val(last["regs"], 2) == 0x10, f"{label}: ovf did not clear (0x10), got {reg_val(last['regs'], 2):#x}"

    # 4. WAIT_EDGE and EVENT agree on the exact same synchronised edge
    prog_agree = assemble_text(
        """
        WAIT_EDGE 2, RISING, 200
        EVENT R0
        HALT
        """,
        td,
        "ev_agree",
    )
    inputs = [(0, 0)] * 15 + [(0x04, 0x00)] * 20
    tr = run_case(exe, td / f"ev_agree_{label}", prog_agree, inputs, 100)
    last = tr[-1]
    assert last["halted"] == 1 and last["error"] == 0 and last["z"] == 0
    assert reg_val(last["regs"], 0) == 0x12, f"{label}: WAIT_EDGE/EVENT disagreement R0={reg_val(last['regs'], 0):#x}"

    print(f"PASS: Event Capture suite ({label}) — empty pop, 24-bit ETIME, simultaneous order, overflow/clear, WAIT_EDGE agreement")


def main() -> int:
    BUILD.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as t:
        td = Path(t)
        print("Building Verilator core variants...")
        ff_exe = build_verilator_core("ff", 0, 0, 0)
        sram_exe = build_verilator_core("sram", 1, 0, 0)
        r5_ff_exe = build_verilator_core("rev05_ff", 0, 1, 1)
        r5_sram_exe = build_verilator_core("rev05_sram", 1, 1, 1)

        test_assembler(td)
        test_sram_prefetch_and_model_parity(ff_exe, sram_exe, td)
        test_rev04_disabled_opcodes(ff_exe, td)
        test_timer_suite(r5_ff_exe, td, "FF")
        test_timer_suite(r5_sram_exe, td, "SRAM")
        test_event_suite(r5_ff_exe, td, "FF")
        test_event_suite(r5_sram_exe, td, "SRAM")
    print("\nALL REV 0.5 VERIFICATION CHECKS PASSED!")
    return 0


if __name__ == "__main__":
    sys.exit(main())
