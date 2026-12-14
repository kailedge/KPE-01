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
  kpe01_top_formal UUT (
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
    // UUT.$auto$async2sync.\cc:107:execute$10081  = 1'b0;
    // UUT.$auto$async2sync.\cc:116:execute$10085  = 1'b0;
    // UUT.$auto$async2sync.\cc:116:execute$10091  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$10001  = 1'b1;
    // UUT.$auto$async2sync.\cc:253:execute$10003  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$10005  = 3'b000;
    // UUT.$auto$async2sync.\cc:253:execute$10007  = 3'b000;
    // UUT.$auto$async2sync.\cc:253:execute$10009  = 10'b0000000100;
    // UUT.$auto$async2sync.\cc:253:execute$10011  = 2'b11;
    // UUT.$auto$async2sync.\cc:253:execute$10013  = 7'b0000000;
    // UUT.$auto$async2sync.\cc:253:execute$10015  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$10017  = 16'b0000000100000000;
    // UUT.$auto$async2sync.\cc:253:execute$10019  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$10021  = 1'b1;
    // UUT.$auto$async2sync.\cc:253:execute$10023  = 8'b00111111;
    // UUT.$auto$async2sync.\cc:253:execute$10025  = 16'b1000000000000000;
    // UUT.$auto$async2sync.\cc:253:execute$10027  = 7'b1101001;
    // UUT.$auto$async2sync.\cc:253:execute$10029  = 8'b00111100;
    // UUT.$auto$async2sync.\cc:253:execute$10031  = 8'b00000011;
    // UUT.$auto$async2sync.\cc:253:execute$10033  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$10035  = 2'b10;
    // UUT.$auto$async2sync.\cc:253:execute$10037  = 8'b01000001;
    // UUT.$auto$async2sync.\cc:253:execute$10039  = 12'b011111110001;
    // UUT.$auto$async2sync.\cc:253:execute$10041  = 1'b1;
    // UUT.$auto$async2sync.\cc:253:execute$10043  = 1'b1;
    // UUT.$auto$async2sync.\cc:253:execute$10045  = 3'b111;
    // UUT.$auto$async2sync.\cc:253:execute$10047  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$10049  = 8'b10110110;
    // UUT.$auto$async2sync.\cc:253:execute$10051  = 8'b00100000;
    // UUT.$auto$async2sync.\cc:253:execute$10053  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$10055  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$10057  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$10059  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$10061  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$10063  = 8'b11111111;
    // UUT.$auto$async2sync.\cc:253:execute$10065  = 3'b111;
    // UUT.$auto$async2sync.\cc:253:execute$10067  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$10069  = 3'b111;
    // UUT.$auto$async2sync.\cc:253:execute$10071  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$10073  = 8'b00000010;
    // UUT.$auto$async2sync.\cc:253:execute$10075  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$10077  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$10079  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$9901  = 1'b1;
    // UUT.$auto$async2sync.\cc:253:execute$9903  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$9905  = 8'b01000000;
    // UUT.$auto$async2sync.\cc:253:execute$9907  = 8'b10000000;
    // UUT.$auto$async2sync.\cc:253:execute$9909  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$9911  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$9913  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$9915  = 3'b000;
    // UUT.$auto$async2sync.\cc:253:execute$9917  = 7'b0000000;
    // UUT.$auto$async2sync.\cc:253:execute$9919  = 8'b10000000;
    // UUT.$auto$async2sync.\cc:253:execute$9921  = 16'b0000000000000000;
    // UUT.$auto$async2sync.\cc:253:execute$9923  = 16'b0000000000000000;
    // UUT.$auto$async2sync.\cc:253:execute$9925  = 5'b00000;
    // UUT.$auto$async2sync.\cc:253:execute$9927  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$9929  = 16'b1000000000000000;
    // UUT.$auto$async2sync.\cc:253:execute$9931  = 16'b0000000000000001;
    // UUT.$auto$async2sync.\cc:253:execute$9933  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$9935  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$9937  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$9939  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$9941  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$9943  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$9945  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$9947  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$9949  = 2'b00;
    // UUT.$auto$async2sync.\cc:253:execute$9951  = 2'b00;
    // UUT.$auto$async2sync.\cc:253:execute$9953  = 2'b00;
    // UUT.$auto$async2sync.\cc:253:execute$9955  = 2'b10;
    // UUT.$auto$async2sync.\cc:253:execute$9957  = 2'b00;
    // UUT.$auto$async2sync.\cc:253:execute$9959  = 2'b00;
    // UUT.$auto$async2sync.\cc:253:execute$9961  = 2'b00;
    // UUT.$auto$async2sync.\cc:253:execute$9963  = 2'b10;
    // UUT.$auto$async2sync.\cc:253:execute$9965  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$9967  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$9969  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$9971  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$9973  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$9975  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$9977  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$9979  = 8'b00000100;
    // UUT.$auto$async2sync.\cc:253:execute$9981  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$9983  = 7'b0000000;
    // UUT.$auto$async2sync.\cc:253:execute$9985  = 32'b00101100011000000000000000000000;
    // UUT.$auto$async2sync.\cc:253:execute$9987  = 8'b10000000;
    // UUT.$auto$async2sync.\cc:253:execute$9989  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$9991  = 1'b1;
    // UUT.$auto$async2sync.\cc:253:execute$9993  = 7'b0111010;
    // UUT.$auto$async2sync.\cc:253:execute$9995  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$9997  = 3'b011;
    // UUT.$auto$async2sync.\cc:253:execute$9999  = 1'b0;
    UUT.f_past_valid = 1'b0;
    UUT.past_cfg = 1'b1;
    UUT.past_rst = 1'b1;
    UUT.rst_cnt = 2'b11;
    UUT.dut.u_core.g_ff_store.u_progmem.mem[7'b0111010] = 32'b00000110101111111111111111111111;
    UUT.dut.u_core.g_ff_store.u_progmem.mem[7'b0100110] = 32'b00101001011000000000000000000000;
    UUT.dut.u_core.g_ff_store.u_progmem.mem[7'b0110110] = 32'b00101100011000000000000000000010;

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

    // state 7
    if (cycle == 6) begin
    end

    // state 8
    if (cycle == 7) begin
    end

    // state 9
    if (cycle == 8) begin
    end

    // state 10
    if (cycle == 9) begin
    end

    // state 11
    if (cycle == 10) begin
    end

    // state 12
    if (cycle == 11) begin
    end

    // state 13
    if (cycle == 12) begin
    end

    // state 14
    if (cycle == 13) begin
    end

    // state 15
    if (cycle == 14) begin
    end

    // state 16
    if (cycle == 15) begin
    end

    // state 17
    if (cycle == 16) begin
    end

    // state 18
    if (cycle == 17) begin
    end

    // state 19
    if (cycle == 18) begin
    end

    // state 20
    if (cycle == 19) begin
    end

    genclock <= cycle < 20;
    cycle <= cycle + 1;
  end
endmodule
