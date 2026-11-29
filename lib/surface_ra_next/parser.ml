open Angstrom

type error = string

let is_letter character =
  (character >= 'a' && character <= 'z')
  || (character >= 'A' && character <= 'Z')

let is_digit character = character >= '0' && character <= '9'

let is_name_continuation character =
  is_letter character || is_digit character || character = '_'

let is_whitespace = function ' ' | '\t' | '\n' | '\r' -> true | _ -> false

(* Zero or more whitespace characters. *)
let whitespace = skip_while is_whitespace

(* A name: one letter, then any number of letters, digits or underscores. *)
let name =
  satisfy is_letter >>= fun first_character ->
  take_while is_name_continuation >>| fun continuation ->
  String.make 1 first_character ^ continuation

let query = name >>| fun table_name -> Ast.Name table_name
let program = whitespace *> query <* whitespace <* end_of_input
let parse input = parse_string ~consume:All program input
