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
    // UUT.$auto$async2sync.\cc:107:execute$6346  = 1'b0;
    // UUT.$auto$async2sync.\cc:107:execute$6358  = 1'b0;
    // UUT.$auto$async2sync.\cc:116:execute$6332  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$6338  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$6344  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$6350  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$6356  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$6362  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$6368  = 1'b1;
    // UUT.$auto$async2sync.\cc:253:execute$6254  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$6256  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$6258  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$6260  = 3'b000;
    // UUT.$auto$async2sync.\cc:253:execute$6262  = 7'b0000000;
    // UUT.$auto$async2sync.\cc:253:execute$6264  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6266  = 16'b0000000000000000;
    // UUT.$auto$async2sync.\cc:253:execute$6268  = 16'b0000000000000000;
    // UUT.$auto$async2sync.\cc:253:execute$6270  = 5'b00000;
    // UUT.$auto$async2sync.\cc:253:execute$6272  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$6274  = 16'b0000000000000000;
    // UUT.$auto$async2sync.\cc:253:execute$6276  = 16'b0000000000000000;
    // UUT.$auto$async2sync.\cc:253:execute$6278  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6280  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6282  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6284  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6286  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6288  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6290  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6292  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6294  = 2'b00;
    // UUT.$auto$async2sync.\cc:253:execute$6296  = 2'b00;
    // UUT.$auto$async2sync.\cc:253:execute$6298  = 2'b00;
    // UUT.$auto$async2sync.\cc:253:execute$6300  = 2'b00;
    // UUT.$auto$async2sync.\cc:253:execute$6302  = 2'b00;
    // UUT.$auto$async2sync.\cc:253:execute$6304  = 2'b00;
    // UUT.$auto$async2sync.\cc:253:execute$6306  = 2'b00;
    // UUT.$auto$async2sync.\cc:253:execute$6308  = 2'b00;
    // UUT.$auto$async2sync.\cc:253:execute$6310  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6312  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6314  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6316  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6318  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$6320  = 8'b00000000;
    UUT.dut.f_past_halt_err = 1'b0;
    UUT.dut.f_past_inprog = 1'b0;
    UUT.dut.f_past_start = 1'b0;
    UUT.dut.f_past_trip = 1'b0;
    UUT.dut.f_past_wdcnt = 16'b0000000000000000;
    UUT.dut.f_pv_wd = 1'b0;
    UUT.dut.f_pv_wd2 = 1'b0;
    UUT.past_halt = 1'b0;
    UUT.past_rst = 1'b0;
    UUT.past_runoff = 1'b0;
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
