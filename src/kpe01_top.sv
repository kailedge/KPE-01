`default_nettype none
// KPE-01 Rev 0.4 Tiny Tapeout top level.
//
// Pad mapping. Configuration uses uio[3:0] and holds the core stopped. In
// emulation the whole of uio belongs to the core's bidirectional pads.
//
//   ui_in[7:0]   dedicated inputs   -> core pins_in
//   uo_out[7:0]  dedicated outputs  <- core pins_out
//   uio[7:0]     bidirectional      <-> core bidir_*
//
// In configuration mode uio[0]=cfg_n, uio[1]=sck, uio[2]=sdi, uio[3]=sdo, and
// uio[7:4] are released so the host may use them for something else. uo_out is
// held at zero and the core's pin outputs are forced to zero so nothing drives
// an external line while a program is being loaded.
module kpe01_top (
  input  logic       clk,
  input  logic       rst_n,
  input  logic       ena,
  input  logic [7:0] ui_in,
  output logic [7:0] uo_out,
  input  logic [7:0] uio_in,
  output logic [7:0] uio_out,
  output logic [7:0] uio_oe
`ifdef KPE_DEBUG_PORTS
  // Observation only, and compiled out of the submission build. The Tiny
  // Tapeout precheck compares this port list against info.yaml, so a debug
  // build with extra ports is not a valid submission top. Define
  // KPE_DEBUG_PORTS for simulation harnesses only.
  ,
  output logic        debug_prog_we,
  output logic [6:0]  debug_prog_addr,
  output logic [31:0] debug_prog_rdata,
  output logic        debug_prog_rsel,
  output logic [2:0]  debug_lstate,
  output logic [7:0]  debug_writes,
  output logic [31:0] debug_dbg,
  output logic [7:0]  debug_err,
  output logic        debug_cfg,
  output logic [6:0]  debug_pc,
  output logic [15:0] debug_crc,
  output logic [15:0] debug_want,
  output logic [7:0]  debug_len,
  output logic [6:0]  debug_raddr,
  output logic [31:0] debug_rdata,
  output logic [7:0]  debug_rbword,
  output logic [7:0]  debug_sckcnt,
  output logic [7:0]  debug_txcnt,
  output logic [31:0] debug_snap,
  output logic [2:0]  debug_cstate,
  output logic [63:0] debug_cregs,
  output logic [15:0] debug_cwd,
  output logic [7:0]  debug_valid_words,
  output logic [7:0]  debug_cod,
  output logic        debug_cz
`endif
);
  localparam int unsigned DEPTH = 128;
  localparam int unsigned PCW   = 7;
  // Build switches so the Rev 0.4 bitstream can be reproduced from this tree:
  // all three default to 0.
  parameter bit USE_SRAM     = 1'b0;
  parameter bit ENABLE_TIMER = 1'b0;
  parameter bit ENABLE_EVENT = 1'b0;

  // ena is the Tiny Tapeout select. A deselected part must not drive its pads,
  // so uio_oe is gated with it. Gating the clock instead would create a derived
  // clock, which needs a real clock-gating cell in silicon and which CXXRTL
  // cannot settle without extra delta cycles.

  // cfg_n (uio_in[0]) passes through a 2-FF synchroniser before sampling so a
  // slow or asynchronous release near rst_n deassertion cannot go metastable.
  // One reset domain: all flops reset to constants.
  logic cfg_sync1, cfg_sync2;
  logic [1:0] cfg_sample_cnt;
  logic cfg_latched, cfg_sampled;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      cfg_sync1      <= 1'b1;
      cfg_sync2      <= 1'b1;
      cfg_sample_cnt <= 2'd0;
      cfg_latched    <= 1'b0;
      cfg_sampled    <= 1'b0;
    end else begin
      cfg_sync1 <= uio_in[0];
      cfg_sync2 <= cfg_sync1;
      if (!cfg_sampled) begin
        if (cfg_sample_cnt == 2'd2) begin
          cfg_latched <= ~cfg_sync2;
          cfg_sampled <= 1'b1;
        end else begin
          cfg_sample_cnt <= cfg_sample_cnt + 2'd1;
        end
      end
    end
  end

  // ---- loader ---------------------------------------------------------
  logic        ld_we, ld_start, ld_rsel, ld_sdo, ld_configured;
  logic        cfg_mode;
  logic [PCW-1:0] ld_waddr, ld_raddr;
  logic [31:0] ld_wdata, ld_rdata;
  logic [PCW:0] ld_valid;
`ifdef KPE_DEBUG_PORTS
  logic [7:0]  ld_err;
  logic [15:0] ld_crc, ld_want;
  logic [7:0]  ld_len;
  logic [7:0]  ld_rbword, ld_sckcnt, ld_txcnt;
  logic [31:0] ld_snap;
`endif

  // ---- core -----------------------------------------------------------
  logic [7:0]  core_pins_out, core_bout, core_boe;
  // The open-drain state of each pad is real design information, not a debug
  // signal: the pins are masked with it below, so it has to exist in the
  // submission build too.
  logic [7:0]  core_od;
  logic        core_halted, core_error;
`ifdef KPE_DEBUG_PORTS
  logic [PCW-1:0] core_pc;
  logic        core_zf;
  logic [2:0]  core_state;
  logic [63:0] core_regs;
  logic [15:0] core_wd;
  logic [7:0]  core_valid_words;
