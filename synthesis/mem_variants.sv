// Memory cost probes. These wrap only the instruction store so its synthesis
// cost can be measured on its own, independently of the sequencer.
module mem_ff_256x32 (
  input  logic        clk,
  input  logic        we,
  input  logic [7:0]  waddr,
  input  logic [31:0] wdata,
  input  logic [7:0]  raddr,
  output logic [31:0] rdata
);
  logic [31:0] mem [0:255];
  always_ff @(posedge clk) if (we) mem[waddr] <= wdata;
  assign rdata = mem[raddr];
endmodule

module mem_ff_128x32 (
  input  logic        clk,
  input  logic        we,
  input  logic [6:0]  waddr,
  input  logic [31:0] wdata,
  input  logic [6:0]  raddr,
  output logic [31:0] rdata
);
  logic [31:0] mem [0:127];
  always_ff @(posedge clk) if (we) mem[waddr] <= wdata;
  assign rdata = mem[raddr];
endmodule
