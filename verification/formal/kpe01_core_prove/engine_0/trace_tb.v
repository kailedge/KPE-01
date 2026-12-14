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
  reg [0:0] PI_rst_n;
  wire [0:0] PI_clk = clock;
  kpe01_formal UUT (
    .rst_n(PI_rst_n),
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
    // UUT.$auto$async2sync.\cc:107:execute$6199  = 1'b0;
    // UUT.$auto$async2sync.\cc:116:execute$6203  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$6209  = 1'b1;
    UUT._witness_.anyinit_flatten_dut__procdff_5797 = 8'b10000000;
    UUT._witness_.anyinit_flatten_dut__procdff_5802 = 8'b10000000;
    UUT._witness_.anyinit_flatten_dut__procdff_5807 = 1'b0;
    UUT._witness_.anyinit_flatten_dut__procdff_5822 = 3'b000;
    UUT._witness_.anyinit_flatten_dut__procdff_5827 = 7'b0000000;
    UUT._witness_.anyinit_flatten_dut__procdff_5832 = 8'b00000000;
    UUT._witness_.anyinit_flatten_dut__procdff_5837 = 16'b0000000000000000;
    UUT._witness_.anyinit_flatten_dut__procdff_5842 = 16'b0000000000000000;
    UUT._witness_.anyinit_flatten_dut__procdff_5847 = 5'b00000;
    UUT._witness_.anyinit_flatten_dut__procdff_5852 = 1'b0;
    UUT._witness_.anyinit_flatten_dut__procdff_5857 = 16'b0000000000000000;
    UUT._witness_.anyinit_flatten_dut__procdff_5862 = 16'b0000000000000000;
    UUT._witness_.anyinit_flatten_dut__procdff_5872 = 8'b00000000;
    UUT._witness_.anyinit_flatten_dut__procdff_5877 = 8'b00000000;
    UUT._witness_.anyinit_flatten_dut__procdff_5882 = 8'b00000000;
    UUT._witness_.anyinit_flatten_dut__procdff_5887 = 8'b00000000;
    UUT._witness_.anyinit_flatten_dut__procdff_5892 = 8'b00000000;
    UUT._witness_.anyinit_flatten_dut__procdff_5897 = 8'b00000000;
    UUT._witness_.anyinit_flatten_dut__procdff_5902 = 8'b00000000;
    UUT._witness_.anyinit_flatten_dut__procdff_5907 = 8'b00000000;
    UUT._witness_.anyinit_flatten_dut__procdff_5912 = 2'b00;
    UUT._witness_.anyinit_flatten_dut__procdff_5917 = 2'b00;
    UUT._witness_.anyinit_flatten_dut__procdff_5922 = 2'b00;
    UUT._witness_.anyinit_flatten_dut__procdff_5927 = 2'b00;
    UUT._witness_.anyinit_flatten_dut__procdff_5932 = 2'b00;
    UUT._witness_.anyinit_flatten_dut__procdff_5937 = 2'b00;
    UUT._witness_.anyinit_flatten_dut__procdff_5942 = 2'b00;
    UUT._witness_.anyinit_flatten_dut__procdff_5947 = 2'b10;
    UUT._witness_.anyinit_flatten_dut__procdff_6087 = 8'b00000000;
    UUT._witness_.anyinit_flatten_dut__procdff_6092 = 8'b00000000;
    UUT._witness_.anyinit_flatten_dut__procdff_6097 = 8'b00000000;
    UUT._witness_.anyinit_flatten_dut__procdff_6102 = 8'b00000000;
    UUT._witness_.anyinit_flatten_dut__procdff_6107 = 8'b00000000;
    UUT._witness_.anyinit_flatten_dut__procdff_6112 = 8'b00000000;
    UUT.past_halt = 1'b0;
    UUT.past_rst = 1'b0;
    UUT.past_start = 1'b0;
    UUT.dut.g_ff_store.u_progmem.mem[7'b0000000] = 32'b00000000000000000000000000000000;

    // state 0
    PI_rst_n = 1'b1;
  end
  always @(posedge clock) begin
    // state 1
    if (cycle == 0) begin
      PI_rst_n <= 1'b0;
    end

    genclock <= cycle < 1;
    cycle <= cycle + 1;
  end
endmodule
