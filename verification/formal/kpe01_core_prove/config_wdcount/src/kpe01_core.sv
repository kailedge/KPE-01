`default_nettype none
// KPE-01 Rev 0.3 core: ISA v3.
//
// Changes from Rev 0.2 (see docs/rev0.2-defects.md for the defect list):
//   * ISA v3: ALU register-register (opcode 12), ALU register-immediate
//     (opcode 13) and a runtime watchdog load (opcode 14).
//   * The watchdog is now a loaded 16-bit limit and counts only cycles spent
//     in FETCH/EXEC. WAIT and WAIT_EDGE are blocking states bounded by the ISA
//     itself, so a long protocol wait no longer trips the watchdog.
//   * prog_valid_words is latched at start. A running program's bounds can no
//     longer be changed by a host that is still driving the port.
//   * Program words are accepted in both stopped states (S_STOP and S_HALT).
//     Rev 0.2 only accepted writes in S_STOP, so a halted or faulted core
//     could not be reprogrammed without a full reset.
module kpe01_core #(
  parameter int unsigned PROGRAM_DEPTH  = 128,
  // 0: flip-flop store with an asynchronous read, one fetch state.
  // 1: IHP SRAM macro, which has a two-cycle synchronous read, so the core
  //    spends one extra state (S_FETCH2) before executing. This is a real
  //    switch, not a cost probe: the directed suite runs against both.
  parameter bit          USE_SRAM       = 1'b0,
  parameter logic [15:0] WATCHDOG_INIT  = kpe01_pkg::WDOG_DEFAULT,
  parameter int unsigned PC_WIDTH       = $clog2(PROGRAM_DEPTH)
) (
  input  logic clk,
  input  logic rst_n,

  // Host program-memory port.
  input  logic                              prog_we,
  input  logic [PC_WIDTH-1:0]               prog_addr,
  input  logic [31:0]                       prog_wdata,
  input  logic [$clog2(PROGRAM_DEPTH+1)-1:0] prog_valid_words,
  input  logic                              prog_start,
  // Host read port. The program store keeps a single read port; the loader
  // muxes the read address while the core is stopped, so exposing readback
  // costs one multiplexer rather than a second read port.
  input  logic                              prog_rsel,
  input  logic [PC_WIDTH-1:0]               prog_raddr,
  output logic [31:0]                       prog_rdata,

  // Pin interface.
  input  logic [7:0] pins_in,
  output logic [7:0] pins_out,
  input  logic [7:0] bidir_in,
  output logic [7:0] bidir_out,
  output logic [7:0] bidir_oe,
  // Which pads are in open-drain mode. This is design information, not a debug
  // signal: the top masks the pad outputs with it so that an open-drain pad can
  // never drive a line high, even if it was left holding a one when the mode
  // changed. The model tracks it too, so the differential suite compares it.
  output logic [7:0] bidir_open_drain,

  // Observation outputs.
`ifdef KPE_DEBUG_PORTS
  output logic [PC_WIDTH-1:0] debug_pc,
  output logic [2:0]          debug_state,
  output logic [63:0]         debug_regs,
  output logic [15:0]         debug_watchdog,
  // The latched image size. Exposed because it is what the fetch stage actually
  // compares against, and a monitor that watched the input instead would be
  // checking a different number the moment the input changes.
  output logic [7:0]          debug_valid_words,
  // The zero flag is architectural state that the model also tracks, so the
  // differential suite compares it. Exposed in debug builds only.
  output logic                z_flag,
`endif
  output logic                halted,
  output logic                error
);
  localparam logic [7:0] DEPTH8 = PROGRAM_DEPTH[7:0];
`ifndef KPE_DEBUG_PORTS
  logic z_flag;
