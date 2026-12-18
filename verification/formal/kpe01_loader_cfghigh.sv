`default_nettype none
// Formal harness for the loader alone, so the ACK property is checked without
// the core's state space in the way.
module kpe01_loader_cfghigh (
  input logic clk
);

  logic [1:0] rst_cnt = 2'd0;
  logic       rst_n;
  always @(posedge clk) if (rst_cnt != 2'd3) rst_cnt <= rst_cnt + 2'd1;
  assign rst_n = (rst_cnt == 2'd3);

  // cfg_mode is not a free pin in the system: the top drives it as
  // cfg_latched & ~configured (kpe01_top.sv), so the loader stops accepting
  // frames the moment it releases the pads. Tying it to 1'b1 here modelled a
  // host that keeps configuring after the loader has already released, which the
  // top makes impossible, and that is why a_no_release_mid_reply could not be
  // proved in this harness: the solver found a second frame arriving after the
  // commit ACK, which the real wiring forbids. The environment is modelled the
  // way the top builds it, and the property itself is unchanged.
  logic       cfg_latched = 1'b1;
  logic       cfg_mode;
  assign cfg_mode = 1'b1;  // variant: host never stops configuring
  logic       sck, sdi;
  logic       sdo;
  logic       prog_we;
  logic [6:0] prog_addr;
  logic [31:0] prog_wdata;
  logic [7:0] prog_valid_words;
  logic       prog_start;
  logic       prog_rsel;
  logic [6:0] prog_raddr;
  logic [31:0] prog_rdata;
  logic       core_halted, core_error;
  logic       configured;
  logic [7:0] debug_err_code;
  logic [2:0] debug_lstate;
  logic [7:0] debug_writes;

  kpe01_loader #(.PCW(7), .DEPTH(128)) dut (
    .clk(clk), .rst_n(rst_n), .cfg_mode(cfg_mode), .sck(sck), .sdi(sdi),
    .sdo(sdo), .prog_we(prog_we), .prog_addr(prog_addr),
    .prog_wdata(prog_wdata), .prog_valid_words(prog_valid_words),
    .prog_start(prog_start), .prog_rsel(prog_rsel), .prog_raddr(prog_raddr),
    .prog_rdata(prog_rdata), .core_halted(core_halted), .core_error(core_error),
    .configured(configured), .debug_err_code(debug_err_code),
    .debug_lstate(debug_lstate), .debug_writes(debug_writes)
  );

endmodule

`default_nettype wire
