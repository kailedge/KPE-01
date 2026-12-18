`default_nettype none
// KPE-01 8-bit ALU. Purely combinational; the core registers the result and Z.
module kpe01_alu (
  input  logic [4:0] op,
  input  logic [7:0] a,
  input  logic [7:0] b,
  output logic [7:0] y,
  output logic       legal
);
  always_comb begin
    legal = 1'b1;
    case (op)
      kpe01_pkg::ALU_ADD: y = a + b;
      kpe01_pkg::ALU_SUB: y = a - b;
      kpe01_pkg::ALU_AND: y = a & b;
      kpe01_pkg::ALU_OR : y = a | b;
      kpe01_pkg::ALU_XOR: y = a ^ b;
      kpe01_pkg::ALU_SHL: y = a << b[2:0];
      kpe01_pkg::ALU_SHR: y = a >> b[2:0];
      default: begin y = 8'h00; legal = 1'b0; end
    endcase
  end
endmodule

`default_nettype wire
