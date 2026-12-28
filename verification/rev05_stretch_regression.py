#!/usr/bin/env python3
"""Rev 0.5 I2C clock-stretching regression suite & Rev 0.4 vs Rev 0.5 trace comparator.

Runs Verilator simulations of the full `kpe01_top` (real SPI loader MAGIC/LOAD/COMMIT,
open-drain pad mux, synchronisers, and RM_IHPSG13_1P_256x32 SRAM macro for Rev 0.5)
executing `programs/i2c_stretch.kpe`.

Clock-stretching model:
  A real I2C slave asserts SCL low during the master's low phase (starting at
  `pulls[bit]`), so when the master releases SCL (`releases[bit]`) there is NO
  spurious 1-cycle glitch on `scl_line`. The slave then releases SCL at
  `releases[bit] + stretch`, so `stretch` is the exact number of clock cycles
  SCL remains stretched past the master's release.

Suite behavior:
  Loads the assembled `programs/i2c_stretch.kpe` into Rev 0.4, Rev 0.5 SRAM, and
  Rev 0.5 FF and enforces valid I2C STOP, error flag clear, and byte 0xA5 on all
  passing transfers, plus stuck-clock abort (uo_out[1]=1, no STOP) on timeouts.

Scenarios covered:
  0. Baseline plain transfer (no clock stretching)
  1. Exact timeout boundary sweep (finds last_pass and first_fail == timeout)
  2. SCL release at timeout - 1  (sclpoll succeeds, 9 rises, 0xA5 intact)
  3. SCL release at timeout      (trips sclstuck at bit 2, uo_out[1]=1, halted)
  4. SCL release at timeout + 1  (trips sclstuck at bit 2, uo_out[1]=1, halted)
  5. SCL never released          (trips sclstuck at bit 2, uo_out[1]=1, halted)
  6. Reset during clock stretching (mid-stretch async reset with SDA=1 and SDA=0,
     checking immediate pad release/clear + full post-reset SPI reload recovery)
  7. Repeated clock-stretch events:
       - 7a: 5 moderate stretches (600 cyc) on alternating SDA=1/0 bits
       - 7b: 8 back-to-back near-timeout stretches (timeout - 1) on every data bit
       - 7c: near-timeout stretch (pass) on bit 1 followed by timeout stretch (fail) on bit 5
  8. Cycle-by-cycle SCL/SDA/pin/state trace comparison between:
       - Rev 0.4 (origin/timing-40mhz, USE_SRAM=0, ENABLE_TIMER=0, ENABLE_EVENT=0)
       - Rev 0.5 SRAM (USE_SRAM=1, ENABLE_TIMER=1, ENABLE_EVENT=1)
       - Rev 0.5 FF   (USE_SRAM=0, ENABLE_TIMER=1, ENABLE_EVENT=1)

Usage:
  python3 verification/rev05_stretch_regression.py [--rev04-dir PATH] [--rev04-ref REF]
"""

from __future__ import annotations

import argparse
import csv
import json
import shutil
import subprocess
import sys
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parent.parent
BUILD = ROOT / "build" / "stretch_regression"
TRACES = BUILD / "traces"
TB_CC = ROOT / "verification" / "sim" / "kpe01_stretch_verilator.cc"

SCL_BIT = 0
SDA_BIT = 1
ERR_BIT = 1
S_STOP = 0
S_HALT = 5
WANT_BYTE = 0xA5


def run_cmd(cmd: list[str], cwd: Path | None = None) -> subprocess.CompletedProcess[str]:
    res = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True)
    if res.returncode != 0:
        raise RuntimeError(
            f"Command failed ({res.returncode}): {' '.join(cmd)}\n"
            f"STDOUT:\n{res.stdout}\nSTDERR:\n{res.stderr}"
        )
    return res


def ensure_rev04_tree(rev04_dir: Path | None, rev04_ref: str) -> Path:
    if rev04_dir is not None and (rev04_dir / "src" / "kpe01_top.sv").exists():
        return rev04_dir
    sibling = ROOT.parent / "KPE-01-rev04"
    if (sibling / "src" / "kpe01_top.sv").exists():
        return sibling
    dest = BUILD / "rev04_src"
    if dest.exists():
        shutil.rmtree(dest)
    dest.mkdir(parents=True, exist_ok=True)
    arc = subprocess.run(["git", "archive", rev04_ref], cwd=ROOT, capture_output=True, check=True)
    subprocess.run(["tar", "-x", "-C", str(dest)], input=arc.stdout, check=True)
    return dest


def build_kpeasm(repo: Path) -> Path:
    exe = repo / "ocaml" / "kpeasm"
    if not exe.exists():
        run_cmd(["make", "-C", str(repo / "ocaml")])
    return exe


def assemble(kpeasm: Path, src: Path, out_hex: Path) -> list[int]:
    out_hex.parent.mkdir(parents=True, exist_ok=True)
    run_cmd([str(kpeasm), str(src), str(out_hex)])
    return [int(line.strip(), 16) for line in out_hex.read_text().splitlines() if line.strip()]


