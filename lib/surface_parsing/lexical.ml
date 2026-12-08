open Angstrom

let is_letter character =
  (character >= 'a' && character <= 'z')
  || (character >= 'A' && character <= 'Z')

let is_digit character = character >= '0' && character <= '9'

let is_word_continuation character =
  is_letter character || is_digit character || character = '_'

let is_whitespace = function ' ' | '\t' | '\n' | '\r' -> true | _ -> false
let whitespace = skip_while is_whitespace

let expect character =
  char character <|> fail (Printf.sprintf "expected `%c`" character)

let comma_separated item =
  item >>= fun first ->
  many (whitespace *> char ',' *> commit *> whitespace *> item) >>| fun rest ->
  first :: rest

let integer =
  option "" (string "-") >>= fun sign ->
  take_while1 is_digit <|> fail "expected a digit" >>= fun digits ->
  match Int64.of_string_opt (sign ^ digits) with
  | Some number -> return number
  | None -> fail "integer out of range"
