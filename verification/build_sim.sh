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