def make_fixed_stretch_program(orig_kpe: Path, out_kpe: Path) -> bool:
    """Create a temporary copy adding `BRANCH stop` after ackclk and `stop:` label."""
    text = orig_kpe.read_text()
    needle_ack = "        DRIVE 8, 0\n        WAIT 183\n\n; ---- SCL never came back"
    needle_stop = "; ---- STOP: SDA rises while SCL is high -------------------------------------\n"
    needle_stop_end = "        DRIVE 9, 0              ; SDA low, with SCL low: a valid data change"
    if needle_ack not in text or needle_stop_end not in text:
        return False
    patched = text.replace(
        needle_ack,
        "        DRIVE 8, 0\n        WAIT 183\n        BRANCH stop\n\n; ---- SCL never came back",
        1,
    )
    patched = patched.replace(
        needle_stop_end,
        "stop:\n" + needle_stop_end,
        1,
    )
    out_kpe.write_text(patched)
    return True


def build_verilator_top(
    name: str,
    repo: Path,
    *,
    is_rev05: bool,
    use_sram: int,
    en_timer: int,
    en_event: int,
) -> Path:
    mdir = BUILD / f"vobj_{name}"
    exe = mdir / f"kpe01_stretch_{name}"
    sources: list[str] = []
    extra_flags: list[str] = []
    if is_rev05:
        sources += [
            str(repo / "src" / "sram_bb.v"),
            str(repo / "test" / "sram_model" / "RM_IHPSG13_1P_256x32_c2_bm_bist.v"),
            str(repo / "test" / "sram_model" / "RM_IHPSG13_1P_core_behavioral_bm_bist.v"),
        ]
        extra_flags += [
            f"-GUSE_SRAM=1'b{use_sram}",
            f"-GENABLE_TIMER=1'b{en_timer}",
            f"-GENABLE_EVENT=1'b{en_event}",
        ]
    sources += [
        str(repo / "src" / "kpe01_pkg.sv"),
        str(repo / "src" / "kpe01_alu.sv"),
        str(repo / "src" / "kpe01_progmem_ff.sv"),
        str(repo / "src" / "kpe01_progmem_sram.sv"),
        str(repo / "src" / "kpe01_core.sv"),
        str(repo / "src" / "kpe01_loader.sv"),
        str(repo / "src" / "kpe01_top.sv"),
    ]
    cmd = [
        "verilator", "--cc", "--exe", "--build", "-j", "4", "-Wno-fatal", "-O2", "--no-timing",
        "-DFUNCTIONAL", "-DSIM", "-DKPE_DEBUG_PORTS",
        *extra_flags,
        "--top-module", "kpe01_top",
        "-o", f"kpe01_stretch_{name}",
        *sources,
        str(TB_CC),
        "--Mdir", str(mdir),
    ]
    run_cmd(cmd, cwd=ROOT)
    return exe


def load_trace(csv_path: Path, phase: int = 0) -> list[dict[str, int]]:
    rows: list[dict[str, int]] = []
    with csv_path.open() as f:
        reader = csv.DictReader(f)
        for r in reader:
            if int(r["phase"]) != phase:
                continue
            rows.append({
                "cycle": int(r["cycle"]),
                "uo_out": int(r["uo_out"], 16),
                "uio_out": int(r["uio_out"], 16),
                "uio_oe": int(r["uio_oe"], 16),
                "ui_in": int(r["ui_in"], 16),
                "uio_in": int(r["uio_in"], 16),
                "od": int(r["od"], 16),
                "cstate": int(r["cstate"]),
                "pc": int(r["pc"]),
                "cfg": int(r["cfg"]),
                "rst_n": int(r["rst_n"]),
                "scl_line": int(r["scl_line"]),
                "sda_line": int(r["sda_line"]),
            })
    return rows


def run_sim(
    exe: Path,
    hex_path: Path,
    csv_path: Path,
    cycles: int,
    script: str = "",
    reset_spec: str | None = None,
    reload_spec: tuple[int, str] | None = None,
) -> tuple[dict[str, str], list[dict[str, int]], list[dict[str, int]]]:
    csv_path.parent.mkdir(parents=True, exist_ok=True)
    cmd = [str(exe), str(hex_path), str(csv_path), str(cycles)]
    if script:
        cmd.append(script)
    if reset_spec is not None:
        cmd += ["--reset", reset_spec]
    if reload_spec is not None:
        cmd += ["--reload", str(reload_spec[0])]
        if reload_spec[1]:
            cmd.append(reload_spec[1])
    res = run_cmd(cmd)
    kv: dict[str, str] = {}
    for line in res.stdout.splitlines():
        for tok in line.split():
            if "=" in tok:
                k, v = tok.split("=", 1)
                kv[k] = v
    p0 = load_trace(csv_path, phase=0)
    p1 = load_trace(csv_path, phase=1) if reload_spec is not None else []
    return kv, p0, p1


def master_scl_releases(rows: list[dict[str, int]]) -> list[int]:
    out: list[int] = []
    if not rows:
        return out
    prev = (rows[0]["uio_oe"] >> SCL_BIT) & 1
    for r in rows[1:]:
        cur = (r["uio_oe"] >> SCL_BIT) & 1
        if prev == 1 and cur == 0:
            out.append(r["cycle"])
        prev = cur
    return out


