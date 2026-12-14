#!/usr/bin/env python3
"""Turn the Yosys area reports into the memory decision table."""
import re
import sys
import os

BUDGET_UM2 = 1000000.0          # 8x4 tiles, about 1.0 mm^2 (competition brief)
BUDGET_CELLS = 32000            # about 1K logic cells per tile, 32 tiles


def read(path):
    with open(path) as f:
        t = f.read()
    area = None
    cells = None
    m = re.findall(r'Chip area for module[^:]*:\s*([\d.]+)', t)
    if m:
        area = float(m[-1])
    m = re.findall(r'Number of cells:\s+(\d+)', t)
    if m:
        cells = int(m[-1])
    return area, cells


def main():
    out = sys.argv[1]
    sram_lib = sys.argv[2]
    with open(sram_lib) as f:
        sram_area = float(re.search(r'\n\s*area\s*:\s*([\d.]+)', f.read()).group(1))

    core256 = read(os.path.join(out, 'core_256.log'))
    core128 = read(os.path.join(out, 'core_128.log'))
    mem256 = read(os.path.join(out, 'mem_ff_256.log'))
    mem128 = read(os.path.join(out, 'mem_ff_128.log'))

    core_logic = core256[0] - mem256[0]

    rows = [
        ("256 x 32 in flip-flops", core256[0], core256[1], "two-cycle instruction fetch, no macro"),
        ("128 x 32 in flip-flops", core128[0], core128[1], "two-cycle instruction fetch, 128-word programs"),
        ("256 x 32 SRAM macro", core_logic + sram_area, None,
         "logic %.0f um2 + macro %.0f um2; needs a three-state fetch" % (core_logic, sram_area)),
    ]

    print()
    print("%-26s %12s %10s %10s %10s" % ("option", "area um2", "cells", "% of 1.0mm2", "cells/%"))
    for name, area, cells, note in rows:
        cs = str(cells) if cells else "n/a"
        print("%-26s %12.1f %10s %9.2f%% %9s   %s"
              % (name, area, cs, 100.0 * area / BUDGET_UM2,
                 ("%.1f%%" % (100.0 * cells / BUDGET_CELLS)) if cells else "n/a", note))
    print()
    print("budget: %.0f um2 (8x4 tiles, about 1.0 mm2), about %d logic cells"
          % (BUDGET_UM2, BUDGET_CELLS))
    print("core logic without the instruction store: %.0f um2" % core_logic)


if __name__ == '__main__':
    main()
