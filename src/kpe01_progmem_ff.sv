`default_nettype none
// KPE-01 program store: DEPTH x WIDTH, asynchronous read, synchronous write.
// This is the flip-flop implementation used by the Rev 0.3 core. See
// docs/memory-decision.md for the measured cost of this choice against the
// 128x32 flip-flop variant and the IHP SG13G2 SRAM macro.
module kpe01_progmem_ff #(
  parameter int unsigned DEPTH = 256,
  parameter int unsigned WIDTH = 32
) (
  input  logic                    clk,
  input  logic                    we,
  input  logic [$clog2(DEPTH)-1:0] waddr,
  input  logic [WIDTH-1:0]        wdata,
  input  logic [$clog2(DEPTH)-1:0] raddr,
  output logic [WIDTH-1:0]        rdata
);
  logic [WIDTH-1:0] mem [0:DEPTH-1];

  always_ff @(posedge clk) begin
    if (we) mem[waddr] <= wdata;
  end

  assign rdata = mem[raddr];
endmodule

`default_nettype wire