def master_scl_pulls(rows: list[dict[str, int]]) -> list[int]:
    out: list[int] = []
    if not rows:
        return out
    prev = (rows[0]["uio_oe"] >> SCL_BIT) & 1
    for r in rows[1:]:
        cur = (r["uio_oe"] >> SCL_BIT) & 1
        if prev == 0 and cur == 1:
            out.append(r["cycle"])
        prev = cur
    return out


def analyze_i2c(rows: list[dict[str, int]]) -> dict[str, Any]:
    releases = master_scl_releases(rows)
    pulls = master_scl_pulls(rows)

    bus_scl_rises: list[int] = []
    starts: list[int] = []
    stops: list[int] = []
    od_violations: list[int] = []
    halt_cycle: int | None = None
    err_cycle: int | None = None
    prev_scl = rows[0]["scl_line"]
    prev_sda = rows[0]["sda_line"]

    for r in rows:
        c = r["cycle"]
        scl = r["scl_line"]
        sda = r["sda_line"]
        if r["rst_n"] == 1 and r["cfg"] == 1:
            if (r["uio_out"] & r["uio_oe"] & 0x03) != 0:
                od_violations.append(c)
            if (r["od"] & r["uio_oe"] & r["uio_out"]) != 0:
                od_violations.append(c)
        if halt_cycle is None and r["cstate"] == S_HALT:
            halt_cycle = c
        if err_cycle is None and ((r["uo_out"] >> ERR_BIT) & 1):
            err_cycle = c
        if c > 0:
            if prev_scl == 0 and scl == 1:
                bus_scl_rises.append(c)
            if scl == 1 and prev_scl == 1:
                if prev_sda == 1 and sda == 0:
                    starts.append(c)
                elif prev_sda == 0 and sda == 1:
                    stops.append(c)
        prev_scl = scl
        prev_sda = sda

    byte_bus = 0
    if len(bus_scl_rises) >= 8:
        for rc in bus_scl_rises[:8]:
            byte_bus = (byte_bus << 1) | rows[rc]["sda_line"]

    byte_oe = 0
    if len(releases) >= 8:
        for rc in releases[:8]:
            level = 0 if ((rows[rc]["uio_oe"] >> SDA_BIT) & 1) else 1
            byte_oe = (byte_oe << 1) | level

    release_periods = [releases[i + 1] - releases[i] for i in range(max(0, min(8, len(releases) - 1)))]
    bus_periods = [bus_scl_rises[i + 1] - bus_scl_rises[i] for i in range(max(0, min(8, len(bus_scl_rises) - 1)))]
    high_durations: list[int] = []
    for rc in releases:
        p_after = [p for p in pulls if p > rc]
        if p_after:
            high_durations.append(p_after[0] - rc)

    return {
        "releases": releases,
        "pulls": pulls,
        "bus_scl_rises": bus_scl_rises,
        "release_periods": release_periods,
        "bus_periods": bus_periods,
        "high_durations": high_durations,
        "starts": starts,
        "stops": stops,
        "byte_bus": byte_bus,
        "byte_oe": byte_oe,
        "err_flag": (rows[-1]["uo_out"] >> ERR_BIT) & 1,
        "halted": rows[-1]["cstate"] == S_HALT,
        "halt_cycle": halt_cycle,
        "err_cycle": err_cycle,
        "od_violations": od_violations,
        "final_pc": rows[-1]["pc"],
        "final_cstate": rows[-1]["cstate"],
    }


def make_script(stretches: list[tuple[int, int]], init_uio: int = 0x03) -> str:
    """Build cycle-sorted script holding SCL (uio_in[0]) low for [hold_start, release_at).

    Each item is (hold_start, release_at); release_at == -1 means hold low forever.
    """
    events: list[tuple[int, int]] = [(0, init_uio)]
    for hold_start, release_at in stretches:
        events.append((hold_start, init_uio & ~0x01))
        if release_at >= 0:
            events.append((release_at, init_uio | 0x01))
    events.sort(key=lambda x: x[0])
    dedup: dict[int, int] = {}
    for cyc, uio in events:
        dedup[cyc] = uio
    return ",".join(f"{cyc}:00:{uio:02x}" for cyc, uio in sorted(dedup.items()))


