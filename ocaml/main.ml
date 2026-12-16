(* kpeasm: KPE-01 ISA v3 assembler.
   usage: kpeasm input.kpe output.hex [listing.txt] *)

let () =
  let argc = Array.length Sys.argv in
  if argc < 3 || argc > 4 then begin
    prerr_endline "usage: kpeasm input.kpe output.hex [listing.txt]";
    exit 2
  end;
  try
    let instructions, labels = Parser.parse_file Sys.argv.(1) in
    let program_len = List.length instructions in
    if program_len = 0 then failwith "empty program";
    (* The program store is 128 words deep in this implementation. A larger
       program would assemble and then be refused at COMMIT, so reject it here
       where the message can say why. *)
    if program_len > 128 then
      failwith (Printf.sprintf "program exceeds 128 words: %d" program_len);
    let words =
      List.map (Isa.encode ~labels ~program_len) instructions
    in
    let oc = open_out Sys.argv.(2) in
    List.iter (fun w -> Printf.fprintf oc "%08lx\n" w) words;
    close_out oc;
    (if argc = 4 then begin
       let lc = open_out Sys.argv.(3) in
       List.iteri
         (fun i w -> Printf.fprintf lc "%3d  %08lx\n" i w)
         words;
       close_out lc
     end);
    Printf.printf "assembled %d words\n" program_len
  with Failure msg ->
    prerr_endline ("error: " ^ msg);
    exit 1