`endif

  assign cfg_mode = cfg_latched & ~ld_configured;
`ifdef KPE_DEBUG_PORTS
  assign debug_prog_we    = ld_we;
  assign debug_prog_addr  = ld_waddr;
  assign debug_prog_rdata = ld_rdata;
  assign debug_prog_rsel  = ld_rsel;
  assign debug_err        = ld_err;
  assign debug_cfg        = ld_configured;
  assign debug_pc         = core_pc;
  assign debug_crc        = ld_crc;
  assign debug_want       = ld_want;
  assign debug_len        = ld_len;
  assign debug_raddr      = ld_raddr;
  assign debug_rdata      = ld_rdata;
  assign debug_rbword     = ld_rbword;
  assign debug_sckcnt     = ld_sckcnt;
  assign debug_txcnt      = ld_txcnt;
  assign debug_snap       = ld_snap;
  assign debug_cstate     = core_state;
  assign debug_cregs      = core_regs;
  assign debug_cwd        = core_wd;
  assign debug_valid_words = core_valid_words;
  assign debug_cod        = core_od;
  assign debug_cz         = core_zf;
`endif


  kpe01_loader #(.DEPTH(DEPTH), .PCW(PCW), .USE_SRAM(USE_SRAM)) u_loader (
    .clk(clk), .rst_n(rst_n), .cfg_mode(cfg_mode),
    .sck(uio_in[1]), .sdi(uio_in[2]), .sdo(ld_sdo),
    .prog_we(ld_we), .prog_addr(ld_waddr), .prog_wdata(ld_wdata),
    .prog_valid_words(ld_valid), .prog_start(ld_start),
    .prog_rsel(ld_rsel), .prog_raddr(ld_raddr), .prog_rdata(ld_rdata),
    .core_halted(core_halted), .core_error(core_error),
    .configured(ld_configured)
`ifdef KPE_DEBUG_PORTS
    ,
    .debug_err_code(ld_err), .debug_lstate(debug_lstate),
    .debug_writes(debug_writes), .debug_dbg(debug_dbg),
    .debug_crc(ld_crc), .debug_want(ld_want), .debug_len(ld_len),
    .debug_rbword(ld_rbword), .debug_sckcnt(ld_sckcnt),
    .debug_txcnt(ld_txcnt), .debug_snap(ld_snap)
`endif
  );

  kpe01_core #(
    .PROGRAM_DEPTH(DEPTH),
    .PC_WIDTH(PCW),
    .USE_SRAM(USE_SRAM),
    .ENABLE_TIMER(ENABLE_TIMER),
    .ENABLE_EVENT(ENABLE_EVENT)
  ) u_core (
    .clk(clk), .rst_n(rst_n),
    .prog_we(ld_we), .prog_addr(ld_waddr), .prog_wdata(ld_wdata),
    .prog_valid_words(ld_valid), .prog_start(ld_start),
    .prog_rsel(ld_rsel), .prog_raddr(ld_raddr), .prog_rdata(ld_rdata),
    .pins_in(ui_in), .pins_out(core_pins_out),
    .bidir_in(uio_in), .bidir_out(core_bout),
    .bidir_oe(core_boe),
    .bidir_open_drain(core_od),
`ifdef KPE_DEBUG_PORTS
    .debug_pc(core_pc), .debug_state(core_state),
    .z_flag(core_zf),
    .debug_regs(core_regs), .debug_watchdog(core_wd),
    .debug_valid_words(core_valid_words),
`endif
    .halted(core_halted), .error(core_error)
  );

`ifdef FORMAL
  // ---- Formal-only properties (never synthesised).
  logic f_pv_od;
  initial f_pv_od = 1'b0;
  always @(posedge clk) f_pv_od <= 1'b1;

  always @(posedge clk) if (rst_n && f_pv_od) begin
    // An open-drain pad that the CORE is driving must never be driven high. The
    // statement is per pad, not per byte: the harness version said the whole
    // byte must be zero whenever any pad is in open-drain mode, which is false
    // in ordinary states (one pad open-drain, another pad driving high), and
    // that is why it never proved. It is also restricted to the branch where the
    // core owns the pads, because in configuration mode uio[3] is the loader's
    // SDO, driven push-pull by the loader, and the core's open-drain register
    // has no effect on the pin.
    a_open_drain_never_high_core_owns: assert (cfg_mode || ((core_od & uio_oe & uio_out) == 8'h00));

    // Reachability of the configuration-branch state that the harness statement
    // wrongly covered: configuration mode active while the core holds a pad in
    // open-drain mode. The host can reach it with CMD_START, which starts the
    // program without releasing configuration mode.
    c_cfg_with_core_od: cover (cfg_mode && (core_od != 8'h00));
  end
`endif

  // ---- pad multiplexing ----------------------------------------------
  always_comb begin
    if (cfg_mode) begin
      // configuration owns uio[3:0]; uio[7:4] released
      uio_out = {4'b0000, ld_sdo, 2'b00, 1'b0};
      uio_oe  = ena ? 8'b0000_1000 : 8'h00;
      uo_out  = 8'h00;
    end else begin
      // An open-drain pad is masked to zero here as well as in the core. The
      // core already writes zero whenever a pad is driven in open-drain mode,
      // but a pad can be switched to open drain while it is still holding a one
      // from push-pull mode, and then the core's data bit would drive the line
      // high. Masking at the pins makes "open drain never drives high" true
      // structurally rather than by argument about instruction order.
      uio_out = core_bout & ~core_od;
      uio_oe  = ena ? core_boe : 8'h00;
      uo_out  = core_pins_out;
    end
  end

  // ena gates uio_oe above (see pad mux). uo_out stays driven by the core and
  // the clock is intentionally not gated on ena to preserve synchroniser timing.
endmodule

`default_nettype wire
