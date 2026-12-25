`default_nettype none
// KPE-01 program store mapped onto the IHP SG13CMOS5L SRAM macro
// RM_IHPSG13_1P_256x32_c2_bm_bist (416.64 x 118.78 um = 49,488.5 um^2).
//
// Single-port (1RW) macro with a 1-cycle registered read output (A_DOUT).
// kpe01_core's g_sram_store prefetches the next PC on the edge entering
// S_FETCH so timing is cycle-exact with USE_SRAM=0.
//
// Writes (we) occur only during CMD_WRITE when stopped; reads (re) occur
// during CMD_COMMIT walk, CMD_READBK, prog_start, and active execution.
// Thus we and re are mutually exclusive.
//
// A_DLY MUST be tied high (1'b1) per the IHP macro datasheet.
module kpe01_progmem_sram (
  input  logic        clk,
  input  logic        we,
  input  logic [7:0]  waddr,
  input  logic [31:0] wdata,
  input  logic        re,
  input  logic [7:0]  raddr,
  output logic [31:0] rdata
);
  logic       men;
  logic       ren;
  logic [7:0] addr;

  assign men  = we || re;
  assign ren  = re && !we;
  assign addr = we ? waddr : raddr;

  RM_IHPSG13_1P_256x32_c2_bm_bist sram (
    .A_CLK       (clk),
    .A_MEN       (men),
    .A_WEN       (we),
    .A_REN       (ren),
    .A_ADDR      (addr),
    .A_DIN       (wdata),
    .A_DLY       (1'b1),
    .A_DOUT      (rdata),
    .A_BM        (32'hFFFF_FFFF),
    .A_BIST_CLK  (1'b0),
    .A_BIST_EN   (1'b0),
    .A_BIST_MEN  (1'b0),
    .A_BIST_WEN  (1'b0),
    .A_BIST_REN  (1'b0),
    .A_BIST_ADDR (8'd0),
    .A_BIST_DIN  (32'd0),
    .A_BIST_BM   (32'd0)
  );
endmodule

`default_nettype wire
