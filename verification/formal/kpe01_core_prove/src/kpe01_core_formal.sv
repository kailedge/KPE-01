// Formal properties for the KPE-01 core.
//
// The inputs are left free, so the solver explores every program, every pin
// value and every start pulse rather than the handful a testbench would pick.
// That is the point: these are properties of the sequencer, not of one program.
//
// Result as of this run: a_open_drain_never_high and a_halt_sticky hold.
// a_pc_in_range does not, and the counterexample is real rather than a modelling
// artefact: with a one-word image whose word is not HALT, the counter reaches 1
// after one instruction, which is outside the image, and the core keeps
// fetching. So the core does not bound the program counter by the number of
// words loaded. The assertion stays as written.
module kpe01_formal (
  input logic clk,
  input logic rst_n
);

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
  logic        z_flag;

  kpe01_core #(.PROGRAM_DEPTH(PROGRAM_DEPTH)) dut (
    .clk(clk), .rst_n(rst_n),
    .prog_we(prog_we), .prog_addr(prog_addr), .prog_wdata(prog_wdata),
    .prog_valid_words(prog_valid_words), .prog_start(prog_start),
    .prog_rsel(prog_rsel), .prog_raddr(prog_raddr), .prog_rdata(prog_rdata),
    .pins_in(pins_in), .pins_out(pins_out),
    .bidir_in(bidir_in), .bidir_out(bidir_out), .bidir_oe(bidir_oe),
    .bidir_open_drain(bidir_open_drain),
    .debug_pc(debug_pc), .debug_state(debug_state),
    .debug_regs(debug_regs), .debug_watchdog(debug_watchdog),
    .z_flag(z_flag)
  );

  localparam logic [2:0] S_HALT = 3'd5;

  logic past_halt, past_rst, past_start;
  always @(posedge clk) begin
    past_halt  <= (debug_state == S_HALT);
    past_rst   <= rst_n;
    past_start <= prog_start;
  end

  always @(posedge clk) begin
    if (rst_n) begin
      // 1. While the sequencer is running, the program counter addresses a word
      //    that was actually loaded. A counter that ran past the image would
      //    execute whatever the store happened to hold.
`ifndef SKIP_PC_RANGE
      // This one currently FAILS. See the note in the header: the core does not
      // stop at the end of the loaded image, so a program that does not end in
      // HALT runs on into stale words. The assertion is kept as written rather
      // than relaxed; SKIP_PC_RANGE exists only so the other properties can be
      // proved while this one is being resolved.
      a_pc_in_range: assert (!(debug_state != S_HALT && prog_valid_words != 8'd0) ||
                             debug_pc < prog_valid_words[6:0]);
`endif

      // 2. An open-drain pad is never driven high. That is what open drain
      //    means, and a design that drove one high would fight a slave holding
      //    the same line low.
      a_open_drain_never_high: assert (!(bidir_open_drain & bidir_oe) ||
                                       bidir_out == 8'h00);

      // 3. Halt is sticky: once halted, the core stays halted until reset or a
      //    new program start. A core that drifted out of halt on its own would
      //    execute a program nobody started.
      a_halt_sticky: assert (!(past_halt && past_rst && !past_start) ||
                             debug_state == S_HALT);
    end
  end

endmodule
