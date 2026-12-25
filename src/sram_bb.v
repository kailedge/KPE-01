// Black-box stub for IHP SG13CMOS5L SRAM macro RM_IHPSG13_1P_256x32_c2_bm_bist.
// Used by synthesis (Yosys/LibreLane) and lint (Verilator). Simulation compiles
// with -DFUNCTIONAL -DSIM and uses test/sram_model/RM_IHPSG13_1P_256x32_c2_bm_bist.v.
// Port list matches IHP-Open-PDK sg13cmos5l_sram/verilog/RM_IHPSG13_1P_256x32_c2_bm_bist.v.
// SPDX-License-Identifier: Apache-2.0
`ifndef SIM
/* verilator lint_off DECLFILENAME */
/* verilator lint_off UNUSEDSIGNAL */
/* verilator lint_off UNDRIVEN */
(* blackbox *)
module RM_IHPSG13_1P_256x32_c2_bm_bist (
    input  wire        A_CLK,
    input  wire        A_MEN,
    input  wire        A_WEN,
    input  wire        A_REN,
    input  wire [7:0]  A_ADDR,
    input  wire [31:0] A_DIN,
    input  wire        A_DLY,
    output wire [31:0] A_DOUT,
    input  wire [31:0] A_BM,
    input  wire        A_BIST_CLK,
    input  wire        A_BIST_EN,
    input  wire        A_BIST_MEN,
    input  wire        A_BIST_WEN,
    input  wire        A_BIST_REN,
    input  wire [7:0]  A_BIST_ADDR,
    input  wire [31:0] A_BIST_DIN,
    input  wire [31:0] A_BIST_BM
);
endmodule
/* verilator lint_on UNUSEDSIGNAL */
/* verilator lint_on UNDRIVEN */
/* verilator lint_on DECLFILENAME */
`endif
