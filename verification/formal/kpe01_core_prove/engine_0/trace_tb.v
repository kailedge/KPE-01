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
    // UUT.$auto$async2sync.\cc:107:execute$6271  = 1'b0;
    // UUT.$auto$async2sync.\cc:116:execute$6263  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$6269  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$6275  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$6281  = 1'b1;
    // UUT.$auto$async2sync.\cc:253:execute$6185  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$6187  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$6189  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$6191  = 3'b000;
    // UUT.$auto$async2sync.\cc:253:execute$6193  = 7'b0000000;
    // UUT.$auto$async2sync.\cc:253:execute$6195  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6197  = 16'b0000000000000000;
    // UUT.$auto$async2sync.\cc:253:execute$6199  = 16'b0000000000000000;
    // UUT.$auto$async2sync.\cc:253:execute$6201  = 5'b00000;
    // UUT.$auto$async2sync.\cc:253:execute$6203  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$6205  = 16'b0000000000000000;
    // UUT.$auto$async2sync.\cc:253:execute$6207  = 16'b0000000000000000;
    // UUT.$auto$async2sync.\cc:253:execute$6209  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6211  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6213  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6215  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6217  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6219  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6221  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6223  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6225  = 2'b00;
    // UUT.$auto$async2sync.\cc:253:execute$6227  = 2'b00;
    // UUT.$auto$async2sync.\cc:253:execute$6229  = 2'b00;
    // UUT.$auto$async2sync.\cc:253:execute$6231  = 2'b00;
    // UUT.$auto$async2sync.\cc:253:execute$6233  = 2'b00;
    // UUT.$auto$async2sync.\cc:253:execute$6235  = 2'b00;
    // UUT.$auto$async2sync.\cc:253:execute$6237  = 2'b00;
    // UUT.$auto$async2sync.\cc:253:execute$6239  = 2'b00;
    // UUT.$auto$async2sync.\cc:253:execute$6241  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6243  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6245  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6247  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6249  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6251  = 8'b00000000;
    UUT.f_past_valid = 1'b0;
    UUT.past_halt = 1'b0;
    UUT.past_rst = 1'b0;
    UUT.past_runoff = 1'b0;
    UUT.past_start = 1'b0;
    UUT.past_state = 3'b000;
    UUT.past_valid_words = 8'b00000000;
    UUT.rst_cnt = 2'b00;
    UUT.dut.g_ff_store.u_progmem.mem[7'b0000000] = 32'b00000000000000000000000000000000;
    UUT.dut.g_ff_store.u_progmem.mem[7'b0000001] = 32'b00000000000000000000000000000000;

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

    // state 6
    if (cycle == 5) begin
    end

    genclock <= cycle < 6;
    cycle <= cycle + 1;
  end
endmodule
