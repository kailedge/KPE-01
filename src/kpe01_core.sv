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
  // 1: IHP SRAM macro with cycle-exact prefetch (issues next PC on the clock
  //    entering S_FETCH so S_FETCH2 is avoided and timing matches USE_SRAM=0).
  parameter bit          USE_SRAM       = 1'b0,
  // Rev 0.5 optional subsystems (docs/rev0.5-design-note.md). Default 0 keeps
  // Rev 0.4 behaviour and area unchanged.
  parameter bit          ENABLE_TIMER   = 1'b0,
  parameter bit          ENABLE_EVENT   = 1'b0,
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
  logic core_stopped;
  assign core_stopped = (state == S_STOP || state == S_HALT);
  assign mem_we       = prog_we && core_stopped;

  logic [PC_WIDTH-1:0] mem_raddr;

  generate
    if (!USE_SRAM) begin : g_ff_store
      // Keep the async read-address mux one level deep (kpe01_loader only
      // asserts prog_rsel while stopped in cfg_mode). Gating prog_rsel with
      // core_stopped put the FSM in series with the 128x32 read mux, causing
      // ABC to shatter 183 mux4_1 cells (+1,597 gates, +2.55 ns delay,
      // 9.4x initial overflow, GRT-0116) in CI run 51830123847.
      assign mem_raddr = prog_rsel ? prog_raddr : pc;
      kpe01_progmem_ff #(.DEPTH(PROGRAM_DEPTH), .WIDTH(32)) u_progmem (
        .clk   (clk),
        .we    (mem_we),
        .waddr (prog_addr),
        .wdata (prog_wdata),
        .raddr (mem_raddr),
        .rdata (mem_rdata)
      );
    end else begin : g_sram_store
      // Cycle-exact prefetch: present the next PC on the clock edge entering
      // S_FETCH so the synchronous read data is already valid in S_FETCH and
      // held through S_EXEC with zero S_FETCH2 wait cycle.
      logic [PC_WIDTH-1:0] sram_raddr;
      logic                mem_re;
      always_comb begin
        mem_re     = 1'b1;
        sram_raddr = pc;
        if (core_stopped) begin
          sram_raddr = prog_start ? '0 : prog_raddr;
          mem_re     = prog_start || prog_rsel;
        end else if (state == S_EXEC) begin
          case (opcode)
            kpe01_pkg::OP_BRANCH: sram_raddr = imm[PC_WIDTH-1:0];
            kpe01_pkg::OP_BRANCH_Z,
            kpe01_pkg::OP_BRANCH_NZ: sram_raddr = br_take ? imm[PC_WIDTH-1:0] : (pc + 1'b1);
            kpe01_pkg::OP_HALT: sram_raddr = pc;
            default: sram_raddr = pc + 1'b1;
          endcase
        end
      end
      assign mem_raddr = sram_raddr;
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

  // ---- Rev 0.5 optional Hardware Timer (ENABLE_TIMER=1) -----------------
  // Independent 16-bit free-running counter + compare + sticky match bit.
  // Ticks on every clock regardless of sequencer state (WAIT/EDGE/HALT).
  logic        tmr_we, tmr_whi, tmr_stat_rd;
  logic [7:0]  tmr_wdata;
  logic [15:0] tmr_count;
  logic        tmr_match;

  assign tmr_we      = ENABLE_TIMER && !wd_trip && (state == S_EXEC) &&
                       (opcode == kpe01_pkg::OP_TCMP) &&
                       (field_a < 5'd8) && (field_b == 5'd0) && (imm[15:1] == 15'd0);
  assign tmr_whi     = imm[0];
  assign tmr_wdata   = (field_a < 5'd8) ? regs[field_a[2:0]] : 8'h00;
  assign tmr_stat_rd = ENABLE_TIMER && !wd_trip && (state == S_EXEC) &&
                       (opcode == kpe01_pkg::OP_TSTAT) &&
                       (field_a == 5'd0) && (field_b < 5'd8) && (imm == 16'd0);

  generate
    if (ENABLE_TIMER) begin : g_timer
      logic [15:0] tmr_cmp;
      logic        tmr_armed;
      always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
          tmr_count <= 16'd0;
          tmr_cmp   <= 16'd0;
          tmr_armed <= 1'b0;
          tmr_match <= 1'b0;
        end else begin
          tmr_count <= tmr_count + 16'd1;
          if (tmr_we) begin
            if (tmr_whi) begin
              tmr_cmp   <= {tmr_wdata, tmr_cmp[7:0]};
              tmr_armed <= 1'b1;
              tmr_match <= 1'b0;
            end else begin
              tmr_cmp   <= {tmr_cmp[15:8], tmr_wdata};
            end
          end else begin
            if (tmr_stat_rd)
              tmr_match <= 1'b0;
            if (tmr_armed && ((tmr_count + 16'd1) == tmr_cmp)) begin
              tmr_match <= 1'b1;
              tmr_armed <= 1'b0;
            end
          end
        end
      end
    end else begin : g_no_timer
      assign tmr_count = 16'd0;
      assign tmr_match = 1'b0;
      wire _unused_tmr = &{1'b0, tmr_we, tmr_whi, tmr_wdata, tmr_stat_rd};
    end
  endgenerate

  // ---- Rev 0.5 optional Event Capture FIFO (ENABLE_EVENT=1) -------------
  // Watches synchronised pin levels (pins_sync2/prev, bidir_sync2/prev)
  // without altering the synchronisers or WAIT_EDGE logic. Logs transitions
  // in ascending channel order 0..15 into an 8-entry x 32-bit FIFO with a
  // free-running 24-bit timestamp. Overflow drops newest and latches ev_ovf.
  logic        ev_pop, ev_ovf_clr;
  logic [3:0]  ev_count;
  logic        ev_ovf;
  logic [31:0] ev_head;
  logic [23:0] ev_ts_shadow;
  logic [1:0]  ev_ts_idx;
  logic        ev_time_rd;

  assign ev_pop     = ENABLE_EVENT && !wd_trip && (state == S_EXEC) &&
                      (opcode == kpe01_pkg::OP_EVENT) &&
                      (field_a == 5'd0) && (field_b < 5'd8) && (imm == 16'd0);
  assign ev_ovf_clr = ENABLE_EVENT && !wd_trip && (state == S_EXEC) &&
                      (opcode == kpe01_pkg::OP_EVSTAT) &&
                      (field_a == 5'd0) && (field_b < 5'd8) && (imm[15:1] == 15'd0) && imm[0];
  assign ev_time_rd = ENABLE_EVENT && !wd_trip && (state == S_EXEC) &&
                      (opcode == kpe01_pkg::OP_ETIME) &&
                      (field_a == 5'd0) && (field_b < 5'd8) && (imm == 16'd0);

  generate
    if (ENABLE_EVENT) begin : g_event
      logic [23:0] ev_ts;
      logic [31:0] ev_fifo [0:7];
      logic [2:0]  ev_rptr, ev_wptr;
      logic [15:0] ev_now, ev_prev, ev_chg;
      logic [31:0] ev_next_fifo [0:7];
      logic [2:0]  ev_next_rptr, ev_next_wptr;
      logic [3:0]  ev_next_count;
      logic        ev_next_ovf;
      integer      ci, cfi;

      assign ev_now  = {bidir_sync2, pins_sync2};
      assign ev_prev = {bidir_prev,  pins_prev};
      assign ev_chg  = ev_now ^ ev_prev;
      assign ev_head = ev_fifo[ev_rptr];
      wire _unused_ev_rsv = &{1'b0, ev_head[7:5]};

      always_comb begin
        for (ci = 0; ci < 8; ci = ci + 1)
          ev_next_fifo[ci] = ev_fifo[ci];
        ev_next_rptr  = ev_rptr;
        ev_next_wptr  = ev_wptr;
        ev_next_count = ev_count;
        ev_next_ovf   = ev_ovf_clr ? 1'b0 : ev_ovf;

        if (ev_pop && ev_next_count != 4'd0) begin
          ev_next_rptr  = ev_next_rptr + 3'd1;
          ev_next_count = ev_next_count - 4'd1;
        end

        for (ci = 0; ci < 16; ci = ci + 1) begin
          if (ev_chg[ci]) begin
            if (ev_next_count < 4'd8) begin
              ev_next_fifo[ev_next_wptr] = {ev_ts, 3'b000, ev_now[ci], ci[3:0]};
              ev_next_wptr               = ev_next_wptr + 3'd1;
              ev_next_count              = ev_next_count + 4'd1;
            end else begin
              ev_next_ovf = 1'b1;
            end
          end
        end
      end

      always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
          ev_ts        <= 24'd0;
          ev_rptr      <= 3'd0;
          ev_wptr      <= 3'd0;
          ev_count     <= 4'd0;
          ev_ovf       <= 1'b0;
          ev_ts_shadow <= 24'd0;
          ev_ts_idx    <= 2'd0;
          for (cfi = 0; cfi < 8; cfi = cfi + 1)
            ev_fifo[cfi] <= 32'd0;
        end else begin
          ev_ts    <= ev_ts + 24'd1;
          ev_rptr  <= ev_next_rptr;
          ev_wptr  <= ev_next_wptr;
          ev_count <= ev_next_count;
          ev_ovf   <= ev_next_ovf;
          for (cfi = 0; cfi < 8; cfi = cfi + 1)
            ev_fifo[cfi] <= ev_next_fifo[cfi];
          if (ev_pop && ev_count != 4'd0) begin
            ev_ts_shadow <= ev_head[31:8];
            ev_ts_idx    <= 2'd0;
          end else if (ev_time_rd) begin
            ev_ts_idx <= (ev_ts_idx == 2'd2) ? 2'd0 : (ev_ts_idx + 2'd1);
          end
        end
      end
    end else begin : g_no_event
      assign ev_count     = 4'd0;
      assign ev_ovf       = 1'b0;
      assign ev_head      = 32'd0;
      assign ev_ts_shadow = 24'd0;
      assign ev_ts_idx    = 2'd0;
      wire _unused_ev = &{1'b0, ev_pop, ev_ovf_clr, ev_time_rd, ev_head[31:5]};
    end
  endgenerate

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
          end else begin
            // Prefetch issues the next PC before S_FETCH so USE_SRAM=1 and
            // USE_SRAM=0 both advance to S_EXEC in one cycle.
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

            // Rev 0.5 Event Capture (ENABLE_EVENT=1).
            kpe01_pkg::OP_EVENT: begin
              if (ENABLE_EVENT && field_a == 5'd0 && field_b < 5'd8 && imm == 16'd0) begin
                if (ev_count != 4'd0) begin
                  regs[field_b[2:0]] <= {3'b000, ev_head[4:0]};
                  z_flag             <= 1'b0;
                end else begin
                  z_flag             <= 1'b1;
                end
                pc <= pc + 1'b1; state <= S_FETCH;
              end else begin
                error <= 1'b1; halted <= 1'b1; state <= S_HALT;
              end
            end

            kpe01_pkg::OP_EVSTAT: begin
              if (ENABLE_EVENT && field_a == 5'd0 && field_b < 5'd8 && imm[15:1] == 15'd0) begin
                regs[field_b[2:0]] <= {3'b000, ev_count, ev_ovf};
                pc <= pc + 1'b1; state <= S_FETCH;
              end else begin
                error <= 1'b1; halted <= 1'b1; state <= S_HALT;
              end
            end

            kpe01_pkg::OP_ETIME: begin
              if (ENABLE_EVENT && field_a == 5'd0 && field_b < 5'd8 && imm == 16'd0) begin
                case (ev_ts_idx)
                  2'd0: regs[field_b[2:0]] <= ev_ts_shadow[7:0];
                  2'd1: regs[field_b[2:0]] <= ev_ts_shadow[15:8];
                  default: regs[field_b[2:0]] <= ev_ts_shadow[23:16];
                endcase
                pc <= pc + 1'b1; state <= S_FETCH;
              end else begin
                error <= 1'b1; halted <= 1'b1; state <= S_HALT;
              end
            end

            // Rev 0.5 Hardware Timer (ENABLE_TIMER=1). Never modifies z_flag.
            kpe01_pkg::OP_TMR: begin
              if (ENABLE_TIMER && field_a == 5'd0 && field_b < 5'd8 && imm[15:1] == 15'd0) begin
                regs[field_b[2:0]] <= imm[0] ? tmr_count[15:8] : tmr_count[7:0];
                pc <= pc + 1'b1; state <= S_FETCH;
              end else begin
                error <= 1'b1; halted <= 1'b1; state <= S_HALT;
              end
            end

            kpe01_pkg::OP_TCMP: begin
              if (ENABLE_TIMER && field_a < 5'd8 && field_b == 5'd0 && imm[15:1] == 15'd0) begin
                pc <= pc + 1'b1; state <= S_FETCH;
              end else begin
                error <= 1'b1; halted <= 1'b1; state <= S_HALT;
              end
            end

            kpe01_pkg::OP_TSTAT: begin
              if (ENABLE_TIMER && field_a == 5'd0 && field_b < 5'd8 && imm == 16'd0) begin
                regs[field_b[2:0]] <= {6'b000000, 1'b1, tmr_match};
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
endmodule

`default_nettype wire
