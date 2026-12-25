(* KPE-01 ISA v3 instruction set and encoder.
   The encoding tables in docs/isa.md are authoritative; this file implements
   them and rejects anything the document does not allow. *)

type alu = Add | Sub | And | Or | Xor | Shl | Shr

type instruction =
  | Nop
  | Wait of int
  | Drive of int * int
  | Sample of int * int
  | Branch of string
  | Cmp of int * int
  | Halt
  | Set of int * int
  | Branch_z of string
  | Branch_nz of string
  | Wait_edge of int * bool * int
  | Pin_mode of int * int
  | Alu_rr of alu * int * int * int      (* op, rd, rs1, rs2 *)
  | Alu_ri of alu * int * int * int      (* op, rd, rs1, imm8 *)
  | Wdog of int
  | Event of int
  | Evstat of int * int                  (* rd, clr_ovf (0 or 1) *)
  | Etime of int
  | Tmr of int * int                     (* rd, high_byte (0 or 1) *)
  | Tcmp of int * int                    (* rs, high_byte (0 or 1) *)
  | Tstat of int

let alu_name = function
  | Add -> "ADD" | Sub -> "SUB" | And -> "AND" | Or -> "OR"
  | Xor -> "XOR" | Shl -> "SHL" | Shr -> "SHR"

let alu_code = function
  | Add -> 0 | Sub -> 1 | And -> 2 | Or -> 3 | Xor -> 4 | Shl -> 5 | Shr -> 6

let check what lo hi v =
  if v < lo || v > hi then
    failwith (Printf.sprintf "%s out of range (%d..%d): %d" what lo hi v)

let opcode = function
  | Nop -> 0 | Wait _ -> 1 | Drive _ -> 2 | Sample _ -> 3
  | Branch _ -> 4 | Cmp _ -> 5 | Halt -> 6 | Set _ -> 7
  | Branch_z _ -> 8 | Branch_nz _ -> 9 | Wait_edge _ -> 10 | Pin_mode _ -> 11
  | Alu_rr _ -> 12 | Alu_ri _ -> 13 | Wdog _ -> 14
  | Event _ -> 15 | Evstat _ -> 16 | Etime _ -> 17
  | Tmr _ -> 18 | Tcmp _ -> 19 | Tstat _ -> 20

let field shift n = Int32.shift_left (Int32.of_int n) shift
let base op = field 26 op

(* program_len is the number of instruction words in the image. Branch targets
   are checked against it so an out-of-range branch is an assembly error rather
   than a runtime halt. *)
let encode ~labels ~program_len = function
  | Nop -> base 0

  | Wait n ->
      check "WAIT cycles" 0 65535 n;
      Int32.logor (base 1) (Int32.of_int n)

  | Drive (pin, level) ->
      check "pin" 0 15 pin; check "level" 0 1 level;
      Int32.logor (base 2) (Int32.logor (field 21 pin) (Int32.of_int level))

  | Sample (pin, reg) ->
      check "sample pin" 0 15 pin; check "register" 0 7 reg;
      Int32.logor (base 3) (Int32.logor (field 21 pin) (field 16 reg))

  | Branch label | Branch_z label | Branch_nz label as ins ->
      let target =
        try List.assoc (String.lowercase_ascii label) labels
        with Not_found -> failwith ("undefined label: " ^ label)
      in
      check "branch target" 0 (max 0 (program_len - 1)) target;
      let op = match ins with Branch _ -> 4 | Branch_z _ -> 8 | _ -> 9 in
      Int32.logor (base op) (Int32.of_int target)

  | Cmp (reg, imm) | Set (reg, imm) as ins ->
      check "register" 0 7 reg; check "8-bit immediate" 0 255 imm;
      let op = match ins with Cmp _ -> 5 | _ -> 7 in
      Int32.logor (base op) (Int32.logor (field 16 reg) (Int32.of_int imm))

  | Halt -> base 6

  | Wait_edge (pin, rising, timeout) ->
      check "edge pin" 0 15 pin; check "edge timeout" 0 32767 timeout;
      let imm = (timeout lsl 1) lor (if rising then 1 else 0) in
      Int32.logor (base 10) (Int32.logor (field 21 pin) (Int32.of_int imm))

  | Pin_mode (pin, mode) ->
      check "bidirectional pin" 0 7 pin; check "pin mode" 0 2 mode;
      Int32.logor (base 11) (Int32.logor (field 21 pin) (Int32.of_int mode))

  | Alu_rr (op, rd, rs1, rs2) ->
      check "destination register" 0 7 rd;
      check "source register 1" 0 7 rs1;
      check "source register 2" 0 7 rs2;
      Int32.logor (base 12)
        (Int32.logor (field 21 rs1)
           (Int32.logor (field 16 rd)
              (Int32.logor (field 11 (alu_code op)) (field 8 rs2))))

  | Alu_ri (op, rd, rs1, imm) ->
      check "destination register" 0 7 rd;
      check "source register 1" 0 7 rs1;
      (match op with
       | Shl | Shr ->
           (* The shift amount is src[2:0], so a count above seven would be
              silently truncated by the hardware. Reject it instead of encoding
              something the program did not ask for. *)
           check "shift amount" 0 7 imm
       | _ -> check "8-bit immediate" 0 255 imm);
      Int32.logor (base 13)
        (Int32.logor (field 21 rs1)
           (Int32.logor (field 16 rd)
              (Int32.logor (field 11 (alu_code op)) (Int32.of_int imm))))

  | Wdog n ->
      check "watchdog limit" 0 65535 n;
      Int32.logor (base 14) (Int32.of_int n)

  | Event rd ->
      check "register" 0 7 rd;
      Int32.logor (base 15) (field 16 rd)

  | Evstat (rd, clr) ->
      check "register" 0 7 rd;
      check "overflow clear flag" 0 1 clr;
      Int32.logor (base 16) (Int32.logor (field 16 rd) (Int32.of_int clr))

  | Etime rd ->
      check "register" 0 7 rd;
      Int32.logor (base 17) (field 16 rd)

  | Tmr (rd, hi) ->
      check "register" 0 7 rd;
      check "byte select" 0 1 hi;
      Int32.logor (base 18) (Int32.logor (field 16 rd) (Int32.of_int hi))

  | Tcmp (rs, hi) ->
      check "register" 0 7 rs;
      check "byte select" 0 1 hi;
      Int32.logor (base 19) (Int32.logor (field 21 rs) (Int32.of_int hi))

  | Tstat rd ->
      check "register" 0 7 rd;
      Int32.logor (base 20) (field 16 rd)
