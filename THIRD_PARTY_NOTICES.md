# Third-party notices

The design sources in this repository are the author's own work, licensed under
the Apache License 2.0 in `LICENSE`.

## IHP Open PDK

`pdk/sg13g2_stdcell_typ_1p20V_25C.lib` and
`pdk/RM_IHPSG13_1P_256x32_c2_bm_bist_typ_1p20V_25C.lib` are liberty files
vendored from the IHP Open PDK, https://github.com/IHP-GmbH/IHP-Open-PDK,
which is published under the Apache License 2.0.

They are included so that `synthesis/` runs without fetching the PDK, and they
are unmodified copies. The SRAM liberty file retains the IHP PDK copyright
header. The standard-cell liberty file, as vendored here, carries no per-file
copyright header; its provenance is recorded above. Anyone redistributing this
repository should keep this notice with those two files.

## Tiny Tapeout GDS action

`.github/workflows/gds.yaml` uses
`TinyTapeout/tt-gds-action@ttihp27a`, which is licensed under the Apache License
2.0 and is fetched by the workflow at run time. No part of it is vendored here.

## Tools used but not distributed

The assembler is in `ocaml/` and builds from source. The reference model is in
`reference/` and runs under a Common Lisp implementation. The verification
scripts expect Icarus Verilog, Verilator, cocotb, Yosys and SBY, none of which
are redistributed in this repository.
