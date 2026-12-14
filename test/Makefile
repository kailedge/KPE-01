# Tiny Tapeout gate-level test hook.
#
# The Tiny Tapeout flow compiles the design's sources for gate-level simulation
# from PROJECT_SOURCES. It must list the same files as info.yaml's source_files,
# because the two are read by different parts of the flow and drift silently if
# only one is updated.
#
# The real verification for this project lives in verification/ and is driven by
# verification/run_verification.py and verification/build_loopback.sh. This
# Makefile exists so the Tiny Tapeout gate-level job has a correct source list.

PROJECT_SOURCES = \
	src/kpe01_pkg.sv \
	src/kpe01_alu.sv \
	src/kpe01_progmem_ff.sv \
	src/kpe01_progmem_sram.sv \
	src/kpe01_core.sv \
	src/kpe01_loader.sv \
	src/kpe01_top.sv \
	src/tt_um_kpe01.sv

COMPILE_ARGS += -DKPE_DEBUG_PORTS=0

.PHONY: all
all:
	@echo "PROJECT_SOURCES for the Tiny Tapeout gate-level flow:"
	@for f in $(PROJECT_SOURCES); do echo "  $$f"; done
