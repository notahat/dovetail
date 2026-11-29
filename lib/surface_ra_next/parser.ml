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

(* A label: a name followed directly by a colon, as in [on:]. *)
let label = name <* char ':'

(* One argument of a call: an optional label, then a value. [value] parses
   the argument's value, and is passed in because values contain calls. *)
let argument value =
  option None (label <* whitespace >>| Option.some) >>= fun label ->
  value >>| fun value : Ast.argument -> { label; value }

(* The parenthesised, comma-separated argument list of a call. The opening
   parenthesis must follow the function's name with no space between. *)
let argument_list value =
  char '(' *> whitespace
  *> sep_by (whitespace *> char ',' *> whitespace) (argument value)
  <* whitespace <* char ')'

(* A value: a call, or a bare name. *)
let value =
  fix (fun value ->
      name >>= fun name ->
      option (Ast.Name name)
        (argument_list value >>| fun arguments -> Ast.Call { name; arguments }))

let program = whitespace *> value <* whitespace <* end_of_input
let parse input = parse_string ~consume:All program input
