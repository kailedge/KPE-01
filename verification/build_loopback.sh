#!/bin/sh
# Build the Rev 0.4 loopback harnesses. Both need the debug ports, which the
# submission build compiles out, so KPE_DEBUG_PORTS is defined here only.
set -e
YOSYS=${YOSYS:-yosys}
VERILATOR=${VERILATOR:-verilator}
CXXRTL_H=${CXXRTL_H:-/tmp/w}
SRC="src/kpe01_pkg.sv src/kpe01_alu.sv src/kpe01_progmem_ff.sv src/kpe01_core.sv src/kpe01_loader.sv src/kpe01_top.sv"

mkdir -p build
echo "== CXXRTL =="
$YOSYS -q -p "read_verilog -sv -DKPE_DEBUG_PORTS $SRC; hierarchy -top kpe01_top; proc; opt; memory; opt; memory_map; opt; check -assert; write_cxxrtl build/kpe01_top.cc"
g++ -std=c++17 -O2 -I build -I "$CXXRTL_H" -o build/kpe01_loopback verification/sim/kpe01_loopback.cc

echo "== CXXRTL commit-length sweep =="
g++ -std=c++17 -O2 -I build -I "$CXXRTL_H" -o build/kpe01_len_sweep verification/sim/kpe01_len_sweep.cc

echo "== Verilator =="
$VERILATOR --cc --exe --build -j 4 -Wno-fatal -O2 -DKPE_DEBUG_PORTS --top-module kpe01_top \
  -o kpe01_loopback_verilator $SRC verification/sim/kpe01_loopback_verilator.cc --Mdir build/vobj
echo "== Verilator commit-length sweep =="
$VERILATOR --cc --exe --build -j 4 -Wno-fatal -O2 -DKPE_DEBUG_PORTS -DKPE_LEN_SWEEP_VERILATOR -CFLAGS -DKPE_LEN_SWEEP_VERILATOR \
  --top-module kpe01_top -o kpe01_len_sweep_verilator $SRC verification/sim/kpe01_len_sweep.cc \
  --Mdir build/vobj_sweep
echo "built build/kpe01_loopback, build/vobj/kpe01_loopback_verilator, build/kpe01_len_sweep and build/vobj_sweep/kpe01_len_sweep_verilator"
