#!/bin/sh
# KPE-01 Rev 0.3 synthesis: Yosys against the IHP SG13G2 standard-cell library.
#
# No static timing analysis is performed: no STA tool is available in this
# environment. Timing is verified by the LibreLane flow, which reports
# post-route static timing analysis at three corners; this script does not verify
# it. See the rated frequency in README.md.
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
LIB=${LIB:-}
if [ -z "$LIB" ]; then
  echo "set LIB to the sg13g2 standard-cell liberty file. It is not vendored here:" >&2
  echo "get it from IHP-Open-PDK, ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/lib/" >&2
  exit 2
fi
SRAMLIB=${SRAMLIB:-}
if [ -z "$SRAMLIB" ]; then
  echo "set SRAMLIB to the SRAM liberty file, from the same PDK" >&2
  exit 2
fi
YOSYS=${YOSYS:-yowasp-yosys}
OUT="$ROOT/build/synth"
mkdir -p "$OUT"
RTL="$ROOT/src/kpe01_pkg.sv $ROOT/src/kpe01_alu.sv $ROOT/src/kpe01_progmem_ff.sv $ROOT/src/kpe01_core.sv"

area_of () {
  $YOSYS -q -p "$1" 2>/dev/null | awk '/Chip area for module/ {a=$NF} END {printf "%.1f", a}'
}
cells_of () {
  $YOSYS -q -p "$1" 2>/dev/null | awk '/Number of cells:/ {c=$NF} END {print c}'
}

echo "== full core, 256 x 32 flip-flop program store"
$YOSYS -q -p "read_verilog -sv $RTL; hierarchy -top kpe01_core; flatten; proc; opt; fsm; opt; memory; opt; techmap; opt; dfflibmap -liberty $LIB; abc -liberty $LIB; opt_clean; stat -liberty $LIB" > "$OUT/core_256.log" 2>&1
echo "== full core, 128 x 32 flip-flop program store"
$YOSYS -q -p "read_verilog -sv $RTL; chparam -set PROGRAM_DEPTH 128 -set PC_WIDTH 7 kpe01_core; hierarchy -top kpe01_core; flatten; proc; opt; fsm; opt; memory; opt; techmap; opt; dfflibmap -liberty $LIB; abc -liberty $LIB; opt_clean; stat -liberty $LIB" > "$OUT/core_128.log" 2>&1
echo "== instruction store alone, 256 x 32 flip-flops"
$YOSYS -q -p "read_verilog -sv $ROOT/synthesis/mem_variants.sv; hierarchy -top mem_ff_256x32; flatten; proc; opt; memory; opt; techmap; opt; dfflibmap -liberty $LIB; abc -liberty $LIB; opt_clean; stat -liberty $LIB" > "$OUT/mem_ff_256.log" 2>&1
echo "== instruction store alone, 128 x 32 flip-flops"
$YOSYS -q -p "read_verilog -sv $ROOT/synthesis/mem_variants.sv; hierarchy -top mem_ff_128x32; flatten; proc; opt; memory; opt; techmap; opt; dfflibmap -liberty $LIB; abc -liberty $LIB; opt_clean; stat -liberty $LIB" > "$OUT/mem_ff_128.log" 2>&1

grab () { grep -E 'Chip area|Number of cells|Number of wires|Number of wire bits' "$1" | tail -4; }
for f in core_256 core_128 mem_ff_256 mem_ff_128; do
  echo "--- $f"
  grab "$OUT/$f.log"
done

echo "--- SRAM macro RM_IHPSG13_1P_256x32 (area from liberty, no logic)"
grep -m1 -E '^\s*area\s*:' "$SRAMLIB" | sed 's/^[[:space:]]*/  /'

python3 "$ROOT/synthesis/summarise.py" "$OUT" "$SRAMLIB"
