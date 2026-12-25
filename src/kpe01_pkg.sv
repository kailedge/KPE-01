`default_nettype none
// KPE-01 ISA v3 package.
// Encoding summary (see docs/isa.md for the authoritative tables):
//   [31:26] opcode   [25:21] A field   [20:16] B field   [15:0] immediate
package kpe01_pkg;

  // ---- Opcodes 0..11: unchanged from ISA v2 (Rev 0.2), frozen for compatibility.
  localparam logic [5:0] OP_NOP        = 6'd0;
  localparam logic [5:0] OP_WAIT       = 6'd1;
  localparam logic [5:0] OP_DRIVE      = 6'd2;
  localparam logic [5:0] OP_SAMPLE     = 6'd3;
  localparam logic [5:0] OP_BRANCH     = 6'd4;
  localparam logic [5:0] OP_CMP        = 6'd5;
  localparam logic [5:0] OP_HALT       = 6'd6;
  localparam logic [5:0] OP_SET        = 6'd7;
  localparam logic [5:0] OP_BRANCH_Z   = 6'd8;
  localparam logic [5:0] OP_BRANCH_NZ  = 6'd9;
  localparam logic [5:0] OP_WAIT_EDGE  = 6'd10;
  localparam logic [5:0] OP_PIN_MODE   = 6'd11;

  // ---- Opcodes 12..14: new in ISA v3.
  localparam logic [5:0] OP_ALU_RR     = 6'd12;
  localparam logic [5:0] OP_ALU_RI     = 6'd13;
  localparam logic [5:0] OP_WDOG       = 6'd14;

  // ---- Opcodes 15..20: Rev 0.5 optional subsystems (docs/rev0.5-design-note.md).
  localparam logic [5:0] OP_EVENT      = 6'd15;
  localparam logic [5:0] OP_EVSTAT     = 6'd16;
  localparam logic [5:0] OP_ETIME      = 6'd17;
  localparam logic [5:0] OP_TMR        = 6'd18;
  localparam logic [5:0] OP_TCMP       = 6'd19;
  localparam logic [5:0] OP_TSTAT      = 6'd20;

  // ---- ALU operation select, field [15:11].
  localparam logic [4:0] ALU_ADD       = 5'd0;
  localparam logic [4:0] ALU_SUB       = 5'd1;
  localparam logic [4:0] ALU_AND       = 5'd2;
  localparam logic [4:0] ALU_OR        = 5'd3;
  localparam logic [4:0] ALU_XOR       = 5'd4;
  localparam logic [4:0] ALU_SHL       = 5'd5;
  localparam logic [4:0] ALU_SHR       = 5'd6;

  // ---- Bidirectional pin modes.
  localparam logic [1:0] PM_INPUT      = 2'd0;
  localparam logic [1:0] PM_PUSH_PULL  = 2'd1;
  localparam logic [1:0] PM_OPEN_DRAIN = 2'd2;

  // ---- Default watchdog limit in counted (non-waiting) cycles. 0 disables.
  localparam logic [15:0] WDOG_DEFAULT = 16'hFFFF;

endpackage

`default_nettype wire
