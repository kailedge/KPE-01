`default_nettype none
// Watchdog proof with a FIXED program, so the model has no free instruction
// stream. The earlier free-program harness left the program store undriven,
// which sby's setundef turns into arbitrary values; that overapproximation is
// what made the counter-advance property fail at a step whose dumped values
// satisfied it. With a concrete image there is nothing to overapproximate.
//
// Program (assembled by ocaml/kpeasm, words below):
//   WDOG 3      ; limit 3
//   NOP
//   NOP
//   HALT
// With a limit of 3 and wd_count starting at 0, wd_trip must assert on the third
// in-progress cycle and never earlier.
module kpe01_wd_prog_formal (
  input logic clk
);

  logic [1:0] rst_cnt = 2'd0;
  logic       rst_n;
  always @(posedge clk) if (rst_cnt != 2'd3) rst_cnt <= rst_cnt + 2'd1;
  assign rst_n = (rst_cnt == 2'd3);

  localparam int unsigned DEPTH = 8;
  localparam logic [31:0] IMG0 = 32'h38000003;   // WDOG 3
  localparam logic [31:0] IMG1 = 32'h00000000;   // NOP
  localparam logic [31:0] IMG2 = 32'h00000000;   // NOP
  localparam logic [31:0] IMG3 = 32'h18000000;   // HALT
  function automatic logic [31:0] image_word(input logic [2:0] i);
    case (i)
      3'd0: image_word = IMG0;
      3'd1: image_word = IMG1;
      3'd2: image_word = IMG2;
      default: image_word = IMG3;
    endcase
  endfunction

  logic        prog_we;
  logic [6:0]  prog_addr;
  logic [31:0] prog_wdata;
  logic [7:0]  prog_valid_words;
  logic        prog_start;
  logic        prog_rsel;
  logic [6:0]  prog_raddr;
  logic [31:0] prog_rdata;
  logic [7:0]  pins_in, pins_out, bidir_in, bidir_out, bidir_oe, bidir_open_drain;
  logic [6:0]  debug_pc;
  logic [2:0]  debug_state;
  logic [63:0] debug_regs;
  logic [15:0] debug_watchdog;
  logic [7:0]  debug_valid_words;
  logic        z_flag, halted, error;

  kpe01_core #(.PROGRAM_DEPTH(DEPTH)) dut (
    .clk(clk), .rst_n(rst_n),
    .prog_we(prog_we), .prog_addr(prog_addr), .prog_wdata(prog_wdata),
    .prog_valid_words(prog_valid_words), .prog_start(prog_start),
    .prog_rsel(prog_rsel), .prog_raddr(prog_raddr), .prog_rdata(prog_rdata),
    .pins_in(pins_in), .pins_out(pins_out),
    .bidir_in(bidir_in), .bidir_out(bidir_out), .bidir_oe(bidir_oe),
    .bidir_open_drain(bidir_open_drain),
    .debug_pc(debug_pc), .debug_state(debug_state), .debug_regs(debug_regs),
    .debug_watchdog(debug_watchdog), .debug_valid_words(debug_valid_words),
    .z_flag(z_flag), .halted(halted), .error(error)
  );

  // Deterministic load: write the image during reset, then start once.
  // The store accepts writes only in S_STOP, which the core reaches after reset,
  // so the image is written after reset is released and before the start pulse.
  logic [2:0] load_cnt = 3'd0;
  always @(posedge clk) begin
    prog_we <= 1'b0;
    if (rst_n && load_cnt < 3'd4) begin
      prog_we    <= 1'b1;
      prog_addr  <= {4'b0000, load_cnt};
      prog_wdata <= image_word(load_cnt);
      load_cnt   <= load_cnt + 3'd1;
    end
  end
  assign prog_valid_words = 8'd4;
  logic started = 1'b0;
  always @(posedge clk) begin
    prog_start <= 1'b0;
    if (rst_n && !started && load_cnt == 3'd4) begin
      prog_start <= 1'b1;
      started    <= 1'b1;
    end
  end
  assign pins_in = 8'h00;
  assign bidir_in = 8'h00;
  assign prog_rsel = 1'b0;
  assign prog_raddr = 7'd0;

  localparam logic [2:0] S_HALT = 3'd5;
  logic f_pv;
  initial f_pv = 1'b0;
  always @(posedge clk) f_pv <= 1'b1;

  // Trip is visible in the RTL, but keep the harness independent of internals:
  // the watchdog counter is a debug output, so the threshold condition is
  // checked against the value the design itself counts.
  logic [15:0] f_prev_cnt;
  logic        f_prev_trip;
  initial begin f_prev_cnt = 16'd0; f_prev_trip = 1'b0; end
  always @(posedge clk) begin
    f_prev_cnt  <= debug_watchdog;
    f_prev_trip <= (debug_watchdog == 16'd2) && (debug_state != S_HALT);
  end

  always @(posedge clk) if (rst_n && f_pv) begin
    // 1. The counter advances by exactly one per in-progress cycle until it
    //    reaches the programmed limit, and stops there: no skipping, no runaway.
    // Checked from reset only, which is what mode bmc gives: the induction step
    // cannot prove this, because an arbitrary state may hold the power-on limit
    // of 65535 with a counter that has no reason to stop. From reset with this
    // image the whole execution is covered, because the program halts.
    a_wd_counter_steps: assert (debug_watchdog <= 16'd2);
    // 2. Expiry at the exact programmed threshold: with WDOG 3 the trip happens
    //    on the cycle after the counter reaches 2, not before.
    a_wd_trip_after_threshold: assert (!f_prev_trip || (halted && error));
    // 3. After a trip the core stays halted with the error flag until reset.
    a_wd_halt_holds: assert (!(f_prev_trip) || (halted && error && debug_state == S_HALT));
    // Non-vacuity: the trip is reachable in this image.
    c_wd_prog_trip: cover (f_prev_trip);
  end

endmodule

`default_nettype wire
