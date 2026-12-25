`default_nettype none
// KPE-01 Rev 0.4 serial program loader. Protocol: docs/loader-protocol.md.
//
// SPI mode 0, LSB first. sck is asynchronous to clk and is synchronised here.
// Every command is answered with one ACK/NAK byte; READBACK and STATUS then
// stream their payload.
//
// The program store is the staging area: the core is held stopped while the
// part is in configuration mode, so a LOAD cannot disturb a running program.
// COMMIT walks the store, checks its CRC and length, and starts the program.
module kpe01_loader #(
  parameter int unsigned DEPTH    = 128,
  parameter int unsigned PCW      = 7,
  parameter int unsigned GAP      = 4096,
  parameter bit          USE_SRAM = 1'b0
) (
  input  logic           clk,
  input  logic           rst_n,
  input  logic           cfg_mode,

  input  logic           sck,
  input  logic           sdi,
  output logic           sdo,

  output logic           prog_we,
  output logic [PCW-1:0] prog_addr,
  output logic [31:0]    prog_wdata,
  output logic [PCW:0]   prog_valid_words,
  output logic           prog_start,
  output logic           prog_rsel,
  output logic [PCW-1:0] prog_raddr,
  input  logic [31:0]    prog_rdata,

  input  logic           core_halted,
  input  logic           core_error,

  output logic           configured
`ifdef KPE_DEBUG_PORTS
  // Observation only. Compiled out of the submission build so the monitors are
  // optimised away rather than synthesised into the chip.
  ,
  output logic [7:0]     debug_err_code,
  output logic [2:0]     debug_lstate,
  output logic [7:0]     debug_writes,
  output logic [31:0]    debug_dbg,
  output logic [15:0]    debug_crc,
  output logic [15:0]    debug_want,
  output logic [7:0]     debug_len,
  output logic [7:0]     debug_rbword,
  output logic [7:0]     debug_sckcnt,
  output logic [7:0]     debug_txcnt,
  output logic [31:0]    debug_snap
`endif
);
  localparam logic [7:0] CMD_MAGIC  = 8'h00;
  localparam logic [7:0] CMD_LOAD   = 8'h01;
  localparam logic [7:0] CMD_COMMIT = 8'h02;
  localparam logic [7:0] CMD_START  = 8'h03;
  localparam logic [7:0] CMD_READBK = 8'h04;
  localparam logic [7:0] CMD_STATUS = 8'h05;
  localparam logic [7:0] CMD_RESET  = 8'h7F;
  localparam logic [7:0] CMD_IDLE   = 8'hFF;   // no-op; used to collect a reply
  localparam logic [7:0] TX_IDLE    = 8'hFF;   // byte sent when nothing is owed
  localparam logic [7:0] DEPTH8     = DEPTH[7:0];

  localparam logic [7:0] ACK = 8'h00;
  localparam logic [7:0] NAK = 8'h01;

  // ---- frame state -----------------------------------------------------
  typedef enum logic [2:0] {
    S_OPCODE = 3'd0, S_PAY = 3'd1, S_DATA = 3'd2,
    S_CRC = 3'd3, S_EXEC = 3'd4, S_WALK = 3'd5,
    // S_COMMIT_ACK owns the ACK of a successful COMMIT end to end: it arms the
    // reply, waits for the byte to be loaded at a boundary, counts that
    // transfer's eight falling edges, and only then releases configuration mode.
    // Releasing from a flag plus tx_done made the release depend on how long
    // the walk took, which is how a program of 11 words ended up with no ACK on
    // the wire at all.
    S_COMMIT_ACK = 3'd6
  } lstate_t;
  lstate_t st;

  logic        unlocked, err_sticky;
  logic [7:0]  err_last;

  logic [7:0]  err_code;
  logic [7:0]  op;
  logic [7:0]  pay_buf [0:3];
  logic [2:0]  pay_n;
  logic [2:0]  pay_len;
  logic [9:0]  data_left;          // bytes of LOAD data still expected
  logic [1:0]  word_idx;
  logic [7:0]  word_buf [0:2];
  logic [PCW-1:0] load_base;
  logic [7:0]  load_done;
  logic [15:0] crc_calc;
  logic [7:0]  crc_lo;
  logic        crc_phase;
  logic [PCW:0] commit_len;
  logic [15:0] commit_want;
  logic [PCW-1:0] rb_addr;
  logic [7:0]  rb_word, rb_bidx;
  logic        walk_prime;
  logic [7:0]  status_idx;
  logic [1:0]  reply_kind;         // 0 none, 1 ack, 2 readback, 3 status record
  logic [7:0]  reply_left;
  localparam int unsigned GAPW = $clog2(GAP);
  logic [GAPW-1:0] gap_cnt;
  logic        ack_armed, ack_in_flight;
  logic [2:0]  ack_falls;
`ifdef KPE_DEBUG_PORTS
  logic [7:0]  dbg_tx_last;
  logic [7:0]  dbg_sckcnt, dbg_txcnt;
  logic [31:0] dbg_snap;
