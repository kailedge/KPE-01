`default_nettype none
// Formal harness for the loader alone, so the ACK property is checked without
// the core's state space in the way.
module kpe01_loader_formal (
  input logic clk
);

  logic [1:0] rst_cnt = 2'd0;
  logic       rst_n;
  always @(posedge clk) if (rst_cnt != 2'd3) rst_cnt <= rst_cnt + 2'd1;
  assign rst_n = (rst_cnt == 2'd3);

  logic       cfg_mode = 1'b1;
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
