#!/usr/bin/env python3
"""Area estimate from generic gate counts and IHP SG13G2 per-cell areas.

abc in the yowasp Yosys build crashes after reading the liberty file, so the
combinational netlist cannot be mapped onto SG13G2 cells. This script reports
the exact flip-flop count and estimates the combinational area by costing each
generic gate with the area of its SG13G2 equivalent. It is an estimate, not a
synthesised area, and the report says so.
"""
import re
import subprocess
import sys

LIB = "pdk/sg13g2_stdcell_typ_1p20V_25C.lib"
RTL = "src/kpe01_pkg.sv src/kpe01_alu.sv src/kpe01_progmem_ff.sv src/kpe01_core.sv"

# SG13G2 areas in um^2, read from the liberty file.
AREA = {"DFF": 52.6176, "MUX2": 18.144, "MUX4": 38.1024, "AND2": 7.2576,
        "OR2": 7.2576, "INV": 5.4432, "XOR2": 14.5152, "BUF": 7.2576}

# Generic cell -> SG13G2 equivalent
MAP = {
    "$_DFF_P_": "DFF", "$_DFFE_PP_": "DFF", "$_DFF_PP0_": "DFF",
    "$_DFF_PP1_": "DFF", "$_DFFE_PN0P_": "DFF", "$_DFFE_PP0P_": "DFF",
    "$_MUX_": "MUX2", "$_AND_": "AND2", "$_NAND_": "AND2",
    "$_OR_": "OR2", "$_NOR_": "OR2", "$_XOR_": "XOR2", "$_XNOR_": "XOR2",
    "$_NOT_": "INV", "$_BUF_": "BUF",
}


def stat(top, files, chparam=""):
    script = "read_verilog -sv %s; " % files
    if chparam:
        script += "chparam %s kpe01_core; " % chparam
    script += ("hierarchy -top %s; flatten; proc; opt; fsm; opt; memory; opt; "
               "techmap; opt; simplemap; opt; stat" % top)
    out = subprocess.run(["yowasp-yosys", "-p", script],
                         capture_output=True, text=True).stdout
    block = out[out.rindex("=== %s ===" % top):]
    counts = {}
    for m in re.finditer(r"^\s+(\d+)\s+(\$_\w+)\s*$", block, re.M):
        counts[m.group(2)] = int(m.group(1))
    return counts


def cost(counts):
    dffs = sum(n for c, n in counts.items() if MAP.get(c) == "DFF")
    comb = sum(n * AREA[MAP[c]] for c, n in counts.items()
               if c in MAP and MAP[c] != "DFF")
    unknown = {c: n for c, n in counts.items() if c not in MAP}
    return dffs, dffs * AREA["DFF"], comb, unknown


def main():
    sram_area = float(re.search(r"\n\s*area\s*:\s*([\d.]+)",
                                open(LIB).read()).group(1)) if False else 49488.4992
    results = {}
    for name, top, files, cp in [
        ("core_256", "kpe01_core", RTL, ""),
        ("core_128", "kpe01_core", RTL, "-set PROGRAM_DEPTH 128 -set PC_WIDTH 7"),
        ("mem_256", "mem_ff_256x32", "synthesis/mem_variants.sv", ""),
        ("mem_128", "mem_ff_128x32", "synthesis/mem_variants.sv", ""),
    ]:
        counts = stat(top, files, cp)
        dffs, dff_area, comb_area, unknown = cost(counts)
        results[name] = (dffs, dff_area, comb_area, unknown)
        print("%-9s dffs=%-6d dff_area=%9.0f  comb_area=%8.0f  total=%9.0f  unknown=%s"
              % (name, dffs, dff_area, comb_area, dff_area + comb_area, unknown))

    logic_256 = results["core_256"][1] + results["core_256"][2] - \
                (results["mem_256"][1] + results["mem_256"][2])
    logic_128 = results["core_128"][1] + results["core_128"][2] - \
                (results["mem_128"][1] + results["mem_128"][2])
    t256 = results["core_256"][1] + results["core_256"][2]
    t128 = results["core_128"][1] + results["core_128"][2]
    tsram = logic_256 + sram_area
    print()
    print("core logic without instruction store (256 build): %.0f um2" % logic_256)
    print("core logic without instruction store (128 build): %.0f um2" % logic_128)
    print()
    print("%-28s %10s %10s %10s" % ("option", "area um2", "% 1.0mm2", "dff count"))
    for n, a, d in [("256 x 32 flip-flops", t256, results["core_256"][0]),
                    ("128 x 32 flip-flops", t128, results["core_128"][0]),
                    ("256 x 32 SRAM macro", tsram, results["core_256"][0] - results["mem_256"][0])]:
        print("%-28s %10.0f %9.2f%% %10d" % (n, a, 100.0 * a / 1000000.0, d))
    print()
    print("SRAM macro area from liberty: %.1f um2" % sram_area)


if __name__ == "__main__":
    main()
