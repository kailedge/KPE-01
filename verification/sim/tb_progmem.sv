`default_nettype none
// Isolation test for the program store: write ten words, read them all back.
module tb_progmem;
  localparam int DEPTH = 128, PCW = 7;
  logic clk = 0, we = 0;
  logic [PCW-1:0] waddr = 0, raddr = 0;
  logic [31:0] wdata = 0, rdata;
  integer k;

  kpe01_progmem_ff #(.DEPTH(DEPTH), .WIDTH(32)) dut (
    .clk(clk), .we(we), .waddr(waddr), .wdata(wdata), .raddr(raddr), .rdata(rdata));

  task automatic wr(input logic [PCW-1:0] a, input logic [31:0] d);
    begin
      waddr = a; wdata = d; we = 1; #1 clk = 1; #1 clk = 0; we = 0;
    end
  endtask

  logic [31:0] exp [0:9];
  initial begin
    exp[0]=32'h38000fa0; exp[1]=32'h2c000002; exp[2]=32'h09000000; exp[3]=32'h04000014;
    exp[4]=32'h09000001; exp[5]=32'h290003e9; exp[6]=32'h20000008; exp[7]=32'h10000001;
    exp[8]=32'h1c000001; exp[9]=32'h18000000;
    for (k = 0; k < 10; k = k + 1) wr(k[PCW-1:0], exp[k]);
    for (k = 0; k < 10; k = k + 1) begin
      raddr = k[PCW-1:0]; #1;
      $display("  raddr=%02d rdata=%08x exp=%08x %s", k, rdata, exp[k],
               (rdata === exp[k]) ? "ok" : "MISMATCH");
    end
    $finish;
  end
endmodule

`default_nettype wire
