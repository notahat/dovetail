(* What the scan has seen so far: how many brackets are open, whether it is
   inside a string, and the last character outside a string other than
   whitespace. *)
type scan = {
  open_brackets : int;
  is_in_string : bool;
  last_significant : char option;
}

let is_whitespace = function ' ' | '\t' | '\n' | '\r' -> true | _ -> false

(* The scan after [character], outside a string. *)
let step_outside_string scan character =
  let scan =
    if is_whitespace character then scan
    else { scan with last_significant = Some character }
  in
  match character with
  | '(' | '[' | '{' -> { scan with open_brackets = scan.open_brackets + 1 }
  | ')' | ']' | '}' -> { scan with open_brackets = scan.open_brackets - 1 }
  | '"' -> { scan with is_in_string = true }
  | _ -> scan

(* Scans [query] from [index], skipping the character after a backslash in a
   string. *)
let rec scan_from query index scan =
  if index >= String.length query then scan
  else
    let character = query.[index] in
    if not scan.is_in_string then
      scan_from query (index + 1) (step_outside_string scan character)
    else
      match character with
      | '\\' -> scan_from query (index + 2) scan
      | '"' -> scan_from query (index + 1) { scan with is_in_string = false }
      | _ -> scan_from query (index + 1) scan

let is_unfinished query =
  let scan =
    scan_from query 0
      { open_brackets = 0; is_in_string = false; last_significant = None }
  in
  scan.open_brackets > 0
  || match scan.last_significant with Some ('|' | ',') -> true | _ -> false
