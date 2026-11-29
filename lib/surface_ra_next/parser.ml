open Angstrom
module Expression = Dovetail_core.Expression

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

(* A word: one letter, then any number of letters, digits or underscores.
   Reading the whole word before looking at it means [android] is never
   mistaken for [and]. *)
let word =
  satisfy is_letter >>= fun first_character ->
  take_while is_name_continuation >>| fun continuation ->
  String.make 1 first_character ^ continuation

(* Words with a fixed meaning inside expressions, which can't be used as
   names anywhere. *)
let reserved_words = [ "and"; "or"; "not"; "true"; "false" ]

(* A name: a word that isn't reserved. *)
let name =
  word >>= fun word ->
  if List.mem word reserved_words then
    fail (Printf.sprintf "%S is a reserved word" word)
  else return word

(* [true] or [false]. *)
let boolean =
  word >>= function
  | "true" -> return (Ast.Literal (Bool true))
  | "false" -> return (Ast.Literal (Bool false))
  | _ -> fail "expected true or false"

(* A signed integer: an optional minus sign, then digits. Fails on a value
   that doesn't fit in an int64, rather than wrapping. *)
let integer =
  option "" (string "-") >>= fun sign ->
  take_while1 is_digit >>= fun digits ->
  match Int64.of_string_opt (sign ^ digits) with
  | Some number -> return (Ast.Literal (Int64 number))
  | None -> fail "integer out of range"

(* One character of a string: an escaped quote or backslash, or any other
   character except those two. Any other escape is an error. *)
let string_character =
  char '\\' *> (char '"' <|> char '\\' <|> fail "unrecognised escape sequence")
  <|> satisfy (fun character -> character <> '"' && character <> '\\')

(* A double-quoted string. *)
let string_literal =
  char '"' *> many string_character <* char '"' >>| fun characters ->
  Ast.Literal (String (String.of_seq (List.to_seq characters)))

(* The six comparison operators. [<] and [>] look one character ahead, so
   [<=], [<>] and [>=] are never read as [<] or [>]. *)
let comparison_operator : Expression.comparison_op t =
  peek_char >>= function
  | Some '=' -> char '=' *> return Expression.Equal
  | Some '<' -> (
      char '<' *> peek_char >>= function
      | Some '>' -> char '>' *> return Expression.NotEqual
      | Some '=' -> char '=' *> return Expression.LessEqual
      | _ -> return Expression.Less)
  | Some '>' -> (
      char '>' *> peek_char >>= function
      | Some '=' -> char '=' *> return Expression.GreaterEqual
      | _ -> return Expression.Greater)
  | _ -> fail "expected a comparison operator"

(* A label: a name followed directly by a colon, as in [on:]. *)
let label = name <* char ':'

(* One argument of a call: an optional label, then an expression.
   [expression] parses the argument's expression, and is passed in because
   expressions contain calls. *)
let argument expression =
  option None (label <* whitespace >>| Option.some) >>= fun label ->
  expression >>| fun value : Ast.argument -> { label; value }

(* The parenthesised, comma-separated argument list of a call. The opening
   parenthesis must follow the function's name with no space between. *)
let argument_list expression =
  char '(' *> whitespace
  *> sep_by (whitespace *> char ',' *> whitespace) (argument expression)
  <* whitespace <* char ')'

(* Something starting with a name: a qualified name, a call, or a bare name. *)
let named_value expression =
  name >>= fun first ->
  char '.' *> name
  >>| (fun name -> Ast.Qualified_name { qualifier = first; name })
  <|> ( argument_list expression >>| fun arguments ->
        Ast.Call { name = first; arguments } )
  <|> return (Ast.Name first)

(* A single value: a literal, or something starting with a name. *)
let value expression =
  peek_char >>= function
  | Some '"' -> string_literal
  | Some ('-' | '0' .. '9') -> integer
  | _ -> boolean <|> named_value expression

(* A value, optionally compared with a second value. Only one comparison is
   allowed, so [1 < id < 3] is an error rather than meaning something
   surprising. *)
let comparison expression =
  value expression >>= fun left ->
  option left
    ( whitespace *> comparison_operator >>= fun operator ->
      whitespace *> value expression >>| fun right ->
      Ast.Compare { left; operator; right } )

(* A pipeline stage: a call whose first argument will be the piped value.
   Returns a function that builds the call once that value is known. *)
let stage expression =
  name >>= fun name ->
  argument_list expression >>| fun arguments piped : Ast.t ->
  Call { name; arguments = { label = None; value = piped } :: arguments }

let pipe = whitespace *> char '|' *> whitespace

(* An expression: a comparison (or a single value) followed by any number of
   piped stages. The pipe binds most loosely of all. The pipe is removed here,
   so [a | f(b) | g(c)] becomes [g(f(a, b), c)]. *)
let expression =
  fix (fun expression ->
      comparison expression >>= fun first ->
      many (pipe *> stage expression) >>| fun stages ->
      List.fold_left (fun piped build_call -> build_call piped) first stages)

let program = whitespace *> expression <* whitespace <* end_of_input
let parse input = parse_string ~consume:All program input
