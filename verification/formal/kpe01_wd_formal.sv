`default_nettype none
// Formal properties for the KPE-01 core, with WATCHDOG_INIT set to 4 so a
// watchdog expiry is reachable inside a bounded run. Identical to
// kpe01_core_formal.sv apart from the module name and that parameter.
//
// The inputs are left free, so the solver explores every program, every pin
// value and every start pulse rather than the handful a testbench would pick.
// That is the point: these are properties of the sequencer, not of one program.
//
// The open-drain property lives in the top-level harness (kpe01_top.sby),
// because the mask that guarantees it is at the pins rather than in the core.
//
// History: the first version of the program-counter property said the counter
// must stay inside the image whenever the core was not halted. That failed, and
// the counterexample was a transient: the counter reaches one past the last word
// for the single cycle in which the fetch stage compares it against the image
// size and halts. The property now says what is actually required, which is that
// nothing is executed from outside the image and that running off the end stops
// the core with the error flag set. That is a sharper requirement, not a weaker
// one.
module kpe01_wd_formal (
  input logic clk
);

  // Reset is modelled rather than left free: asserted for the first three cycles
  // and then released for good. Leaving rst_n free lets the solver start the
  // design in an uninitialised state, which produces counterexamples about the
  // harness instead of the design. This is the reset contract the board and the
  // loader actually provide.
  logic [1:0] rst_cnt = 2'd0;
  logic       rst_n;
  always @(posedge clk) if (rst_cnt != 2'd3) rst_cnt <= rst_cnt + 2'd1;
  assign rst_n = (rst_cnt == 2'd3);

  localparam int unsigned PROGRAM_DEPTH = 128;

  logic        prog_we;
  logic [6:0]  prog_addr;
  logic [31:0] prog_wdata;
  logic [7:0]  prog_valid_words;
  logic        prog_start;
  logic        prog_rsel;
  logic [6:0]  prog_raddr;
  logic [31:0] prog_rdata;
  logic [7:0]  pins_in;
  logic [7:0]  pins_out;
  logic [7:0]  bidir_in;
  logic [7:0]  bidir_out;
  logic [7:0]  bidir_oe;
  logic [7:0]  bidir_open_drain;
  logic [6:0]  debug_pc;
  logic [2:0]  debug_state;
  logic [63:0] debug_regs;
  logic [15:0] debug_watchdog;
  logic [7:0]  debug_valid_words;
  logic        z_flag;
  // These were missing from the instantiation in the first version of this
  // harness, which made them implicit wires: the properties were then checking a
  // floating signal and one of them failed for that reason alone. A port left
  // off an instantiation does not error in Verilog, it silently becomes a wire.
  logic        halted;
  logic        error;

  kpe01_core #(.PROGRAM_DEPTH(PROGRAM_DEPTH), .WATCHDOG_INIT(16'd4)) dut (
    .clk(clk), .rst_n(rst_n),
    .prog_we(prog_we), .prog_addr(prog_addr), .prog_wdata(prog_wdata),
    .prog_valid_words(prog_valid_words), .prog_start(prog_start),
    .prog_rsel(prog_rsel), .prog_raddr(prog_raddr), .prog_rdata(prog_rdata),
    .pins_in(pins_in), .pins_out(pins_out),
    .bidir_in(bidir_in), .bidir_out(bidir_out), .bidir_oe(bidir_oe),
    .bidir_open_drain(bidir_open_drain),
    .debug_pc(debug_pc), .debug_state(debug_state),
    .debug_regs(debug_regs), .debug_watchdog(debug_watchdog),
    .debug_valid_words(debug_valid_words),
    .z_flag(z_flag),
    .halted(halted), .error(error)
  );

  localparam logic [2:0] S_HALT = 3'd5;
  localparam logic [2:0] S_EXEC = 3'd2;
  localparam logic [2:0] S_FETCH = 3'd1;

  logic past_halt, past_rst, past_start, past_runoff, past2_rst;
  logic [7:0] past_valid_words;
  logic [2:0] past_state;
  // Standard formal guard: the first cycle of a formal run has no meaningful
  // history, and asserting into that X state produces a counterexample about the
  // harness rather than the design.
  logic f_past_valid;
  initial f_past_valid = 1'b0;
  always @(posedge clk) f_past_valid <= 1'b1;
  // Defined initial values: without them the first step compares against X and
  // the solver reports a failure that is about the harness, not the design.
  initial begin
    past_halt = 1'b0;
    past_rst  = 1'b0;
    past_start = 1'b0;
    past_runoff = 1'b0;
    past2_rst = 1'b0;
    past_valid_words = 8'd0;
    past_state = 3'd0;
  end
  always @(posedge clk) begin
    past_halt  <= (debug_state == S_HALT);
    past_rst   <= rst_n;
    past_start <= prog_start;
    // A fetch issued at or past the end of the image. The next cycle must stop
    // the core with the error flag set.
    past_runoff <= (debug_state == S_FETCH) && ({1'b0, debug_pc} >= debug_valid_words);
    past2_rst   <= past_rst;
    past_valid_words <= prog_valid_words;
    past_state  <= debug_state;
  end

  always @(posedge clk) begin
    if (rst_n && f_past_valid && past_rst) begin
      if (past_state != S_STOP && past_state != S_HALT)
        assume (prog_valid_words == past_valid_words);
    end
  end

  always @(posedge clk) begin
    if (rst_n && f_past_valid && past_rst) begin
      // 1. While the sequencer is running, the program counter addresses a word
      //    that was actually loaded. A counter that ran past the image would
      //    execute whatever the store happened to hold.
      // 1a. No instruction is ever EXECUTED from outside the loaded image.
      //     The comparison is 8 bits wide on both sides: the image can be the
      //     full 128 words, and truncating the size to 7 bits turns 128 into 0,
      //     which made this assertion fail for a reason that had nothing to do
      //     with the design. The
      //     program counter itself may reach one past the last word for the
      //     single cycle in which the fetch stage notices, and that transient is
      //     deliberate: it is how the core detects the end. What must never
      //     happen is executing an instruction from unwritten memory, so the
      //     property is stated on the execute state rather than on the counter.
      a_no_exec_outside_image: assert (debug_state != S_EXEC ||
                                       {1'b0, debug_pc} < debug_valid_words);

      // 1b. Running off the end stops the core and raises the error flag. This
      //     is the other half of the requirement: not executing stale words is
      //     only useful if the core actually stops.
      a_runoff_halts: assert (!(past_runoff && past_rst) || (halted && error));

      // 3. Halt is sticky: once halted, the core stays halted until reset or a
      //    new program start. A core that drifted out of halt on its own would
      //    execute a program nobody started.
      a_halt_sticky: assert (!(past_halt && past_rst && !past_start) ||
                             debug_state == S_HALT);

      // 4. An error always stops the core. An error flag that could sit raised
      //    while the core kept running would let a fault go unnoticed.
      a_error_implies_halted: assert (!error || halted);
    end
  end

endmodule

`default_nettype wire
