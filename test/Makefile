# Tiny Tapeout gate-level test hook, following the IHP verilog template's
# structure so the tt-gds-action gl_test job can drive it unchanged.
#
# The project's real verification lives in verification/ and is driven by
# verification/run_verification.py; this directory exists so the gate-level job
# has something to run. It is not a formality: it loads a program over the real
# serial frame into the hardened netlist and checks the pins, which is the only
# place the gate-level netlist itself is exercised.

SIM ?= icarus
FST ?= -fst
TOPLEVEL_LANG ?= verilog
SRC_DIR = $(PWD)/../src

# Bare filenames: the flow joins these with src_dir, so a "src/" prefix here
# would resolve to src/src/ and the tool reports the file as missing.
PROJECT_SOURCES = \
	sram_bb.v \
	kpe01_pkg.sv \
	kpe01_alu.sv \
	kpe01_progmem_ff.sv \
	kpe01_progmem_sram.sv \
	kpe01_core.sv \
	kpe01_loader.sv \
	kpe01_top.sv \
	tt_um_kpe01.sv

# Real IHP 256x32 SRAM behavioural model (used in both RTL and GL sim).
# -DSIM skips the blackbox declaration in src/sram_bb.v.
SRAM_MODEL = \
	$(PWD)/sram_model/RM_IHPSG13_1P_256x32_c2_bm_bist.v \
	$(PWD)/sram_model/RM_IHPSG13_1P_core_behavioral_bm_bist.v
VERILOG_SOURCES += $(SRAM_MODEL)
COMPILE_ARGS += -DFUNCTIONAL -DSIM

ifneq ($(GATES),yes)

# RTL simulation
SIM_BUILD = sim_build/rtl
VERILOG_SOURCES += $(addprefix $(SRC_DIR)/,$(PROJECT_SOURCES))

else

# Gate level simulation
SIM_BUILD = sim_build/gl
COMPILE_ARGS += -DGL_TEST
COMPILE_ARGS += -DFUNCTIONAL
COMPILE_ARGS += -DSIM
# Cell models for the PDK in $(PDK) (ihp-sg13cmos5l or ihp-sg13g2)
PDK ?= ihp-sg13cmos5l
PDK_CELL_PREFIX = $(patsubst ihp-%,%,$(PDK))
PDK_LIBS_REF = $(PDK_ROOT)/$(PDK)/libs.ref
VERILOG_SOURCES += $(PDK_LIBS_REF)/$(PDK_CELL_PREFIX)_io/verilog/$(PDK_CELL_PREFIX)_io.v
VERILOG_SOURCES += $(wildcard $(PDK_LIBS_REF)/$(PDK_CELL_PREFIX)_stdcell/verilog/$(PDK_CELL_PREFIX)_udp.v)
VERILOG_SOURCES += $(PDK_LIBS_REF)/$(PDK_CELL_PREFIX)_stdcell/verilog/$(PDK_CELL_PREFIX)_stdcell.v

# this gets copied in by the GDS action workflow
VERILOG_SOURCES += $(PWD)/gate_level_netlist.v

endif

COMPILE_ARGS += -I$(SRC_DIR)

VERILOG_SOURCES += $(PWD)/tb.v
TOPLEVEL = tb
# Both names are set on purpose. cocotb 1.x reads MODULE and cocotb 2.x reads
# COCOTB_TEST_MODULES. The CI container resolves cocotb-config to the 1.x
# makefiles, so setting only the 2.x name left MODULE empty there: the job
# went green having discovered no tests at all.
MODULE = test
COCOTB_TEST_MODULES = test

include $(shell cocotb-config --makefiles)/Makefile.sim

# A green run must mean tests ran. cocotb returns success when it discovers no
# tests (wrong module variable, or a module that fails to import), so check the
# results file rather than trusting the exit status. The results file is
# removed first so the check always reads a run from this invocation: a stale
# results.xml from an earlier run would make the check vacuous.
RESULT_XML := $(if $(COCOTB_RESULTS_FILE),$(COCOTB_RESULTS_FILE),results.xml)
.PHONY: check_ran FORCE
check_ran: FORCE
	@rm -f $(RESULT_XML)
	@$(MAKE) --no-print-directory $(RESULT_XML)
	@python3 -c "import sys,xml.etree.ElementTree as ET; \
n=len(ET.parse('$(RESULT_XML)').getroot().findall('.//testcase')); \
print('testcases in $(RESULT_XML):', n); \
sys.exit(0 if n else 1)" || { echo "ERROR: no tests ran; this is not a pass"; exit 1; }
FORCE:
.DEFAULT_GOAL := check_ran