`endif
  // Open-drain state is exactly bidir_mode == PM_OPEN_DRAIN, so it is derived
  // rather than kept as a second copy that could drift.
  typedef enum logic [2:0] {
    S_STOP = 3'd0, S_FETCH = 3'd1, S_EXEC = 3'd2,
    S_WAIT = 3'd3, S_EDGE  = 3'd4, S_HALT = 3'd5,
    S_FETCH2 = 3'd6   // only entered when USE_SRAM is set
  } state_t;

  state_t state;

  logic [31:0] instr;
  logic [5:0]  opcode;
  logic [4:0]  field_a;      // [25:21]: pin index or ALU source register
  logic [4:0]  field_b;      // [20:16]: destination register
  logic [4:0]  alu_op;       // [15:11]
  logic [2:0]  alu_rs2;      // [10:8]
  logic [15:0] imm;          // [15:0]
  logic [7:0]  imm8;         // [7:0]

  logic [7:0]  regs [0:7];
  logic [7:0]  pins_sync1, pins_sync2, pins_prev;
  logic [7:0]  bidir_sync1, bidir_sync2, bidir_prev;
  logic [1:0]  bidir_mode [0:7];

  logic [PC_WIDTH-1:0]              pc;
  logic [$clog2(PROGRAM_DEPTH+1)-1:0] valid_words_q;
  logic [15:0] wait_count;
  logic [15:0] edge_timeout;
  logic [4:0]  edge_pin_latched;
  logic        edge_rising_latched;
  logic [15:0] wd_limit;
  logic [15:0] wd_count;

  logic [31:0] mem_rdata;
  logic        mem_we;

  logic [7:0]  selected_inputs, previous_inputs;
  logic        edge_seen;
  logic        alu_legal;
  logic [7:0]  alu_a, alu_b, alu_y;
  logic        in_progress;
  logic        wd_trip;
  logic        br_take;
  assign br_take = (opcode == kpe01_pkg::OP_BRANCH_Z) ? z_flag : ~z_flag;

  // Open-drain state is exactly bidir_mode == PM_OPEN_DRAIN, so it is derived
  // rather than kept as a second copy that could drift. It is driven in every
  // build because the top masks the pad outputs with it.
  genvar gi;
  generate for (gi = 0; gi < 8; gi = gi + 1) begin : g_od
    assign bidir_open_drain[gi] = (bidir_mode[gi] == kpe01_pkg::PM_OPEN_DRAIN);
  end endgenerate

`ifdef KPE_DEBUG_PORTS
  assign debug_pc      = pc;
  // debug_state reports architectural state. S_FETCH2 is a pipeline wait for the
  // SRAM macro's synchronous read, not something a program can observe, so it is
  // reported as S_FETCH. That keeps the differential comparison against the
  // reference model exact rather than having to exclude the field.
  assign debug_state   = (state == S_FETCH2) ? S_FETCH : state;
  assign debug_valid_words = valid_words_q;
  assign debug_regs    = {regs[7], regs[6], regs[5], regs[4],
                          regs[3], regs[2], regs[1], regs[0]};
  assign debug_watchdog = wd_count;
