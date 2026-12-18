#!/bin/sh
# Build the CXXRTL simulation binary from the RTL.
#
# The instruction store is mapped to flip-flops with the `memory` command before
# write_cxxrtl. CXXRTL 0.71 compiles a memory write enable into a one-cycle
# delayed shift register, which silently drops a single-cycle write; mapping the
# store to flip-flops removes that model from the loop and reproduces the RTL
# exactly.
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
YOSYS=${YOSYS:-yowasp-yosys}
CXXRTL_INC=${CXXRTL_INC:-/tmp/w}
mkdir -p "$ROOT/build"

$YOSYS -q -p "read_verilog -sv -DKPE_DEBUG_PORTS \
  $ROOT/src/kpe01_pkg.sv $ROOT/src/kpe01_alu.sv \
  $ROOT/src/kpe01_progmem_ff.sv $ROOT/src/kpe01_progmem_sram.sv \
  $ROOT/src/kpe01_core.sv; \
  hierarchy -top kpe01_core -chparam USE_SRAM ${KPE_USE_SRAM:-0}; \
  proc; opt; check -assert; \
  memory; opt; check -assert; \
  write_cxxrtl $ROOT/build/kpe01_core.cc"

g++ -std=c++17 -O2 -I "$ROOT/build" -I "$CXXRTL_INC" \
    -o "$ROOT/build/kpe01_sim" "$ROOT/verification/sim/kpe01_sim.cc"
echo "built $ROOT/build/kpe01_sim"

# The Verilator second-simulator harness for the directed and randomized cases.
# run_verification.py looks for build/vobj_tb/kpe01_tb_verilator and silently
# skips the VERILATOR vs CXXRTL comparison when it is absent, so nothing built it
# and that comparison never ran. It is built here so `build_sim.sh` followed by
# `run_verification.py` covers the whole suite.
VERILATOR=${VERILATOR:-verilator}
$VERILATOR --cc --exe --build -j 4 -Wno-fatal -O2 -DKPE_DEBUG_PORTS \
  --top-module kpe01_core -o kpe01_tb_verilator \
  "$ROOT/src/kpe01_pkg.sv" "$ROOT/src/kpe01_alu.sv" \
  "$ROOT/src/kpe01_progmem_ff.sv" "$ROOT/src/kpe01_core.sv" \
  "$ROOT/verification/sim/kpe01_tb_verilator.cc" --Mdir "$ROOT/build/vobj_tb"
echo "built $ROOT/build/vobj_tb/kpe01_tb_verilator"

# The top-level CXXRTL model, and the two tools built on it. run_verification.py
# needs build/kpe01_capture for the protocol programs and build/kpe01_len_sweep
# for the commit-length sweep, and nothing ever built either of them, so a clean
# tree could not run those checks at all: the suite only worked where a stale
# binary happened to be lying in build/.
#
# `check` is used without -assert here, unlike the core build, because the top's
# pad outputs are legitimately undriven when the core is not driving them - that
# is what the open-drain mask does - so an assertion on undriven wires would fail
# on correct RTL.
$YOSYS -q -p "read_verilog -sv -DKPE_DEBUG_PORTS \
  $ROOT/src/kpe01_pkg.sv $ROOT/src/kpe01_alu.sv \
  $ROOT/src/kpe01_progmem_ff.sv $ROOT/src/kpe01_progmem_sram.sv \
  $ROOT/src/kpe01_core.sv $ROOT/src/kpe01_loader.sv $ROOT/src/kpe01_top.sv; \
  hierarchy -top kpe01_top; \
  proc; opt; memory; opt; check; \
  write_cxxrtl $ROOT/build/kpe01_top.cc"

g++ -std=c++17 -O2 -I "$ROOT/build" -I "$CXXRTL_INC" \
    -o "$ROOT/build/kpe01_capture" "$ROOT/verification/sim/kpe01_capture.cc"
g++ -std=c++17 -O2 -I "$ROOT/build" -I "$CXXRTL_INC" \
    -o "$ROOT/build/kpe01_len_sweep" "$ROOT/verification/sim/kpe01_len_sweep.cc"
echo "built $ROOT/build/kpe01_capture and $ROOT/build/kpe01_len_sweep"
