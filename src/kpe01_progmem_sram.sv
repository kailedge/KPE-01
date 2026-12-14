`default_nettype none
// KPE-01 program store mapped onto the IHP SG13G2 SRAM macro
// RM_IHPSG13_1P_256x32_c2_bm_bist.
//
// The macro has a two-cycle synchronous read (c2 pipeline) and a synchronous
// write, so a core using it needs an extra fetch state. It is NOT instantiated
// by the Rev 0.3 core: it exists so the memory cost can be measured against
// the flip-flop variants. See docs/memory-decision.md.
module kpe01_progmem_sram (
  input  logic        clk,
  input  logic        we,
  input  logic [7:0]  waddr,
  input  logic [31:0] wdata,
  input  logic        re,
  input  logic [7:0]  raddr,
  output logic [31:0] rdata
);
  // Behavioural stand-in for simulation. The synthesis build replaces this
  // module with the macro's liberty/blackbox view; the pin list matches the
  // macro's logical port set.
  logic [31:0] mem [0:255];
  logic        rden_d;
  logic [7:0]  raddr_d;

  always_ff @(posedge clk) begin
    if (we) mem[waddr] <= wdata;
    rden_d  <= re;
    raddr_d <= raddr;
  end

  assign rdata = rden_d ? mem[raddr_d] : 32'h0;
endmodule

`default_nettype wire
