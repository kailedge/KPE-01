`default_nettype none
// Tiny Tapeout submission top for KPE-01.
//
// This wrapper exists so the published module name matches the Tiny Tapeout
// convention (tt_um_*) without renaming the internal block, and so the
// submission port list is defined in exactly one place. kpe01_top already
// carries the standard eight-port Tiny Tapeout interface; the debug ports it
// also has are compiled out unless KPE_DEBUG_PORTS is defined, which the
// simulation harnesses do and the submission build does not.
//
// Pins: 8 dedicated inputs, 8 dedicated outputs, 8 bidirectional pads, plus
// clock and reset. In configuration mode uio[3:0] are cfg_n, sck, sdi and sdo;
// after COMMIT they belong to the running program.
//
// Flops do not start at a known value on an ASIC, so rst_n is the only way this
// design reaches a defined state. The part is also powered down when deselected
// and loses its state, so the program must be reloaded after reselection.
module tt_um_kpe01 (
  input  logic [7:0] ui_in,
  output logic [7:0] uo_out,
  input  logic [7:0] uio_in,
  output logic [7:0] uio_out,
  output logic [7:0] uio_oe,
  input  logic       ena,
  input  logic       clk,
  input  logic       rst_n
);
  // Rev 0.5 submission build: real IHP 256x32 SRAM macro with cycle-exact
  // prefetch plus Hardware Timer and 16-ch Event Capture FIFO.
  // kpe01_top and kpe01_core keep their parameter defaults at 0 so the
  // Rev 0.4 flip-flop configuration remains reproducible from this tree.
  kpe01_top #(
    .USE_SRAM     (1'b1),
    .ENABLE_TIMER (1'b1),
    .ENABLE_EVENT (1'b1)
  ) u_top (
    .clk(clk),
    .rst_n(rst_n),
    .ena(ena),
    .ui_in(ui_in),
    .uo_out(uo_out),
    .uio_in(uio_in),
    .uio_out(uio_out),
    .uio_oe(uio_oe)
  );
endmodule

`default_nettype wire