`endif

  // ---- Program store. Writes land only while execution is stopped.
  assign mem_we = prog_we && (state == S_STOP || state == S_HALT);

  logic [PC_WIDTH-1:0] mem_raddr;
  assign mem_raddr = prog_rsel ? prog_raddr : pc;

  generate
    if (!USE_SRAM) begin : g_ff_store
      kpe01_progmem_ff #(.DEPTH(PROGRAM_DEPTH), .WIDTH(32)) u_progmem (
        .clk   (clk),
        .we    (mem_we),
        .waddr (prog_addr),
        .wdata (prog_wdata),
        .raddr (mem_raddr),
        .rdata (mem_rdata)
      );
    end else begin : g_sram_store
      logic mem_re;
      assign mem_re = (state == S_FETCH) || (state == S_FETCH2) || prog_rsel;
      // The macro is 256 words deep, so the address is zero-extended. Its read
      // data arrives one cycle after the address, which is what S_FETCH2 waits
      // for.
      kpe01_progmem_sram u_progmem (
        .clk   (clk),
        .we    (mem_we),
        .waddr ({1'b0, prog_addr}),
        .wdata (prog_wdata),
        .re    (mem_re),
        .raddr ({1'b0, mem_raddr}),
        .rdata (mem_rdata)
      );
    end
  endgenerate

  assign prog_rdata = mem_rdata;

  assign instr   = ({1'b0, pc} < valid_words_q) ? mem_rdata : 32'hFFFF_FFFF;
  assign opcode  = instr[31:26];
  assign field_a = instr[25:21];
  assign field_b = instr[20:16];
  assign alu_op  = instr[15:11];
  assign alu_rs2 = instr[10:8];
  assign imm     = instr[15:0];
  assign imm8    = instr[7:0];

  // ---- Input synchronizers (two stages) plus the previous-level register
  // that turns an input transition into a one-cycle pulse.
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      pins_sync1  <= '0; pins_sync2  <= '0; pins_prev  <= '0;
      bidir_sync1 <= '0; bidir_sync2 <= '0; bidir_prev <= '0;
    end else begin
      pins_sync1  <= pins_in;
      pins_sync2  <= pins_sync1;
      pins_prev   <= pins_sync2;
      bidir_sync1 <= bidir_in;
      bidir_sync2 <= bidir_sync1;
      bidir_prev  <= bidir_sync2;
    end
  end

  // ---- Edge detector. While in S_EDGE the latched pin is watched every cycle,
  // so any transition that reaches the second synchronizer stage during the
  // wait is seen. The pulse exists for exactly one cycle.
  logic [4:0] watch_pin;
  logic       watch_rising;
  assign watch_pin    = (state == S_EDGE) ? edge_pin_latched : field_a;
  assign watch_rising = (state == S_EDGE) ? edge_rising_latched : imm[0];

  always_comb begin
    if (watch_pin < 5'd8) begin
      selected_inputs = pins_sync2;
      previous_inputs = pins_prev;
    end else begin
      selected_inputs = bidir_sync2;
      previous_inputs = bidir_prev;
    end
    edge_seen = 1'b0;
    if (watch_pin < 5'd16) begin
      if (watch_rising)
        edge_seen = selected_inputs[watch_pin[2:0]] & ~previous_inputs[watch_pin[2:0]];
      else
        edge_seen = ~selected_inputs[watch_pin[2:0]] & previous_inputs[watch_pin[2:0]];
    end
  end

  // ---- ALU.
  assign alu_a = (field_a < 5'd8) ? regs[field_a[2:0]] : 8'h00;
  assign alu_b = (opcode == kpe01_pkg::OP_ALU_RI) ? imm8 : regs[alu_rs2];

  kpe01_alu u_alu (.op(alu_op), .a(alu_a), .b(alu_b), .y(alu_y), .legal(alu_legal));

  // ---- Watchdog. Counts only cycles the sequencer actually spends advancing
  // the program. Blocking waits are excluded by design.
  assign in_progress = (state == S_FETCH) || (state == S_FETCH2) || (state == S_EXEC);
  assign wd_trip     = in_progress && (wd_limit != 16'd0) && (wd_count >= (wd_limit - 16'd1));

  // ---- Sequencer.
  integer k;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      pc                 <= '0;
      valid_words_q      <= '0;
      pins_out           <= '0;
      bidir_out          <= '0;
      bidir_oe           <= '0;
      for (k = 0; k < 8; k = k + 1) begin
        regs[k]       <= 8'h00;
        bidir_mode[k] <= kpe01_pkg::PM_INPUT;
      end
      wait_count         <= 16'd0;
      edge_timeout       <= 16'd0;
      edge_pin_latched   <= 5'd0;
      edge_rising_latched <= 1'b0;
      wd_limit           <= WATCHDOG_INIT;
      wd_count           <= 16'd0;
      halted             <= 1'b1;
      error              <= 1'b0;
      z_flag             <= 1'b0;
      state              <= S_STOP;
    end else if (wd_trip) begin
      error  <= 1'b1;
      halted <= 1'b1;
      state  <= S_HALT;
    end else if (prog_start && (state == S_STOP || state == S_HALT)) begin
      if (prog_valid_words == 8'd0 || prog_valid_words > DEPTH8) begin
        error  <= 1'b1;
        halted <= 1'b1;
        state  <= S_HALT;
      end else begin
        pc             <= '0;
        valid_words_q  <= prog_valid_words;
        wd_count       <= 16'd0;
        wait_count     <= 16'd0;
        edge_timeout   <= 16'd0;
        halted         <= 1'b0;
        error          <= 1'b0;
        z_flag         <= 1'b0;
        state          <= S_FETCH;
      end
    end else begin
      if (in_progress && wd_limit != 16'd0)
        wd_count <= wd_count + 16'd1;

      case (state)
        S_STOP: begin end

        S_FETCH: begin
          if ({1'b0, pc} >= valid_words_q) begin
            error <= 1'b1; halted <= 1'b1; state <= S_HALT;
          end else if (USE_SRAM) begin
            state <= S_FETCH2;      // wait for the macro's synchronous read
          end else begin
            state <= S_EXEC;
          end
        end

        S_FETCH2: begin
          state <= S_EXEC;
        end

        S_EXEC: begin
          case (opcode)
            kpe01_pkg::OP_NOP: begin
              pc <= pc + 1'b1; state <= S_FETCH;
            end

            kpe01_pkg::OP_WAIT: begin
              wait_count <= (imm == 16'd0) ? 16'd1 : imm;
              pc <= pc + 1'b1; state <= S_WAIT;
            end

            kpe01_pkg::OP_DRIVE: begin
              if (field_a < 5'd8) begin
                pins_out[field_a[2:0]] <= imm[0];
                pc <= pc + 1'b1; state <= S_FETCH;
              end else if (field_a < 5'd16) begin
                if (bidir_mode[field_a[2:0]] == kpe01_pkg::PM_INPUT) begin
                  error <= 1'b1; halted <= 1'b1; state <= S_HALT;
                end else if (bidir_mode[field_a[2:0]] == kpe01_pkg::PM_OPEN_DRAIN) begin
                  bidir_out[field_a[2:0]]        <= 1'b0;
                  bidir_oe[field_a[2:0]]         <= ~imm[0];
                  pc <= pc + 1'b1; state <= S_FETCH;
                end else if (bidir_mode[field_a[2:0]] == kpe01_pkg::PM_PUSH_PULL) begin
                  bidir_out[field_a[2:0]]        <= imm[0];
                  bidir_oe[field_a[2:0]]         <= 1'b1;
                  pc <= pc + 1'b1; state <= S_FETCH;
                end
              end else begin
                error <= 1'b1; halted <= 1'b1; state <= S_HALT;
              end
            end

            kpe01_pkg::OP_SAMPLE: begin
              if (field_a < 5'd16 && field_b < 5'd8) begin
                regs[field_b[2:0]][0] <= (field_a < 5'd8)
                                         ? pins_sync2[field_a[2:0]]
                                         : bidir_sync2[field_a[2:0]];
                pc <= pc + 1'b1; state <= S_FETCH;
              end else begin
                error <= 1'b1; halted <= 1'b1; state <= S_HALT;
              end
            end

            kpe01_pkg::OP_BRANCH: begin
              if (imm < {8'h00, valid_words_q}) begin
                pc <= imm[PC_WIDTH-1:0]; state <= S_FETCH;
              end else begin
                error <= 1'b1; halted <= 1'b1; state <= S_HALT;
              end
            end

            kpe01_pkg::OP_CMP: begin
              if (field_b < 5'd8) begin
                z_flag <= (regs[field_b[2:0]] == imm8);
                pc <= pc + 1'b1; state <= S_FETCH;
              end else begin
                error <= 1'b1; halted <= 1'b1; state <= S_HALT;
              end
            end

            kpe01_pkg::OP_HALT: begin
              halted <= 1'b1; state <= S_HALT;
            end

            kpe01_pkg::OP_SET: begin
              if (field_b < 5'd8) begin
                regs[field_b[2:0]] <= imm8;
                pc <= pc + 1'b1; state <= S_FETCH;
              end else begin
                error <= 1'b1; halted <= 1'b1; state <= S_HALT;
              end
            end

            kpe01_pkg::OP_BRANCH_Z, kpe01_pkg::OP_BRANCH_NZ: begin
              if (br_take) begin
                if (imm < {8'h00, valid_words_q}) begin
                  pc <= imm[PC_WIDTH-1:0]; state <= S_FETCH;
                end else begin
                  error <= 1'b1; halted <= 1'b1; state <= S_HALT;
                end
              end else begin
                pc <= pc + 1'b1; state <= S_FETCH;
              end
            end

            kpe01_pkg::OP_WAIT_EDGE: begin
              if (field_a < 5'd16) begin
                edge_timeout        <= {1'b0, imm[15:1]};
                edge_pin_latched    <= field_a;
                edge_rising_latched <= imm[0];
                pc <= pc + 1'b1; state <= S_EDGE;
              end else begin
                error <= 1'b1; halted <= 1'b1; state <= S_HALT;
              end
            end

            kpe01_pkg::OP_PIN_MODE: begin
              if (field_a < 5'd8 && imm[1:0] <= kpe01_pkg::PM_OPEN_DRAIN) begin
                bidir_mode[field_a[2:0]]       <= imm[1:0];
                if (imm[1:0] == kpe01_pkg::PM_INPUT) bidir_oe[field_a[2:0]] <= 1'b0;
                pc <= pc + 1'b1; state <= S_FETCH;
              end else begin
                error <= 1'b1; halted <= 1'b1; state <= S_HALT;
              end
            end

            // ISA v3: register-register ALU. Reserved bits [7:0] must be zero.
            kpe01_pkg::OP_ALU_RR: begin
              // alu_rs2 is three bits wide, so every value it can hold is a
              // legal register number; only the reserved low byte is checked.
              if (field_a < 5'd8 && field_b < 5'd8 &&
                  alu_legal && imm8 == 8'h00) begin
                regs[field_b[2:0]] <= alu_y;
                z_flag             <= (alu_y == 8'h00);
                pc <= pc + 1'b1; state <= S_FETCH;
              end else begin
                error <= 1'b1; halted <= 1'b1; state <= S_HALT;
              end
            end

            // ISA v3: register-immediate ALU. Reserved bits [10:8] must be zero.
            kpe01_pkg::OP_ALU_RI: begin
              if (field_a < 5'd8 && field_b < 5'd8 && alu_legal && alu_rs2 == 3'd0) begin
                regs[field_b[2:0]] <= alu_y;
                z_flag             <= (alu_y == 8'h00);
                pc <= pc + 1'b1; state <= S_FETCH;
              end else begin
                error <= 1'b1; halted <= 1'b1; state <= S_HALT;
              end
            end

            // ISA v3: load the watchdog limit. Reserved bits [25:16] must be zero.
            kpe01_pkg::OP_WDOG: begin
              if (field_a == 5'd0 && field_b == 5'd0) begin
                wd_limit <= imm;
                wd_count <= 16'd0;
                pc <= pc + 1'b1; state <= S_FETCH;
              end else begin
                error <= 1'b1; halted <= 1'b1; state <= S_HALT;
              end
            end

            default: begin
              error <= 1'b1; halted <= 1'b1; state <= S_HALT;
            end
          endcase
        end

        S_WAIT: begin
          if (wait_count <= 16'd1) begin
            wait_count <= 16'd0; state <= S_FETCH;
          end else begin
            wait_count <= wait_count - 16'd1;
          end
        end

        S_EDGE: begin
          if (edge_seen) begin
            z_flag <= 1'b0; edge_timeout <= 16'd0; state <= S_FETCH;
          end else if (edge_timeout != 16'd0) begin
            if (edge_timeout == 16'd1) begin
              edge_timeout <= 16'd0; z_flag <= 1'b1; state <= S_FETCH;
            end else begin
              edge_timeout <= edge_timeout - 16'd1;
            end
          end
        end

        S_HALT: begin
          halted <= 1'b1;
        end

        default: begin
          error <= 1'b1; halted <= 1'b1; state <= S_HALT;
        end
      endcase
    end
  end
`ifdef FORMAL
  // ---- Formal-only properties (never synthesised). They live here, next to the
  // trip signal they talk about, so the property is about the sequencer's own
  // response to a real expiry instead of a reconstruction of it in a harness.
  logic f_pv_wd;
  initial f_pv_wd = 1'b0;
  always @(posedge clk) f_pv_wd <= 1'b1;

  logic f_past_trip, f_past_halt_err, f_past_start, f_past_inprog;
  logic [15:0] f_past_wdcnt;
  initial begin
    f_past_trip     = 1'b0;
    f_past_halt_err = 1'b0;
    f_past_start    = 1'b0;
    f_past_inprog   = 1'b0;
    f_past_wdcnt    = 16'd0;
  end
  always @(posedge clk) begin
    f_past_trip     <= wd_trip;
    f_past_halt_err <= (state == S_HALT) && error;
    f_past_start    <= prog_start;
    f_past_inprog   <= in_progress;
    f_past_wdcnt    <= wd_count;
  end

  // The past-value registers below are only meaningful after two clock edges,
  // the same reason the harnesses wait for f_past_valid: before that they hold
  // their initial values rather than a real history.
  logic f_pv_wd2;
  initial f_pv_wd2 = 1'b0;
  always @(posedge clk) f_pv_wd2 <= f_pv_wd;

  always @(posedge clk) if (rst_n && f_pv_wd2) begin
    // 7. A watchdog expiry stops the core, raises the error flag and lands in
    //    S_HALT. No other state may be entered in the cycle after a trip.
    a_wd_expiry_halts: assert (!f_past_trip || (halted && error && state == S_HALT));

    // 8. The halt an expiry caused is held: with no start pulse in between, the
    //    core stays halted and keeps the error flag. A watchdog stop that
    //    quietly resumed would defeat the point of having one.
    a_wd_halt_held: assert (!(f_past_halt_err && !f_past_start) || (halted && error));

    // Non-vacuity. Without a cover, 7 and 8 could hold simply because no expiry
    // is ever reachable, which would make them say nothing about a real trip.
    // This cover is reached in both configurations that are run: the shipping
    // default (config.sby, depth 30) and WATCHDOG_INIT=4 (config_wd.sby), each
    // at step 7. Which write set the limit in a given trace is not established
    // here; the properties are about the response to a trip, however it arose.
    c_wd_expiry: cover (wd_trip);

    // A trip reached after the counter actually counted, not only by a program
    // writing a limit of 1 (which trips at count 0, since the condition is
    // wd_count >= wd_limit-1). This is the non-vacuity case that matters.
    c_wd_expiry_after_counting: cover (wd_trip && wd_count != 16'd0);

    // UNRESOLVED. Fails at step 6 in both configurations. Kept out of the
    // passing suite and preserved in /downloads/kpe01-formal-evidence with its
    // witness. It is not disproved and it is not established as a modelling
    // artifact: the dumped values at every step inspected satisfy it, so the
    // witness and the assertion disagree somewhere not yet found.
    a_wd_count_only_in_progress: assert (!(f_past_inprog || f_past_start) ||
                                          wd_count == f_past_wdcnt);
  end
`endif

endmodule

`default_nettype wire
