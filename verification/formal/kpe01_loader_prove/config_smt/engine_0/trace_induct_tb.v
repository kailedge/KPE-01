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
  kpe01_loader_formal UUT (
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
    // UUT.$auto$async2sync.\cc:107:execute$3814  = 1'b0;
    // UUT.$auto$async2sync.\cc:116:execute$3818  = 1'b0;
    // UUT.$auto$async2sync.\cc:116:execute$3824  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$3744  = 8'b10000000;
    // UUT.$auto$async2sync.\cc:253:execute$3746  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$3748  = 3'b110;
    // UUT.$auto$async2sync.\cc:253:execute$3750  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$3752  = 8'b10000000;
    // UUT.$auto$async2sync.\cc:253:execute$3754  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$3756  = 3'b000;
    // UUT.$auto$async2sync.\cc:253:execute$3758  = 3'b000;
    // UUT.$auto$async2sync.\cc:253:execute$3760  = 10'b0000000000;
    // UUT.$auto$async2sync.\cc:253:execute$3762  = 2'b00;
    // UUT.$auto$async2sync.\cc:253:execute$3764  = 16'b0000000000000000;
    // UUT.$auto$async2sync.\cc:253:execute$3766  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$3768  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$3770  = 8'b10000000;
    // UUT.$auto$async2sync.\cc:253:execute$3772  = 16'b1000000000000000;
    // UUT.$auto$async2sync.\cc:253:execute$3774  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$3776  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$3778  = 2'b00;
    // UUT.$auto$async2sync.\cc:253:execute$3780  = 8'b10000000;
    // UUT.$auto$async2sync.\cc:253:execute$3782  = 12'b000000000000;
    // UUT.$auto$async2sync.\cc:253:execute$3784  = 1'b1;
    // UUT.$auto$async2sync.\cc:253:execute$3786  = 1'b1;
    // UUT.$auto$async2sync.\cc:253:execute$3788  = 3'b011;
    // UUT.$auto$async2sync.\cc:253:execute$3790  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$3792  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$3794  = 8'b10000000;
    // UUT.$auto$async2sync.\cc:253:execute$3796  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$3798  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$3800  = 3'b011;
    // UUT.$auto$async2sync.\cc:253:execute$3802  = 3'b111;
    // UUT.$auto$async2sync.\cc:253:execute$3804  = 1'b1;
    // UUT.$auto$async2sync.\cc:253:execute$3806  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$3808  = 1'b1;
    // UUT.$auto$async2sync.\cc:253:execute$3810  = 1'b1;
    // UUT.$auto$async2sync.\cc:253:execute$3812  = 1'b0;
    UUT.dut.f_past_valid = 1'b0;
    UUT.rst_cnt = 2'b11;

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

    // state 21
    if (cycle == 20) begin
    end

    // state 22
    if (cycle == 21) begin
    end

    // state 23
    if (cycle == 22) begin
    end

    // state 24
    if (cycle == 23) begin
    end

    // state 25
    if (cycle == 24) begin
    end

    // state 26
    if (cycle == 25) begin
    end

    // state 27
    if (cycle == 26) begin
    end

    // state 28
    if (cycle == 27) begin
    end

    // state 29
    if (cycle == 28) begin
    end

    // state 30
    if (cycle == 29) begin
    end

    genclock <= cycle < 30;
    cycle <= cycle + 1;
  end
endmodule
