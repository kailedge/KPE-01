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
    // UUT.$auto$async2sync.\cc:107:execute$10166  = 1'b0;
    // UUT.$auto$async2sync.\cc:107:execute$10202  = 1'b0;
    // UUT.$auto$async2sync.\cc:116:execute$10170  = 1'b0;
    // UUT.$auto$async2sync.\cc:116:execute$10176  = 1'b0;
    // UUT.$auto$async2sync.\cc:116:execute$10182  = 1'b0;
    // UUT.$auto$async2sync.\cc:116:execute$10188  = 1'b0;
    // UUT.$auto$async2sync.\cc:116:execute$10200  = 1'b0;
    // UUT.$auto$async2sync.\cc:116:execute$10206  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$10000  = 3'b011;
    // UUT.$auto$async2sync.\cc:253:execute$10002  = 7'b0101001;
    // UUT.$auto$async2sync.\cc:253:execute$10004  = 8'b00101011;
    // UUT.$auto$async2sync.\cc:253:execute$10006  = 16'b0000000000010000;
    // UUT.$auto$async2sync.\cc:253:execute$10008  = 16'b0000000000000001;
    // UUT.$auto$async2sync.\cc:253:execute$10010  = 5'b01111;
    // UUT.$auto$async2sync.\cc:253:execute$10012  = 1'b1;
    // UUT.$auto$async2sync.\cc:253:execute$10014  = 16'b0001000000000000;
    // UUT.$auto$async2sync.\cc:253:execute$10016  = 16'b0000111111111011;
    // UUT.$auto$async2sync.\cc:253:execute$10018  = 8'b10000000;
    // UUT.$auto$async2sync.\cc:253:execute$10020  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$10022  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$10024  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$10026  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$10028  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$10030  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$10032  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$10034  = 2'b00;
    // UUT.$auto$async2sync.\cc:253:execute$10036  = 2'b00;
    // UUT.$auto$async2sync.\cc:253:execute$10038  = 2'b00;
    // UUT.$auto$async2sync.\cc:253:execute$10040  = 2'b10;
    // UUT.$auto$async2sync.\cc:253:execute$10042  = 2'b01;
    // UUT.$auto$async2sync.\cc:253:execute$10044  = 2'b01;
    // UUT.$auto$async2sync.\cc:253:execute$10046  = 2'b01;
    // UUT.$auto$async2sync.\cc:253:execute$10048  = 2'b00;
    // UUT.$auto$async2sync.\cc:253:execute$10050  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$10052  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$10054  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$10056  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$10058  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$10060  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$10062  = 8'b00000111;
    // UUT.$auto$async2sync.\cc:253:execute$10064  = 8'b01111111;
    // UUT.$auto$async2sync.\cc:253:execute$10066  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$10068  = 7'b0101000;
    // UUT.$auto$async2sync.\cc:253:execute$10070  = 32'b00110010110010010000000001001010;
    // UUT.$auto$async2sync.\cc:253:execute$10072  = 8'b11000000;
    // UUT.$auto$async2sync.\cc:253:execute$10074  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$10076  = 1'b1;
    // UUT.$auto$async2sync.\cc:253:execute$10078  = 7'b1101001;
    // UUT.$auto$async2sync.\cc:253:execute$10080  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$10082  = 3'b110;
    // UUT.$auto$async2sync.\cc:253:execute$10084  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$10086  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$10088  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$10090  = 3'b111;
    // UUT.$auto$async2sync.\cc:253:execute$10092  = 3'b100;
    // UUT.$auto$async2sync.\cc:253:execute$10094  = 10'b0000000100;
    // UUT.$auto$async2sync.\cc:253:execute$10096  = 2'b01;
    // UUT.$auto$async2sync.\cc:253:execute$10098  = 7'b0101001;
    // UUT.$auto$async2sync.\cc:253:execute$10100  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$10102  = 16'b0110000100100011;
    // UUT.$auto$async2sync.\cc:253:execute$10104  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$10106  = 1'b1;
    // UUT.$auto$async2sync.\cc:253:execute$10108  = 8'b01001001;
    // UUT.$auto$async2sync.\cc:253:execute$10110  = 16'b0110000100100011;
    // UUT.$auto$async2sync.\cc:253:execute$10112  = 7'b0010001;
    // UUT.$auto$async2sync.\cc:253:execute$10114  = 8'b00011000;
    // UUT.$auto$async2sync.\cc:253:execute$10116  = 8'b00000011;
    // UUT.$auto$async2sync.\cc:253:execute$10118  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$10120  = 2'b10;
    // UUT.$auto$async2sync.\cc:253:execute$10122  = 8'b00000001;
    // UUT.$auto$async2sync.\cc:253:execute$10124  = 12'b000000000000;
    // UUT.$auto$async2sync.\cc:253:execute$10126  = 1'b1;
    // UUT.$auto$async2sync.\cc:253:execute$10128  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$10130  = 3'b111;
    // UUT.$auto$async2sync.\cc:253:execute$10132  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$10134  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$10136  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$10138  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$10140  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$10142  = 8'b01001010;
    // UUT.$auto$async2sync.\cc:253:execute$10144  = 8'b00000000;
    // UUT.$auto$async2sync.\cc:253:execute$10146  = 8'b11001001;
    // UUT.$auto$async2sync.\cc:253:execute$10148  = 8'b11011000;
    // UUT.$auto$async2sync.\cc:253:execute$10150  = 3'b110;
    // UUT.$auto$async2sync.\cc:253:execute$10152  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$10154  = 3'b111;
    // UUT.$auto$async2sync.\cc:253:execute$10156  = 1'b1;
    // UUT.$auto$async2sync.\cc:253:execute$10158  = 8'b11111110;
    // UUT.$auto$async2sync.\cc:253:execute$10160  = 1'b1;
    // UUT.$auto$async2sync.\cc:253:execute$10162  = 1'b1;
    // UUT.$auto$async2sync.\cc:253:execute$10164  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$9986  = 1'b1;
    // UUT.$auto$async2sync.\cc:253:execute$9988  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$9990  = 8'b10000000;
    // UUT.$auto$async2sync.\cc:253:execute$9992  = 8'b00001000;
    // UUT.$auto$async2sync.\cc:253:execute$9994  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$9996  = 1'b0;
    // UUT.$auto$async2sync.\cc:253:execute$9998  = 1'b1;
    UUT.dut.u_core.f_past_halt_err = 1'b1;
    UUT.dut.u_core.f_past_start = 1'b0;
    UUT.dut.u_core.f_past_trip = 1'b1;
    UUT.dut.u_core.f_pv_wd = 1'b0;
    UUT.past_cfg = 1'b1;
    UUT.past_rst = 1'b1;
    UUT.rst_cnt = 2'b11;
    UUT.dut.u_core.g_ff_store.u_progmem.mem[7'b1101001] = 32'b00010001111100000111111101010000;
    UUT.dut.u_core.g_ff_store.u_progmem.mem[7'b0101001] = 32'b00111000000000000000010000000011;
    UUT.dut.u_core.g_ff_store.u_progmem.mem[7'b0101010] = 32'b00001001110111000011011111011101;
    UUT.dut.u_core.g_ff_store.u_progmem.mem[7'b0101011] = 32'b00000001111100000000010011010000;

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