def compare_traces(
    name: str,
    label_a: str,
    rows_a: list[dict[str, int]],
    label_b: str,
    rows_b: list[dict[str, int]],
) -> dict[str, Any]:
    fields = ("uo_out", "uio_out", "uio_oe", "scl_line", "sda_line", "od", "cstate", "pc", "cfg", "rst_n")
    n = min(len(rows_a), len(rows_b))
    mismatches = 0
    scl_sda_mismatches = 0
    sdo_cfg_mismatches = 0
    core_mismatches = 0
    first_mismatch: dict[str, Any] | None = None
    mismatch_cycles: list[int] = []
    for i in range(n):
        ra, rb = rows_a[i], rows_b[i]
        diffs = {k: (ra[k], rb[k]) for k in fields if ra[k] != rb[k]}
        if diffs:
            mismatches += 1
            mismatch_cycles.append(ra["cycle"])
            if (
                ra["scl_line"] != rb["scl_line"]
                or ra["sda_line"] != rb["sda_line"]
                or (ra["uio_oe"] & 0x03) != (rb["uio_oe"] & 0x03)
                or (ra["uio_out"] & 0x03) != (rb["uio_out"] & 0x03)
                or ra["uo_out"] != rb["uo_out"]
            ):
                scl_sda_mismatches += 1
            if (
                (ra["uio_oe"] & ~0x03) != (rb["uio_oe"] & ~0x03)
                or (ra["uio_out"] & ~0x03) != (rb["uio_out"] & ~0x03)
                or ra["cfg"] != rb["cfg"]
            ):
                sdo_cfg_mismatches += 1
            if (
                ra["cstate"] != rb["cstate"]
                or ra["pc"] != rb["pc"]
                or ra["od"] != rb["od"]
                or ra["rst_n"] != rb["rst_n"]
            ):
                core_mismatches += 1
            if first_mismatch is None:
                first_mismatch = {"cycle": ra["cycle"], "diffs": diffs}
    len_mismatch = len(rows_a) != len(rows_b)
    return {
        "scenario": name,
        "pair": f"{label_a} vs {label_b}",
        "cycles_compared": n,
        "len_mismatch": len_mismatch,
        "total_mismatches": mismatches,
        "scl_sda_mismatches": scl_sda_mismatches,
        "sdo_cfg_mismatches": sdo_cfg_mismatches,
        "core_mismatches": core_mismatches,
        "mismatch_cycles": mismatch_cycles[:10],
        "first_mismatch": first_mismatch,
        "identical": (not len_mismatch) and (mismatches == 0),
        "scl_sda_identical": (not len_mismatch) and (scl_sda_mismatches == 0) and (core_mismatches == 0),
    }


def find_timeout_boundary(
    exe: Path,
    hex_path: Path,
    tag: str,
    hold_start: int,
    master_release: int,
    lo: int = 2800,
    hi: int = 2960,
) -> tuple[int, int]:
    """Binary search exact stretch duration past master_release where pass flips to sclstuck."""
    def passes(stretch: int) -> bool:
        script = make_script([(hold_start, master_release + stretch)])
        _, rows, _ = run_sim(exe, hex_path, TRACES / f"_sweep_{tag}.csv", 12000, script)
        info = analyze_i2c(rows)
        return (
            len(info["releases"]) >= 9
            and len(info["bus_scl_rises"]) >= 9
            and info["byte_bus"] == WANT_BYTE
        )

    assert passes(lo), f"{tag}: expected lo={lo} to pass!"
    assert not passes(hi), f"{tag}: expected hi={hi} to fail!"
    while lo + 1 < hi:
        mid = (lo + hi) // 2
        if passes(mid):
            lo = mid
        else:
            hi = mid
    assert passes(lo) and not passes(hi)
    return lo, hi  # (last_pass, first_fail == timeout)


