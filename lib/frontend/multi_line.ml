module Surface_parsing = Dovetail_surface_parsing

(* What the scan has seen so far: how many brackets are open, whether it is
   inside a string, and the last character outside a string other than
   whitespace. *)
type scan = {
  open_brackets : int;
  is_in_string : bool;
  last_significant : char option;
}

(* The scan after [character], outside a string. *)
let step_outside_string scan character =
  let scan =
    if Surface_parsing.Lexical.is_whitespace character then scan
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

let is_unfinished_ra query =
  let scan =
    scan_from query 0
      { open_brackets = 0; is_in_string = false; last_significant = None }
  in
  scan.open_brackets > 0
  || match scan.last_significant with Some ('|' | ',') -> true | _ -> false

(* The last character of [query] outside a single-quoted string other than
   whitespace, if any. A doubled quote inside a string leaves the string and
   re-enters it, so it needs no special case. *)
let last_significant_outside_sql_string query =
  let step (is_in_string, last_significant) character =
    if character = '\'' then (not is_in_string, Some character)
    else if is_in_string || Surface_parsing.Lexical.is_whitespace character then
      (is_in_string, last_significant)
    else (is_in_string, Some character)
  in
  let is_in_string, last_significant =
    String.fold_left step (false, None) query
  in
  if is_in_string then None else last_significant

let is_unfinished_sql query =
  last_significant_outside_sql_string query <> Some ';'
