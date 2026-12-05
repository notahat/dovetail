open Dovetail_core

(* Where the line holding [offset] starts: just after the last line break
   before [offset], or at 0. *)
let line_start input ~offset =
  match String.rindex_from_opt input (offset - 1) '\n' with
  | Some line_break -> line_break + 1
  | None -> 0

(* Where the line holding [offset] ends: at the first line break at or after
   [offset], or at the end of [input]. *)
let line_end input ~offset =
  match String.index_from_opt input offset '\n' with
  | Some line_break -> line_break
  | None -> String.length input

(* Blank space as wide as [text]: a tab for each tab, so the width matches
   however wide a tab is, and a space for each other character. [text] is
   UTF-8, so a character of several bytes still gets one space. *)
let blank_like text =
  Text.characters text
  |> Seq.map (fun character ->
      if Uchar.equal character (Uchar.of_char '\t') then '\t' else ' ')
  |> String.of_seq

let format output ~input ~offset =
  let start = line_start input ~offset in
  let line = String.sub input start (line_end input ~offset - start) in
  let before_offset = String.sub input start (offset - start) in
  Format.fprintf output "  %s@\n  %s^@\n" line (blank_like before_offset)