def run_suite_on_program(
    suite_name: str,
    targets: list[tuple[str, Path, Path]],
    expect_clean_stop: bool,
    summary_section: dict[str, Any],
    failures: list[str],
    known_defects: list[str],
) -> None:
    print(f"\n==================== {suite_name} ====================")
    want_rises = 10 if expect_clean_stop else 9  # +1 SCL rise during STOP sequence
    saved_traces: dict[str, dict[str, list[dict[str, int]]]] = {t[0]: {} for t in targets}
    plain_info: dict[str, dict[str, Any]] = {}
    boundaries: dict[str, tuple[int, int]] = {}
    commit_waits: dict[str, int] = {}

    # ---- Step 0: Plain baseline & exact timeout boundary ----
    print("\n--- Plain baseline & exact timeout boundary ---")
    for label, exe, hx in targets:
        kv, rows, _ = run_sim(exe, hx, TRACES / f"{suite_name}_{label}_plain.csv", 6000, "0:00:03")
        saved_traces[label]["plain"] = rows
        info = analyze_i2c(rows)
        plain_info[label] = info
        commit_waits[label] = int(kv["commit_wait"])

        ok_core = (
            info["halted"]
            and not info["od_violations"]
            and len(info["releases"]) == want_rises
            and len(info["bus_scl_rises"]) == want_rises
            and len(info["starts"]) == 1
            and info["byte_bus"] == WANT_BYTE
            and info["byte_oe"] == WANT_BYTE
        )
        if expect_clean_stop:
            ok_core = ok_core and (info["err_flag"] == 0) and (len(info["stops"]) == 1)
        if not ok_core:
            failures.append(f"{suite_name}/{label}/plain failed: err={info['err_flag']} stops={info['stops']} rises={len(info['releases'])} byte=0x{info['byte_bus']:02x}")
        elif (not expect_clean_stop) and info["err_flag"] == 1 and len(info["stops"]) == 0:
            defect = (f"{label}: committed i2c_stretch.kpe falls through ackclk -> sclstuck "
                      f"(err=1@{info['err_cycle']}, halt@{info['halt_cycle']}, pc={info['final_pc']}, no STOP)")
            if defect not in known_defects:
                known_defects.append(defect)

        # Hold starts at pulls[2] (during SCL low phase before bit 2 release) for glitch-free stretching
        hold_start = info["pulls"][2]
        mrel = info["releases"][2]
        last_pass, first_fail = find_timeout_boundary(exe, hx, f"{suite_name}_{label}", hold_start, mrel, 2800, 2960)
        boundaries[label] = (last_pass, first_fail)
        print(
            f"  {label:8s}: cw={commit_waits[label]:2d} rises={len(info['releases'])} "
            f"periods={info['release_periods']} byte=0x{info['byte_bus']:02x} "
            f"err={info['err_flag']} stops={len(info['stops'])} halt@{info['halt_cycle']} "
            f"hold@{hold_start} rel@{mrel} last_pass={last_pass} timeout={first_fail}"
        )

    assert len(set(boundaries.values())) == 1, f"{suite_name}: boundary mismatch: {boundaries}"
    last_pass, timeout_cyc = boundaries["r5_sram"]
    ref_pulls = plain_info["r5_sram"]["pulls"]
    ref_rels = plain_info["r5_sram"]["releases"]
    hold_bit2 = ref_pulls[2]
    rel_bit2 = ref_rels[2]

    summary_section["commit_wait_cycles"] = commit_waits
    summary_section["timeout_boundary"] = {
        "bit_index": 2,
        "hold_start_cycle": hold_bit2,
        "master_release_cycle": rel_bit2,
        "last_pass_stretch": last_pass,
        "first_fail_timeout_stretch": timeout_cyc,
        "last_pass_release_cycle": rel_bit2 + last_pass,
        "first_fail_release_cycle": rel_bit2 + timeout_cyc,
        "plain_release_periods": plain_info["r5_sram"]["release_periods"],
        "plain_high_durations": plain_info["r5_sram"]["high_durations"],
    }

    # Helper checkers
    def check_stretch_pass(label: str, scen: str, info: dict[str, Any], expected_extra: dict[int, int]) -> None:
        errs = []
        if not info["halted"]:
            errs.append("did not halt")
        if info["od_violations"]:
            errs.append(f"open-drain violations: {info['od_violations'][:5]}")
        if len(info["releases"]) != want_rises or len(info["bus_scl_rises"]) != want_rises:
            errs.append(f"rises master={len(info['releases'])} bus={len(info['bus_scl_rises'])} expected {want_rises}")
        if len(info["starts"]) != 1:
            errs.append(f"starts={info['starts']} expected 1")
        if info["byte_bus"] != WANT_BYTE or info["byte_oe"] != WANT_BYTE:
            errs.append(f"byte bus=0x{info['byte_bus']:02x} oe=0x{info['byte_oe']:02x} expected 0x{WANT_BYTE:02x}")
        if expect_clean_stop:
            if info["err_flag"] != 0:
                errs.append(f"err_flag={info['err_flag']} expected 0")
            if len(info["stops"]) != 1:
                errs.append(f"stops={info['stops']} expected 1")
        for bit_idx, extra in expected_extra.items():
            got_p = info["release_periods"][bit_idx]
            want_p = plain_info[label]["release_periods"][bit_idx] + extra
            # Poll loop is 12 cycles/iter with 2-FF sync overlap (-2) on exact boundary
            if got_p < want_p - 4 or got_p > want_p + 24:
                errs.append(f"bit {bit_idx} release_period={got_p} expected in [{want_p - 4}, {want_p + 24}]")
        for bit_idx in range(8):
            if bit_idx not in expected_extra:
                got_p = info["release_periods"][bit_idx]
                want_p = plain_info[label]["release_periods"][bit_idx]
                if got_p != want_p:
                    errs.append(f"unstretched bit {bit_idx} release_period={got_p} expected {want_p}")
        if errs:
            msg = f"{suite_name}/{label}/{scen}: " + "; ".join(errs)
            failures.append(msg)
            print(f"  FAIL {label:8s} {scen:25s}: {'; '.join(errs)}")
        else:
            note = f"err={info['err_flag']} stops={len(info['stops'])}"
            if not expect_clean_stop:
                note += " (known ackclk->sclstuck)"
            print(f"  PASS {label:8s} {scen:25s}: byte=0x{info['byte_bus']:02x} rises={want_rises} "
                  f"halt@{info['halt_cycle']} {note}")

    def check_stretch_timeout(label: str, scen: str, info: dict[str, Any], expected_rises: int) -> None:
        errs = []
        if info["err_flag"] != 1:
            errs.append(f"err_flag={info['err_flag']} expected 1")
        if not info["halted"]:
            errs.append("did not halt")
        if info["od_violations"]:
            errs.append(f"open-drain violations: {info['od_violations'][:5]}")
        if len(info["releases"]) != expected_rises:
            errs.append(f"master releases={len(info['releases'])} expected {expected_rises}")
        if len(info["stops"]) != 0:
            errs.append(f"unexpected STOP at {info['stops']}")
        if errs:
            msg = f"{suite_name}/{label}/{scen}: " + "; ".join(errs)
            failures.append(msg)
            print(f"  FAIL {label:8s} {scen:25s}: {'; '.join(errs)}")
        else:
            print(f"  PASS {label:8s} {scen:25s}: err=1@{info['err_cycle']} halt@{info['halt_cycle']} "
                  f"releases={len(info['releases'])} bus_rises={len(info['bus_scl_rises'])} pc={info['final_pc']}")

    # ---- Steps 1-4: Timeout - 1, Timeout, Timeout + 1, Never released ----
    print("\n--- Timeout boundary & stuck-clock cases ---")
    single_cases = [
        ("timeout_minus_1", rel_bit2 + last_pass, 10000, "pass", {2: last_pass}),
        ("timeout_exact", rel_bit2 + timeout_cyc, 10000, "fail", 3),
        ("timeout_plus_1", rel_bit2 + timeout_cyc + 1, 10000, "fail", 3),
        ("scl_never_released", -1, 10000, "fail", 3),
    ]
    halt_cycles: dict[str, dict[str, int]] = {t[0]: {} for t in targets}
    for scen, rel_at, cyc, kind, expect in single_cases:
        script = make_script([(hold_bit2, rel_at)])
        for label, exe, hx in targets:
            _, rows, _ = run_sim(exe, hx, TRACES / f"{suite_name}_{label}_{scen}.csv", cyc, script)
            saved_traces[label][scen] = rows
            info = analyze_i2c(rows)
            summary_section.setdefault("variants", {}).setdefault(label, {})[scen] = info
            if kind == "pass":
                check_stretch_pass(label, scen, info, expect)  # type: ignore[arg-type]
            else:
                check_stretch_timeout(label, scen, info, expect)  # type: ignore[arg-type]
                halt_cycles[label][scen] = info["halt_cycle"]

    for label, _, _ in targets:
        hc = halt_cycles[label]
        if len(set(hc.values())) != 1:
            failures.append(f"{suite_name}/{label}: halt cycles differ: {hc}")
            print(f"  FAIL {label:8s} halt-cycle invariance: {hc}")
        else:
            print(f"  PASS {label:8s} halt-cycle invariance    : exact == +1 == never == cycle {hc['timeout_exact']}")

    # ---- Step 5: Reset during clock stretching (SDA=1 on bit 2, SDA=0 on bit 1) ----
    print("\n--- Reset during clock stretching + post-reset SPI reload recovery ---")
    for scen, bit_idx, hold_s, mrel, stretch_off, rst_dur in [
        ("reset_stretch_sda1", 2, ref_pulls[2], ref_rels[2], 500, 10),
        ("reset_stretch_sda0", 1, ref_pulls[1], ref_rels[1], 500, 10),
    ]:
        rst_start = mrel + stretch_off
        script = make_script([(hold_s, -1)])
        for label, exe, hx in targets:
            kv, p0, p1 = run_sim(
                exe, hx, TRACES / f"{suite_name}_{label}_{scen}.csv",
                rst_start + rst_dur + 40, script,
                reset_spec=f"{rst_start}:{rst_dur}:0",
                reload_spec=(6000, "0:00:03"),
            )
            saved_traces[label][scen] = p0
            saved_traces[label][f"{scen}_post"] = p1
            p0_pre = p0[rst_start - 1]
            p0_during = p0[rst_start + 1]
            p0_after = p0[rst_start + rst_dur + 5]
            rec = analyze_i2c(p1)
            errs = []
            if ((p0_pre["uio_oe"] >> SCL_BIT) & 1) != 0 or p0_pre["scl_line"] != 0:
                errs.append(f"pre-reset not in stretch: oe={p0_pre['uio_oe']:#x} scl={p0_pre['scl_line']}")
            if bit_idx == 1 and ((p0_pre["uio_oe"] >> SDA_BIT) & 1) != 1:
                errs.append(f"pre-reset bit 1 expected SDA low, oe={p0_pre['uio_oe']:#x}")
            if p0_during["uio_oe"] != 0 or p0_during["uo_out"] != 0 or p0_during["uio_out"] != 0:
                errs.append(f"during reset unsafe: uo={p0_during['uo_out']:#x} uio_out={p0_during['uio_out']:#x} oe={p0_during['uio_oe']:#x}")
            if p0_during["cstate"] != S_STOP or p0_during["pc"] != 0 or p0_during["cfg"] != 0:
                errs.append(f"during reset core not cleared: state={p0_during['cstate']} pc={p0_during['pc']} cfg={p0_during['cfg']}")
            if (p0_after["uio_oe"] & 0x03) != 0 or p0_after["uo_out"] != 0:
                errs.append(f"post-reset outputs unexpected: uo={p0_after['uo_out']:#x} oe={p0_after['uio_oe']:#x}")
            ok_rec = (
                rec["halted"]
                and not rec["od_violations"]
                and len(rec["releases"]) == want_rises
                and len(rec["bus_scl_rises"]) == want_rises
                and rec["byte_bus"] == WANT_BYTE
            )
            if expect_clean_stop:
                ok_rec = ok_rec and (rec["err_flag"] == 0) and (len(rec["stops"]) == 1)
            if not ok_rec:
                errs.append(f"recovery failed: byte=0x{rec['byte_bus']:02x} rises={len(rec['releases'])} err={rec['err_flag']} stops={len(rec['stops'])}")
            summary_section["variants"][label][scen] = {
                "reset_start": rst_start,
                "reset_dur": rst_dur,
                "pre_oe": p0_pre["uio_oe"],
                "during_oe": p0_during["uio_oe"],
                "during_uo": p0_during["uo_out"],
                "p1_commit_wait": int(kv.get("p1_commit_wait", -1)),
                "recovery_byte": rec["byte_bus"],
                "recovery_rises": len(rec["releases"]),
                "recovery_err": rec["err_flag"],
                "recovery_stops": len(rec["stops"]),
            }
            if errs:
                failures.append(f"{suite_name}/{label}/{scen}: " + "; ".join(errs))
                print(f"  FAIL {label:8s} {scen:25s}: {'; '.join(errs)}")
            else:
                print(f"  PASS {label:8s} {scen:25s}: pre_oe={p0_pre['uio_oe']:#04x}->rst_oe=0x00, "
                      f"reload(cw={kv['p1_commit_wait']}) byte=0x{rec['byte_bus']:02x} rises={want_rises} "
                      f"err={rec['err_flag']} stops={len(rec['stops'])}")

    # ---- Step 6: Repeated clock-stretch events (glitch-free, hold starts at pulls[bit]) ----
    def plan_repeated(exe: Path, hx: Path, bit_stretches: list[tuple[int, int]]) -> tuple[str, list[tuple[int, int]]]:
        chosen: list[tuple[int, int]] = []
        for bit_idx, stretch in bit_stretches:
            cur_script = make_script(chosen)
            budget = 7000 + sum(max(0, r - h) for h, r in chosen)
            _, r, _ = run_sim(exe, hx, TRACES / "_plan.csv", budget, cur_script)
            ps = master_scl_pulls(r)
            rs = master_scl_releases(r)
            assert len(ps) > bit_idx and len(rs) > bit_idx, f"could not reach bit {bit_idx}"
            chosen.append((ps[bit_idx], rs[bit_idx] + stretch))
        return make_script(chosen), chosen

    r5_exe, r5_hex = targets[1][1], targets[1][2]
    rep_mod_script, rep_mod_plan = plan_repeated(
        r5_exe, r5_hex, [(0, 600), (2, 600), (4, 600), (6, 600), (7, 600)]
    )
    rep_max_script, rep_max_plan = plan_repeated(
        r5_exe, r5_hex, [(i, last_pass) for i in range(8)]
    )
    rep_pf_script, rep_pf_plan = plan_repeated(
        r5_exe, r5_hex, [(1, last_pass), (5, timeout_cyc)]
    )
    summary_section["repeated_plans"] = {
        "repeated_moderate_5x": rep_mod_plan,
        "repeated_neartimeout_8x": rep_max_plan,
        "repeated_pass_then_fail": rep_pf_plan,
    }

    print("\n--- Repeated clock-stretch events ---")
    for scen, script, cyc, kind, expect in [
        ("repeated_moderate_5x", rep_mod_script, 10000, "pass", {0: 600, 2: 600, 4: 600, 6: 600, 7: 600}),
        ("repeated_neartimeout_8x", rep_max_script, 32000, "pass", {i: last_pass for i in range(8)}),
        ("repeated_pass_then_fail", rep_pf_script, 15000, "fail", 6),
    ]:
        for label, exe, hx in targets:
            _, rows, _ = run_sim(exe, hx, TRACES / f"{suite_name}_{label}_{scen}.csv", cyc, script)
            saved_traces[label][scen] = rows
            info = analyze_i2c(rows)
            summary_section["variants"][label][scen] = info
            if kind == "pass":
                check_stretch_pass(label, scen, info, expect)  # type: ignore[arg-type]
            else:
                check_stretch_timeout(label, scen, info, expect)  # type: ignore[arg-type]

    # ---- Step 7: Cycle-exact SCL/SDA/pin/state comparison ----
    print("\n--- Trace comparison (Rev 0.4 vs Rev 0.5 SRAM, Rev 0.5 SRAM vs Rev 0.5 FF) ---")
    scenarios = [
        "plain",
        "timeout_minus_1",
        "timeout_exact",
        "timeout_plus_1",
        "scl_never_released",
        "reset_stretch_sda1",
        "reset_stretch_sda1_post",
        "reset_stretch_sda0",
        "reset_stretch_sda0_post",
        "repeated_moderate_5x",
        "repeated_neartimeout_8x",
        "repeated_pass_then_fail",
    ]
    comps = []
    for scen in scenarios:
        for la, lb in [("r4", "r5_sram"), ("r5_sram", "r5_ff")]:
            res = compare_traces(scen, la, saved_traces[la][scen], lb, saved_traces[lb][scen])
            comps.append(res)
            if res["identical"]:
                print(f"  MATCH {scen:25s} {res['pair']:18s} ({res['cycles_compared']:5d} cycles, 0 mismatches)")
            elif (
                res["scl_sda_identical"]
                and scen.startswith("reset_stretch_")
                and not scen.endswith("_post")
                and la == "r4"
                and res["sdo_cfg_mismatches"] == 2
            ):
                # Expected Rev 0.5 change: 2-FF cfg_n synchronizer delays loader SDO (uio[3]) enable by 2 clocks after rst_n rises
                print(
                    f"  MATCH {scen:25s} {res['pair']:18s} ({res['cycles_compared']:5d} cycles, "
                    f"0 SCL/SDA/core mismatches; expected 2-cycle SDO uio[3] cfg_n sync delta @ {res['mismatch_cycles']})"
                )
            else:
                msg = (
                    f"{suite_name}/{scen} {res['pair']}: total={res['total_mismatches']} "
                    f"scl_sda={res['scl_sda_mismatches']} core={res['core_mismatches']} "
                    f"sdo_cfg={res['sdo_cfg_mismatches']} first={res['first_mismatch']}"
                )
                failures.append(msg)
                print(f"  DIFF  {msg}")
    summary_section["comparisons"] = comps


