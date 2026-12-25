(* KPE-01 assembly parser. Mnemonics, registers, edge and mode names and
   labels are all case-insensitive. *)

open Isa

let lower = String.lowercase_ascii
let trim = String.trim

let strip_comment raw =
  match String.index_opt raw ';' with
  | Some i -> String.sub raw 0 i
  | None -> raw

let split_words s =
  s
  |> String.map (fun c -> match c with ',' | '\t' -> ' ' | c -> c)
  |> String.split_on_char ' '
  |> List.map trim
  |> List.filter (fun x -> x <> "")

let int_arg s =
  let s = trim s in
  try
    if String.length s > 2 && String.sub s 0 2 = "0x"
    then int_of_string s
    else int_of_string s
  with _ -> failwith ("invalid integer: " ^ s)

let is_reg s =
  let x = String.uppercase_ascii (trim s) in
  String.length x >= 2 && x.[0] = 'R'
  && (try
        let n = int_of_string (String.sub x 1 (String.length x - 1)) in
        n >= 0 && n <= 7
      with _ -> false)

let reg_arg s =
  let x = String.uppercase_ascii (trim s) in
  if String.length x < 2 || x.[0] <> 'R' then
    failwith ("expected a register R0..R7, got: " ^ s);
  let n = int_arg (String.sub x 1 (String.length x - 1)) in
  check "register" 0 7 n;
  n

let edge_arg s =
  match lower (trim s) with
  | "rising" | "rise" -> true
  | "falling" | "fall" -> false
  | _ -> failwith ("edge must be RISING or FALLING, got: " ^ s)

let mode_arg s =
  match lower (trim s) with
  | "input" -> 0
  | "push_pull" | "push-pull" -> 1
  | "open_drain" | "open-drain" -> 2
  | _ -> failwith ("mode must be INPUT, PUSH_PULL or OPEN_DRAIN, got: " ^ s)

let alu_of_string = function
  | "add" -> Some Add | "sub" -> Some Sub | "and" -> Some And
  | "or" -> Some Or | "xor" -> Some Xor | "shl" -> Some Shl
  | "shr" -> Some Shr
  | _ -> None

let parse_instruction w =
  let get i =
    try List.nth w i with _ -> failwith ("missing operand for " ^ List.hd w)
  in
  let m = lower (List.hd w) in
  match alu_of_string m with
  | Some op ->
      (* rd, rs1, rs2   or   rd, rs1, imm8 *)
      let rd = reg_arg (get 1) in
      let rs1 = reg_arg (get 2) in
      let third = get 3 in
      if is_reg third then Alu_rr (op, rd, rs1, reg_arg third)
      else Alu_ri (op, rd, rs1, int_arg third)
  | None ->
      match m with
      | "nop" -> Nop
      | "wait" -> Wait (int_arg (get 1))
      | "drive" -> Drive (int_arg (get 1), int_arg (get 2))
      | "sample" -> Sample (int_arg (get 1), reg_arg (get 2))
      | "branch" | "br" -> Branch (lower (get 1))
      | "cmp" -> Cmp (reg_arg (get 1), int_arg (get 2))
      | "halt" -> Halt
      | "set" -> Set (reg_arg (get 1), int_arg (get 2))
      | "li" -> Set (reg_arg (get 1), int_arg (get 2))
      | "mov" -> Alu_ri (Or, reg_arg (get 1), reg_arg (get 2), 0)
      | "branch_z" | "brz" -> Branch_z (lower (get 1))
      | "branch_nz" | "brnz" -> Branch_nz (lower (get 1))
      | "wait_edge" -> Wait_edge (int_arg (get 1), edge_arg (get 2), int_arg (get 3))
      | "pin_mode" -> Pin_mode (int_arg (get 1), mode_arg (get 2))
      | "wdog" -> Wdog (int_arg (get 1))
      | "event" -> Event (reg_arg (get 1))
      | "evstat" ->
          let rd = reg_arg (get 1) in
          let clr = if List.length w >= 3 then int_arg (get 2) else 0 in
          Evstat (rd, clr)
      | "etime" -> Etime (reg_arg (get 1))
      | "tmr" -> Tmr (reg_arg (get 1), int_arg (get 2))
      | "tcmp" -> Tcmp (reg_arg (get 1), int_arg (get 2))
      | "tstat" -> Tstat (reg_arg (get 1))
      | op -> failwith ("unknown instruction: " ^ op)

let parse_line raw =
  let s = trim (strip_comment raw) in
  if s = "" then None
  else if String.length s > 0 && s.[String.length s - 1] = ':' then
    let name = trim (String.sub s 0 (String.length s - 1)) in
    if name = "" then failwith "empty label";
    if List.exists (fun c -> c = ' ' || c = '\t') (List.init (String.length name) (String.get name))
    then failwith ("label contains whitespace: " ^ name);
    Some (`Label (lower name))
  else Some (`Instruction (parse_instruction (split_words s)))

let parse_file path =
  let ic = open_in path in
  let rec loop line pc instrs labels =
    match input_line ic with
    | raw ->
        (try
           match parse_line raw with
           | None -> loop (line + 1) pc instrs labels
           | Some (`Label l) ->
               if List.mem_assoc l labels then failwith ("duplicate label: " ^ l);
               loop (line + 1) pc instrs ((l, pc) :: labels)
           | Some (`Instruction i) ->
               loop (line + 1) (pc + 1) (i :: instrs) labels
         with Failure msg ->
           close_in_noerr ic;
           failwith (Printf.sprintf "%s:%d: %s" path line msg))
    | exception End_of_file ->
        close_in ic;
        (List.rev instrs, List.rev labels)
  in
  loop 1 0 [] []