`endif
  logic        ack_first;
  logic [7:0]  write_count;

  wire [7:0] ack_byte = err_code == 8'h00 ? ACK : NAK;

  logic [7:0] status_byte;
  always_comb begin
    case (status_idx[1:0])
      2'd0: status_byte = {4'b0000, configured, 1'b0, core_halted, (err_sticky | core_error)};
      2'd1: status_byte = err_sticky ? err_last : 8'h00;
      2'd2: status_byte = prog_valid_words[7:0];
      default: status_byte = 8'h00;
    endcase
  end

  logic [7:0] reply_byte;
  always_comb begin
    case (reply_kind)
      2'd1: reply_byte = ack_byte;
      2'd2: reply_byte = prog_rdata[{rb_bidx[1:0], 3'b000} +: 8];
      default: reply_byte = status_byte;
    endcase
  end

  // ---- sck synchroniser and edge detect -------------------------------
  logic s1, s2, s3;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin s1 <= 1'b0; s2 <= 1'b0; s3 <= 1'b0; end
    else begin s1 <= sck; s2 <= s1; s3 <= s2; end
  end
  wire sck_rise = s2 & ~s3;
  wire sck_fall = ~s2 & s3;

  // ---- receive shifter -------------------------------------------------
  // Accumulates straight into rx_byte, LSB first: each sampled bit enters at the
  // top and the completed byte is in rx_byte on the cycle rx_valid rises.
  logic [2:0] rx_bit;
  logic       rx_valid;
  logic [7:0] rx_byte;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin rx_bit <= 3'd0; rx_valid <= 1'b0; rx_byte <= 8'h00; end
    else begin
      rx_valid <= 1'b0;
      if (sck_rise) begin
        rx_byte <= {sdi, rx_byte[7:1]};
        if (rx_bit == 3'd7) begin
          rx_bit   <= 3'd0;
          rx_valid <= 1'b1;
        end else begin
          rx_bit <= rx_bit + 3'd1;
        end
      end
    end
  end

  // ---- transmit shifter ------------------------------------------------
  // The byte for the next host transfer is chosen combinationally and loaded in
  // the same clock that the last bit of the current transfer leaves the wire.
  // A load that landed a few clocks later let the host sample the previous
  // byte's leftover bit first, which read an ACK of 00 back as 01. Loading on
  // the boundary removes that off-by-one-bit reply class for every command.
  logic [7:0] tx_shift;
  logic [2:0] tx_bit;
  logic       sdo_q;
  assign sdo = sdo_q;

  wire [7:0] tx_sel = (reply_left != 8'd0) ? (ack_first ? ack_byte : reply_byte) : TX_IDLE;
  // A transfer is complete on the falling edge of its last bit.
  wire tx_done = sck_fall && (tx_bit == 3'd7);

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin tx_shift <= 8'hFF; tx_bit <= 3'd0; sdo_q <= 1'b1; end
    else if (!cfg_mode) begin tx_shift <= 8'hFF; tx_bit <= 3'd0; sdo_q <= 1'b1; end
    else if (sck_fall) begin
      if (tx_bit == 3'd7) begin
        tx_shift <= tx_sel;
        sdo_q    <= tx_sel[0];
        tx_bit   <= 3'd0;
      end else begin
        sdo_q    <= tx_shift[1];
        tx_shift <= {tx_shift[0], tx_shift[7:1]};
        tx_bit   <= tx_bit + 3'd1;
      end
    end
  end

  // ---- CRC-16-CCITT ----------------------------------------------------
  function automatic logic [15:0] crc_step(input logic [15:0] c, input logic [7:0] d);
    logic [15:0] x; integer i;
    begin
      x = c ^ {d, 8'h00};
      for (i = 0; i < 8; i = i + 1) x = x[15] ? ((x << 1) ^ 16'h1021) : (x << 1);
      crc_step = x;
    end
  endfunction

  integer k;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st <= S_OPCODE; unlocked <= 1'b0; err_sticky <= 1'b0; err_code <= 8'h00;
      op <= 8'h00; pay_n <= 3'd0; pay_len <= 3'd0; data_left <= 10'd0;
      word_idx <= 2'd0; load_base <= '0; load_done <= 8'd0;
      crc_calc <= 16'hFFFF; crc_lo <= 8'h00; crc_phase <= 1'b0;
      commit_len <= '0; commit_want <= 16'h0000;
      rb_addr <= '0; rb_word <= 8'd0; rb_bidx <= 8'd0;
      walk_prime <= 1'b0;
      status_idx <= 8'd0; reply_kind <= 2'd0; reply_left <= 8'd0;
      prog_we <= 1'b0; prog_addr <= '0; prog_wdata <= 32'h0;
      prog_valid_words <= '0; prog_start <= 1'b0;
      prog_rsel <= 1'b0; prog_raddr <= '0; configured <= 1'b0;
      gap_cnt <= '0; write_count <= 8'd0; ack_first <= 1'b0;
      ack_armed <= 1'b0; ack_in_flight <= 1'b0; ack_falls <= 3'd0;
      for (k = 0; k < 4; k = k + 1) pay_buf[k] <= 8'h00;
      for (k = 0; k < 3; k = k + 1) word_buf[k] <= 8'h00;
    end else begin
      prog_we <= 1'b0;
      prog_start <= 1'b0;
      if (prog_we) write_count <= write_count + 8'd1;

      // Byte boundary: the shifter has just loaded the byte for the next
      // transfer, so advance the reply bookkeeping for the byte that left.
      if (tx_done) begin
        if (reply_left != 8'd0) begin
          ack_first  <= 1'b0;
          reply_left <= reply_left - 8'd1;
          // The ACK is not a status byte, so it must not consume a status index.
          if (reply_kind == 2'd3 && !ack_first) status_idx <= status_idx + 8'd1;
          // The ACK is not a data byte, so it must not consume a byte index.
          if (reply_kind == 2'd2 && !ack_first) begin
            if (rb_bidx[1:0] == 2'd3) begin
              rb_bidx    <= 8'd0;
              rb_word    <= rb_word + 8'd1;
              prog_raddr <= rb_addr + rb_word[PCW-1:0] + 1'b1;
            end else begin
              rb_bidx <= rb_bidx + 8'd1;
            end
          end
          if (reply_left == 8'd1) begin
            // The ACK for a commit has just been loaded: its transfer starts
            // now, and S_COMMIT_ACK counts it out.
            if (st == S_COMMIT_ACK) ack_in_flight <= 1'b1;
            reply_kind <= 2'd0;
            // Only the readback stream drives prog_rsel. Clearing it here for
            // any reply dropped prog_rsel out from under the commit walk, which
            // then read through pc (=0) and checksummed word 0 ten times.
            if (reply_kind == 2'd2) prog_rsel <= 1'b0;
          end
        end
      end

      // Configuration ownership is released permanently. The top drops cfg_mode
      // when `configured` rises, but the loader must not depend on that alone:
      // with `configured` set it ignores every received byte, so no frame can
      // queue a reply or reopen a transaction after the pads are handed over.
      // That is what makes "configuration mode is not released while a reply is
      // outstanding" a property of the loader on its own, not only of the top.
      if (!cfg_mode || configured) begin
        st <= S_OPCODE; unlocked <= 1'b0; reply_kind <= 2'd0; err_code <= 8'h00;
        reply_left <= 8'd0;
      end else begin
        // ---- byte-gap timeout --------------------------------------
        if (sck_rise || sck_fall) gap_cnt <= '0;
        else if (st != S_OPCODE && gap_cnt != GAP[GAPW-1:0] - 1'b1) gap_cnt <= gap_cnt + 1'b1;
        if (gap_cnt == GAP[GAPW-1:0] - 1'b1 && st != S_OPCODE) begin
          st <= S_OPCODE;
          // Two different faults: a frame that stops in the middle of its LOAD
          // payload is an incomplete payload, anything else is a plain
          // inter-byte gap timeout. A host that gets a code should be able to
          // tell which happened.
          err_code  <= (st == S_DATA) ? 8'h08 : 8'h05;
          err_sticky <= 1'b1;
          reply_kind <= 2'd0;
        end

        case (st)
          S_OPCODE: begin
            if (rx_valid) begin
              op <= rx_byte; pay_n <= 3'd0;
              crc_calc <= crc_step(16'hFFFF, rx_byte);
              err_code <= 8'h00;
              if (rx_byte != CMD_MAGIC && !unlocked && rx_byte != CMD_RESET &&
                  rx_byte != CMD_IDLE) begin
                err_code <= 8'h06; err_sticky <= 1'b1;
              end
              case (rx_byte)
                CMD_MAGIC:  begin pay_len <= 3'd4; data_left <= 10'd0; st <= S_PAY; end
                CMD_LOAD:   begin pay_len <= 3'd2; data_left <= 10'd0; st <= S_PAY; end
                CMD_COMMIT: begin pay_len <= 3'd4; data_left <= 10'd0; st <= S_PAY; end
                CMD_READBK: begin pay_len <= 3'd2; data_left <= 10'd0; st <= S_PAY; end
                CMD_START, CMD_STATUS, CMD_RESET:
                            begin pay_len <= 3'd0; data_left <= 10'd0; st <= S_CRC; end
                // IDLE is a bare byte: it carries no payload and no CRC, because
                // the host sends it only to clock out a reply that is owed. It
                // must go straight back to the opcode state; routing it through
                // S_CRC made the loader eat the first two bytes of the next
                // frame as a checksum.
                CMD_IDLE:   begin pay_len <= 3'd0; data_left <= 10'd0; st <= S_OPCODE; end
                default:    begin pay_len <= 3'd0; data_left <= 10'd0;
                                  err_code <= 8'h01; err_sticky <= 1'b1; st <= S_CRC; end
              endcase
            end
          end

          S_PAY: begin
            if (rx_valid) begin
              crc_calc <= crc_step(crc_calc, rx_byte);
              pay_buf[pay_n[1:0]] <= rx_byte;
              pay_n <= pay_n + 3'd1;
              if (pay_n + 3'd1 == pay_len) begin
                if (op == CMD_LOAD) begin
                  // addr, len; then 4*len data bytes
                  if (rx_byte == 8'd0) begin
                    err_code <= 8'h02; err_sticky <= 1'b1; st <= S_CRC;
                  end else if (({1'b0, pay_buf[0]} + {1'b0, rx_byte}) > {1'b0, DEPTH8}) begin
                    err_code <= 8'h04; err_sticky <= 1'b1; st <= S_CRC;
                  end else begin
                    load_base  <= pay_buf[0][PCW-1:0];
                    load_done  <= 8'd0;
                    data_left  <= {rx_byte, 2'b00};
                    word_idx   <= 2'd0;
                    st <= S_DATA;
                  end
                end else begin
                  st <= S_CRC;
                end
              end
            end
          end

          S_DATA: begin
            if (rx_valid) begin
              crc_calc <= crc_step(crc_calc, rx_byte);
              if (word_idx == 2'd3) begin
                prog_we    <= 1'b1;
                prog_addr  <= load_base + load_done[PCW-1:0];
                prog_wdata <= {rx_byte, word_buf[2], word_buf[1], word_buf[0]};
                load_done  <= load_done + 8'd1;
                word_idx   <= 2'd0;
                data_left  <= data_left - 10'd4;
                if (data_left == 10'd4) st <= S_CRC;
              end else begin
                word_buf[word_idx[1:0]] <= rx_byte;
                word_idx <= word_idx + 2'd1;
              end
            end
          end

          S_CRC: begin
            if (rx_valid) begin
              if (!crc_phase) begin
                crc_lo <= rx_byte; crc_phase <= 1'b1;
              end else begin
                crc_phase <= 1'b0;
                if ({rx_byte, crc_lo} != crc_calc) begin
                  err_code <= 8'h03; err_sticky <= 1'b1;
                end
                st <= S_EXEC;
              end
            end
          end

          S_EXEC: begin
            // reply defaults to the ack byte; commands may override
            reply_kind <= 2'd1;
            reply_left <= 8'd1;
            ack_first  <= 1'b1;
            status_idx <= 8'd0;
            rb_bidx    <= 8'd0;
            st <= S_OPCODE;
            if (err_code != 8'h00) begin
              // a rejected frame is answered with NAK only
            end else begin
              case (op)
                CMD_MAGIC: begin
                  if ({pay_buf[3], pay_buf[2], pay_buf[1], pay_buf[0]} == 32'h3145_504B)
                    unlocked <= 1'b1;
                  else begin err_code <= 8'h01; err_sticky <= 1'b1; end
                end
                CMD_LOAD: begin
                  // Nothing to check here. The loader cannot reach this point
                  // with a short payload: S_DATA consumes exactly 4*len bytes
                  // and waits for them, so a truncated frame times out in
                  // S_DATA and is reported as error 8, never as a completed
                  // LOAD. The old error 7 check was dead code and is gone.
                end
                CMD_COMMIT: begin
                  // The reply is deferred until the walk has checked the whole
                  // image: an ACK must mean the commit actually happened.
                  reply_kind <= 2'd0;
                  reply_left <= 8'd0;
                  ack_first  <= 1'b0;
                  // length is a 16-bit little-endian value; the store holds 128
                  // words, so the high byte must be zero
                  commit_len  <= pay_buf[0];
                  commit_want <= {pay_buf[3], pay_buf[2]};
                  prog_rsel <= 1'b1;
                  prog_raddr <= '0;
                  crc_calc <= 16'hFFFF;
                  rb_word <= 8'd0;
                  walk_prime <= USE_SRAM;
                  st <= S_WALK;
                end
                CMD_START: begin
                  if (prog_valid_words != 0) prog_start <= 1'b1;
                  else begin err_code <= 8'h02; err_sticky <= 1'b1; end
                end
                CMD_READBK: begin
                  rb_addr  <= pay_buf[0][PCW-1:0];
                  rb_word  <= 8'd0;
                  rb_bidx  <= 8'd0;
                  prog_rsel  <= 1'b1;
                  prog_raddr <= pay_buf[0][PCW-1:0];
                  // ACK first, then the data bytes
                  reply_kind <= 2'd2;
                  reply_left <= (pay_buf[1] << 2) + 8'd1;
                  ack_first  <= 1'b1;
                end
                CMD_STATUS: begin
                  reply_kind <= 2'd3;
                  reply_left <= 8'd5;      // ACK then four status bytes
                  ack_first  <= 1'b1;
                end
                CMD_IDLE: begin
                  // no-op command: the transfer carrying it also carries the
                  // reply to the previous command
                end
                CMD_RESET: begin
                  err_code <= 8'h00; err_sticky <= 1'b0;
                  prog_valid_words <= '0; configured <= 1'b0;
                end
                default: ;
              endcase
            end
          end

          S_COMMIT_ACK: begin
            if (!ack_armed) begin
              reply_kind <= 2'd1;
              reply_left <= 8'd1;
              ack_first  <= 1'b1;
              ack_armed  <= 1'b1;
            end else if (ack_in_flight && sck_fall) begin
              if (ack_falls == 3'd7) begin
                configured <= 1'b1;
                prog_start <= 1'b1;
                st <= S_OPCODE;
              end else begin
                ack_falls <= ack_falls + 3'd1;
              end
            end
          end

          S_WALK: begin
            if (walk_prime) begin
              // Registered SRAM read latency: addr 0 is sampled on this edge
              // and appears on prog_rdata next cycle; advance to addr 1 now.
              walk_prime <= 1'b0;
              prog_raddr <= (commit_len > 8'd1) ? {{(PCW-1){1'b0}}, 1'b1} : '0;
            end else if (rb_word < commit_len) begin
              if (USE_SRAM) begin
                prog_raddr <= ((rb_word + 8'd2) < commit_len)
                                ? (rb_word[PCW-1:0] + {{(PCW-2){1'b0}}, 2'd2}) : '0;
              end else begin
                prog_raddr <= rb_word[PCW-1:0] + 1'b1;
              end
              crc_calc <= crc_step(crc_step(crc_step(crc_step(crc_calc,
                            prog_rdata[7:0]), prog_rdata[15:8]),
                            prog_rdata[23:16]), prog_rdata[31:24]);
              rb_word <= rb_word + 8'd1;
            end else begin
              prog_rsel <= 1'b0;
              st <= S_OPCODE;   // failure paths answer from S_OPCODE
              if (commit_len == 8'd0 || commit_len > DEPTH8 || pay_buf[1] != 8'd0) begin
                err_code <= 8'h02; err_sticky <= 1'b1;
                reply_kind <= 2'd1; reply_left <= 8'd1; ack_first <= 1'b1;
              end else if (crc_calc != commit_want) begin
                err_code <= 8'h03; err_sticky <= 1'b1;
                reply_kind <= 2'd1; reply_left <= 8'd1; ack_first <= 1'b1;
              end else begin
                prog_valid_words <= commit_len;
                // S_COMMIT_ACK owns the ACK and the release of cfg_mode, so the
                // release cannot depend on how long the walk took.
                st <= S_COMMIT_ACK;
              end
            end
          end

          default: st <= S_OPCODE;
        endcase
      end
    end
  end

`ifdef KPE_DEBUG_PORTS
  assign debug_err_code = err_code;
  assign debug_lstate   = st;
  assign debug_writes   = write_count;
  assign debug_dbg      = {2'b00, err_code, op, pay_len, rx_byte, st};
  assign debug_crc      = {err_sticky, err_code, 7'd0};
  assign debug_want     = commit_want;
  assign debug_len      = commit_len;
  assign debug_rbword   = dbg_tx_last;
  assign debug_sckcnt   = dbg_sckcnt;
  assign debug_txcnt    = dbg_txcnt;
  assign debug_snap     = dbg_snap;
`endif

`ifdef KPE_FORMAL_INNER
  // ---- formal properties -------------------------------------------------
  // The one that matters: the loader must never hand the pads to the core while
  // it still owes the host a byte. Releasing configuration mode early is exactly
  // the defect that made the commit ACK vanish for programs of eleven words or
  // more, and it is invisible to a test that only loads short programs.
  logic f_past_valid;
  initial f_past_valid = 1'b0;
  always @(posedge clk) f_past_valid <= 1'b1;

  always @(posedge clk) if (rst_n && f_past_valid) begin
    a_no_release_mid_reply: assert (!configured ||
                                    (reply_left == 8'd0 &&
                                     (!ack_in_flight || ack_falls == 3'd7)));
    a_configured_implies_ack_done: assert (!configured || !ack_armed ||
                                           ack_in_flight || ack_falls == 3'd7);
  end
`endif

  function automatic logic [7:0] get_load_done();
    get_load_done = load_done;
  endfunction

  // The status byte reports the last error, so this latch is functional, not a
  // monitor: the STATUS opcode itself would otherwise clear the code the host
  // is asking for.
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) err_last <= 8'h00; else if (err_code != 8'h00) err_last <= err_code;

`ifdef KPE_DEBUG_PORTS
  // ---- observation-only monitors -------------------------------------
  // Read-only: these watch signals and drive nothing the design uses.
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin dbg_sckcnt <= 8'd0; dbg_txcnt <= 8'd0; end
    else begin
      if (sck_fall) dbg_sckcnt <= dbg_sckcnt + 8'd1;
      if (tx_done)  dbg_txcnt  <= dbg_txcnt  + 8'd1;
    end
  end

  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) dbg_tx_last <= 8'h00; else if (tx_done) dbg_tx_last <= tx_sel;

  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) dbg_snap <= 32'h0;
    else if (tx_done) dbg_snap <= {2'b00, tx_sel, reply_left, reply_kind, ack_first, err_code, 3'b000};
`endif
endmodule

`default_nettype wire
