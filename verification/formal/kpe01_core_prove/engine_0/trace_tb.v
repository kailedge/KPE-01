`ifndef VERILATOR
module testbench;
  reg [4095:0] vcdfile;
  reg clock;
`else
module testbench(input clock, output reg genclock);
  initial genclock = 1;
`endif
  reg genclock = 1;
  reg [31:0] cycle = 0;
  wire [0:0] PI_clk = clock;
  kpe01_formal UUT (
    .clk(PI_clk)
  );
`ifndef VERILATOR
  initial begin
    if ($value$plusargs("vcd=%s", vcdfile)) begin
      $dumpfile(vcdfile);
      $dumpvars(0, testbench);
    end
    #5 clock = 0;
    while (genclock) begin
      #5 clock = 0;
      #5 clock = 1;
    end
  end
`endif
  initial begin
`ifndef VERILATOR
    #1;
`endif
    // UUT.$auto$async2sync.\cc:107:execute$6222  = 1'b0;
    // UUT.$auto$async2sync.\cc:116:execute$6226  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$6232  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$6238  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$6244  = 1'b1;
    // UUT.$auto$async2sync.\cc:253:execute$6158  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$6160  = 3'b000;
    // UUT.$auto$async2sync.\cc:253:execute$6162  = 7'b0000000;
    // UUT.$auto$async2sync.\cc:253:execute$6164  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6166  = 16'b0000000000000000;
    // UUT.$auto$async2sync.\cc:253:execute$6168  = 16'b0000000000000000;
    // UUT.$auto$async2sync.\cc:253:execute$6170  = 5'b00000;
    // UUT.$auto$async2sync.\cc:253:execute$6172  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$6174  = 16'b0000000000000000;
    // UUT.$auto$async2sync.\cc:253:execute$6176  = 16'b0000000000000000;
    // UUT.$auto$async2sync.\cc:253:execute$6178  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6180  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6182  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6184  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6186  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6188  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6190  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6192  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6194  = 2'b00;
    // UUT.$auto$async2sync.\cc:253:execute$6196  = 2'b00;
    // UUT.$auto$async2sync.\cc:253:execute$6198  = 2'b00;
    // UUT.$auto$async2sync.\cc:253:execute$6200  = 2'b00;
    // UUT.$auto$async2sync.\cc:253:execute$6202  = 2'b00;
    // UUT.$auto$async2sync.\cc:253:execute$6204  = 2'b00;
    // UUT.$auto$async2sync.\cc:253:execute$6206  = 2'b00;
    // UUT.$auto$async2sync.\cc:253:execute$6208  = 2'b00;
    // UUT.$auto$async2sync.\cc:253:execute$6210  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6212  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6214  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6216  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6218  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6220  = 8'b00000000;
    UUT.f_past_valid = 1'b0;
    UUT.past_halt = 1'b0;
    UUT.past_rst = 1'b0;
    UUT.past_runoff = 1'b0;
    UUT.past_start = 1'b0;
    UUT.rst_cnt = 2'b00;
    UUT.dut.g_ff_store.u_progmem.mem[7'b0000000] = 32'b00000000000000000000000000000000;

    // state 0
  end
  always @(posedge clock) begin
    // state 1
    if (cycle == 0) begin
    end

    // state 2
    if (cycle == 1) begin
    end

    // state 3
    if (cycle == 2) begin
    end

    // state 4
    if (cycle == 3) begin
    end

    // state 5
    if (cycle == 4) begin
    end

    genclock <= cycle < 5;
    cycle <= cycle + 1;
  end
endmodule