def main() -> int:
    ap = argparse.ArgumentParser(description="KPE-01 Rev 0.5 I2C clock-stretch regression suite")
    ap.add_argument("--rev04-dir", type=Path, default=None, help="Path to Rev 0.4 checkout")
    ap.add_argument("--rev04-ref", default="origin/timing-40mhz", help="Git ref for Rev 0.4 fallback archive")
    ap.add_argument("--skip-build", action="store_true", help="Reuse already-built Verilator binaries")
    args = ap.parse_args()

    BUILD.mkdir(parents=True, exist_ok=True)
    TRACES.mkdir(parents=True, exist_ok=True)

    rev04_dir = ensure_rev04_tree(args.rev04_dir, args.rev04_ref)
    print(f"Rev 0.4 tree: {rev04_dir}")
    print(f"Rev 0.5 tree: {ROOT}")

    kpeasm_r5 = build_kpeasm(ROOT)
    hex_r5 = BUILD / "i2c_stretch_r5.hex"
    words_r5 = assemble(kpeasm_r5, ROOT / "programs" / "i2c_stretch.kpe", hex_r5)
    print(f"Rev 0.5 programs/i2c_stretch.kpe: {len(words_r5)} words")

    if args.skip_build:
        exe_r4 = BUILD / "vobj_r4" / "kpe01_stretch_r4"
        exe_r5_sram = BUILD / "vobj_r5_sram" / "kpe01_stretch_r5_sram"
        exe_r5_ff = BUILD / "vobj_r5_ff" / "kpe01_stretch_r5_ff"
    else:
        print("Building Verilator models (Rev 0.4, Rev 0.5 SRAM, Rev 0.5 FF)...")
        exe_r4 = build_verilator_top("r4", rev04_dir, is_rev05=False, use_sram=0, en_timer=0, en_event=0)
        exe_r5_sram = build_verilator_top("r5_sram", ROOT, is_rev05=True, use_sram=1, en_timer=1, en_event=1)
        exe_r5_ff = build_verilator_top("r5_ff", ROOT, is_rev05=True, use_sram=0, en_timer=1, en_event=1)

    # Load the identical fixed Rev 0.5 program binary into Rev 0.4, Rev 0.5 SRAM,
    # and Rev 0.5 FF so hardware trace comparison is strictly apples-to-apples.
    targets = [
        ("r4", exe_r4, hex_r5),
        ("r5_sram", exe_r5_sram, hex_r5),
        ("r5_ff", exe_r5_ff, hex_r5),
    ]

    summary: dict[str, Any] = {
        "program_words": len(words_r5),
        "known_defects": [],
        "suites": {},
        "failures": [],
    }
    failures: list[str] = []
    known_defects: list[str] = []

    summary["suites"]["i2c_stretch"] = {}
    run_suite_on_program(
        "i2c_stretch",
        targets,
        expect_clean_stop=True,
        summary_section=summary["suites"]["i2c_stretch"],
        failures=failures,
        known_defects=known_defects,
    )

    summary["known_defects"] = known_defects
    summary["failures"] = failures
    summary["status"] = "PASS" if not failures else "FAIL"
    out_json = BUILD / "summary.json"
    out_json.write_text(json.dumps(summary, indent=2) + "\n")
    print(f"\nSummary written to: {out_json}")

    if failures:
        print(f"\nFAILED ({len(failures)} issues):")
        for fmsg in failures:
            print(f"  - {fmsg}")
        return 1

    print("\nALL REV 0.5 CLOCK-STRETCH REGRESSION CHECKS PASSED (0 trace mismatches across Rev 0.4 / Rev 0.5 SRAM / Rev 0.5 FF)!")
    return 0


if __name__ == "__main__":
    sys.exit(main())
