`default_nettype none
// Formal properties for the submission top level, where the pads are.
module kpe01_top_formal (
  input logic clk
);

  // Reset is modelled rather than left free: asserted for the first three cycles
  // and then released for good. Leaving rst_n free lets the solver start the
  // design in an uninitialised state, which produces counterexamples about the
  // harness instead of the design. This is the reset contract the board and the
  // loader actually provide.
  logic [1:0] rst_cnt = 2'd0;
  logic       rst_n;
  always @(posedge clk) if (rst_cnt != 2'd3) rst_cnt <= rst_cnt + 2'd1;
  assign rst_n = (rst_cnt == 2'd3);

  logic       ena;
  logic [7:0] ui_in, uo_out, uio_in, uio_out, uio_oe;
  logic [6:0] debug_pc;
  logic [2:0] debug_lstate;
  logic       debug_cfg;
  logic [7:0] debug_cod;
  logic [7:0] debug_err;
  logic [7:0] debug_writes;
  logic [31:0] debug_dbg;
  logic [15:0] debug_crc, debug_want;
  logic [7:0] debug_len, debug_rbword, debug_sckcnt, debug_txcnt;
  logic [6:0] debug_raddr;
  logic [31:0] debug_rdata;
  logic [7:0] debug_prog_addr;
  logic [31:0] debug_prog_rdata;
  logic       debug_prog_rsel;
  logic [31:0] debug_snap;
  logic [2:0] debug_cstate;
  logic [63:0] debug_cregs;
  logic [15:0] debug_cwd;
  logic [7:0] debug_cod_od;

  kpe01_top dut (
    .clk(clk), .rst_n(rst_n), .ena(ena),
    .ui_in(ui_in), .uo_out(uo_out),
    .uio_in(uio_in), .uio_out(uio_out), .uio_oe(uio_oe),
    .debug_prog_we(), .debug_prog_addr(debug_prog_addr),
    .debug_prog_rdata(debug_prog_rdata), .debug_prog_rsel(debug_prog_rsel),
    .debug_lstate(debug_lstate), .debug_writes(debug_writes),
    .debug_dbg(debug_dbg), .debug_err(debug_err), .debug_cfg(debug_cfg),
    .debug_pc(debug_pc), .debug_crc(debug_crc), .debug_want(debug_want),
    .debug_len(debug_len), .debug_raddr(debug_raddr), .debug_rdata(debug_rdata),
    .debug_rbword(debug_rbword), .debug_sckcnt(debug_sckcnt),
    .debug_txcnt(debug_txcnt), .debug_snap(debug_snap),
    .debug_cstate(debug_cstate), .debug_cregs(debug_cregs),
    .debug_cwd(debug_cwd), .debug_cod(debug_cod), .debug_cz()
  );

  logic past_cfg, past_rst;
  logic f_past_valid;
  initial f_past_valid = 1'b0;
  always @(posedge clk) f_past_valid <= 1'b1;
  initial begin
    past_cfg = 1'b0;
    past_rst = 1'b0;
  end
  always @(posedge clk) begin
    past_cfg <= debug_cfg;
    past_rst <= rst_n;
  end

  always @(posedge clk) begin
    if (rst_n && f_past_valid && past_rst) begin
      // 5. An open-drain pad is never driven high. Reading the pin, not the
      //    core: this is the property that matters, because a pad driving high
      //    fights a slave holding the same line low.
      // The pad property is checked in kpe01_top.sv, inside `ifdef FORMAL, where
      // cfg_mode is in scope. It has to distinguish the branch where the core
      // owns the pads from the branch where the loader drives uio[3] as SDO, and
      // this harness cannot see cfg_mode. An earlier per-byte version here was
      // false in ordinary states (one pad open-drain, another driving high).

      // 6. Once the loader has released configuration mode it never takes the
      //    pads back without a reset. Re-entering configuration while a program
      //    runs would let a stray frame clobber a running design.
      a_cfg_release_is_final: assert (!(past_cfg && past_rst) || debug_cfg);
    end
  end

endmodule

`default_nettype wire
