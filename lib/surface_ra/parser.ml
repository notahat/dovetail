(* Angstrom's [<|>], [option] and [many] backtrack on any failure and try
   something else, so on their own they would report the last alternative's
   failure, often a confusing "end_of_input", rather than the one that
   matters. The parsers below call [commit] straight after a token that
   leaves only one way forward, such as an opening parenthesis or [and].
   Alternatives that started before a commit are no longer tried, so a later
   failure is reported as it is. *)

open Angstrom
open Dovetail_core

type error = { message : string; offset : int }

let is_letter character =
  (character >= 'a' && character <= 'z')
  || (character >= 'A' && character <= 'Z')

let is_digit character = character >= '0' && character <= '9'

let is_name_continuation character =
  is_letter character || is_digit character || character = '_'

let is_whitespace = function ' ' | '\t' | '\n' | '\r' -> true | _ -> false

(* Zero or more whitespace characters. *)
let whitespace = skip_while is_whitespace

(* Exactly [character], failing with a message that names it. *)
let expect character =
  char character <|> fail (Printf.sprintf "expected %C" character)

(* A word: one letter, then any number of letters, digits or underscores.
   Reading the whole word before looking at it means [android] is never
   mistaken for [and]. *)
let word =
  satisfy is_letter <|> fail "expected a name" >>= fun first_character ->
  take_while is_name_continuation >>| fun continuation ->
  String.make 1 first_character ^ continuation

(* Words that join two values, as [and] does in [a and b]. *)
let binary_operator_words = [ "and"; "or"; "in" ]

(* Words that follow a value rather than start one: the binary operators,
   and [as], which names the value before it. *)
let words_after_a_value = "as" :: binary_operator_words

(* Words with a fixed meaning, which can't be used as names anywhere. Type
   names are reserved so that a type can be told from a value, as in
   [{id: int64}] and [{id: 1}]. [let] has no meaning yet. Reserving it means
   that adding [let] bindings won't break queries that use it as a name. *)
let reserved_words =
  words_after_a_value
  @ [ "not"; "let"; "true"; "false"; "none"; "int64"; "string"; "bool" ]

(* A name: a word that isn't reserved. *)
let name =
  word >>= fun word ->
  if List.mem word reserved_words then
    fail (Printf.sprintf "%S is a reserved word" word)
  else return word

(* The word [expected], as a whole word, such as the reserved word [and] or
   the [key] marker. *)
let keyword expected =
  word >>= fun found ->
  if String.equal found expected then return ()
  else fail (Printf.sprintf "expected %s" expected)

(* A literal written as a word: [true], [false], or [none] for a missing
   value. *)
let word_literal : Scalar.value t =
  word >>= function
  | "true" -> return (Scalar.Bool true)
  | "false" -> return (Scalar.Bool false)
  | "none" -> return Scalar.None
  | _ -> fail "expected true, false or none"

(* A signed integer: an optional minus sign, then digits. Fails on a value
   that doesn't fit in an int64, rather than wrapping. *)
let integer : Scalar.value t =
  option "" (string "-") >>= fun sign ->
  take_while1 is_digit <|> fail "expected a digit" >>= fun digits ->
  match Int64.of_string_opt (sign ^ digits) with
  | Some number -> return (Scalar.Int64 number)
  | None -> fail "integer out of range"

(* One character of a string: an escaped quote or backslash, or any other
   character except those two. Any other escape is an error. *)
let string_character =
  char '\\' *> commit
  *> (char '"' <|> char '\\' <|> fail "unrecognised escape sequence")
  <|> satisfy (fun character -> character <> '"' && character <> '\\')

(* A double-quoted string. *)
let string_literal : Scalar.value t =
  char '"' *> commit *> many string_character
  <* (char '"' <|> fail "unterminated string")
  >>| fun characters -> Scalar.String (String.of_seq (List.to_seq characters))

(* A constant: a string, an integer, [true], [false] or [none]. *)
let scalar =
  peek_char >>= function
  | Some '"' -> string_literal
  | Some ('-' | '0' .. '9') -> integer
  | _ -> word_literal <|> fail "expected a literal"

(* An attribute's name, bare or qualified, as in [id] or [users.id]. *)
let attribute_name : Row.column_reference t =
  name >>= fun first ->
  char '.' *> commit *> name
  >>| (fun name : Row.column_reference -> { qualifier = Some first; name })
  <|> return { Row.qualifier = None; name = first }

(* One of the scalar type names, such as [int64]. *)
let plain_type_name : Scalar.kind t =
  word >>= function
  | "int64" -> return (Int64 : Scalar.kind)
  | "string" -> return (String : Scalar.kind)
  | "bool" -> return (Bool : Scalar.kind)
  | _ -> fail "expected a type name"

(* A type: a scalar type name, then [?] straight after it for a type whose
   value may be missing, as in [string?]. Only one [?] is allowed. *)
let type_name : Scalar.kind t =
  plain_type_name >>= fun kind ->
  option kind (char '?' *> return (Scalar.Optional kind)) >>= fun kind ->
  peek_char >>= function
  | Some '?' -> commit *> fail "a type can be optional only once"
  | _ -> return kind

(* What follows an attribute's colon in braces: a value, as in [id: 1], or a
   type, as in [id: int64]. *)
type annotation = No_annotation | Value of Scalar.value | Type of Scalar.kind

(* A literal or a type name, as an annotation. *)
let value_or_type =
  let expected = "expected a literal or a type name" in
  peek_char >>= function
  | Some ('"' | '-' | '0' .. '9') -> scalar >>| fun value -> Value value
  | Some character when is_letter character ->
      type_name
      >>| (fun kind -> Type kind)
      <|> (word_literal >>| fun value -> Value value)
      <|> fail expected
  | _ -> fail expected

(* One entry in braces, which may belong to a row, as [id: 1] does, or to a
   heading, as [id], [id key] and [id: int64] do. Which one isn't known until
   after the closing brace. *)
type brace_entry = {
  attribute : Row.column_reference;
  annotation : annotation;
  is_key : bool;
}

(* A brace entry: an attribute name, then optionally a colon and a literal
   or type name, then optionally the [key] marker. The colon must follow the
   name with no space between, as a label's does. An entry with neither must
   be followed by a comma or the closing brace, so that [{id 1}] reports the
   missing colon. *)
let brace_entry =
  attribute_name >>= fun attribute ->
  option No_annotation (char ':' *> commit *> whitespace *> value_or_type)
  >>= fun annotation ->
  option false (take_while1 is_whitespace *> keyword "key" *> return true)
  >>= fun is_key ->
  let check_what_follows =
    match (annotation, is_key) with
    | No_annotation, false -> (
        whitespace *> peek_char >>= function
        | Some (',' | '}') -> return ()
        | _ -> fail "expected ':'")
    | _ -> return ()
  in
  check_what_follows >>| fun () -> { attribute; annotation; is_key }

(* The six comparison operators. [<] and [>] look one character ahead, so
   [<=], [<>] and [>=] are never read as [<] or [>]. *)
let comparison_operator : Expression.comparison_operator t =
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
let label = name <* char ':' <* commit

(* [value], optionally followed by [as] and a new name. [as] comes after the
   whole expression, so it binds more loosely than any operator in it. *)
let optionally_named value =
  option value
    ( take_while1 is_whitespace *> keyword "as" *> commit *> whitespace *> name
    >>| fun name -> Ast.As { value; name } )

(* One argument of a call: an optional label, then an expression, optionally
   named with [as]. [expression] parses the argument's expression, and is
   passed in because expressions contain calls. *)
let argument expression =
  option None (label <* whitespace >>| Option.some) >>= fun label ->
  expression >>= optionally_named >>| fun value : Ast.argument ->
  { label; value }

(* One or more [item]s separated by commas. An item must follow each comma,
   so a trailing comma is an error. *)
let comma_separated item =
  item >>= fun first ->
  many (whitespace *> char ',' *> commit *> whitespace *> item) >>| fun rest ->
  first :: rest

(* The parenthesised, comma-separated argument list of a call. The opening
   parenthesis must follow the function's name with no space between. The
   list is empty only when the closing parenthesis comes straight away, so a
   bad first argument is reported rather than skipped. *)
let argument_list expression =
  char '(' *> commit *> whitespace *> peek_char
  >>= ( function
  | Some ')' -> return []
  | _ -> comma_separated (argument expression) )
  <* whitespace <* expect ')'

(* One or more comma-separated brace entries, in braces. *)
let braces =
  expect '{' *> commit *> whitespace *> comma_separated brace_entry
  <* whitespace <* expect '}'

(* The value of each of [results], or a failure with the first error among
   them. *)
let all_or_first_error results =
  match
    List.find_map
      (function Error message -> Some message | Ok _ -> None)
      results
  with
  | Some message -> fail message
  | None -> return (List.filter_map Result.to_option results)

(* [entries] as a row's fields, or a failure naming the first entry that
   can't belong to a row. *)
let row_fields entries =
  let field entry =
    match entry with
    | { is_key = true; _ } -> Error "a row can't have a key"
    | { annotation = Value value; attribute; _ } -> Ok (attribute, value)
    | { annotation = No_annotation | Type _; attribute; _ } ->
        Error
          (Printf.sprintf "expected a value for %s"
             (Row.format_column_reference attribute))
  in
  all_or_first_error (List.map field entries)

(* [entries] as a heading, or a failure if any entry gives a value. *)
let heading entries =
  let heading_attribute { attribute; annotation; is_key } :
      (Ast.heading_attribute, string) result =
    match annotation with
    | Value _ -> Error "a heading can't give values"
    | No_annotation -> Ok { attribute; kind = None; is_key }
    | Type kind -> Ok { attribute; kind = Some kind; is_key }
  in
  all_or_first_error (List.map heading_attribute entries)

(* Whether [entries] start with a typed attribute, as [{id: int64}] does,
   which makes them a type rather than a row. *)
let starts_with_a_type entries =
  match entries with { annotation = Type _; _ } :: _ -> true | _ -> false

(* [entry]'s attribute and type, or an error naming an attribute with no
   type. *)
let attribute_type entry =
  match entry with
  | { annotation = Type kind; attribute; _ } -> Ok (attribute, kind)
  | { annotation = No_annotation | Value _; attribute; _ } ->
      Error
        (Printf.sprintf "expected a type for %s"
           (Row.format_column_reference attribute))

(* [entries] as a row type, or a failure naming the first entry that can't
   belong to one. *)
let row_type entries =
  let checked_attribute_type entry =
    if entry.is_key then Error "a row type can't have a key"
    else attribute_type entry
  in
  all_or_first_error (List.map checked_attribute_type entries)
  >>| fun attribute_types -> Ast.Row_type attribute_types

(* [entries] as a relation type, or a failure naming the first attribute
   with no type. *)
let relation_type entries =
  all_or_first_error (List.map attribute_type entries)
  >>| fun attribute_types ->
  let key =
    List.filter_map
      (fun entry -> if entry.is_key then Some entry.attribute else None)
      entries
  in
  Ast.Relation_type { attribute_types; key }

(* A row of a positional relation literal: comma-separated literals in
   parentheses, as in [(1, "Alice")]. *)
let positional_row =
  expect '(' *> commit *> whitespace *> comma_separated scalar
  <* whitespace <* expect ')'

(* The rows of a positional relation literal: comma-separated, in brackets.
   There may be none, as in [[]]. *)
let positional_rows =
  char '[' *> whitespace *> peek_char
  >>= ( function Some ']' -> return [] | _ -> comma_separated positional_row )
  <* whitespace <* expect ']'

(* Something starting with braces: a row literal, as in [{id: 1}], a row
   type, as in [{id: int64}], or a positional relation literal, whose
   heading is directly followed by its rows in brackets, as in
   [{id key, name}[(1, "Alice"), (2, "Bob")]]. *)
let braced_value =
  braces >>= fun entries ->
  peek_char >>= function
  | Some '[' ->
      heading entries >>= fun heading ->
      positional_rows >>| fun rows -> Ast.Positional_relation { heading; rows }
  | _ when starts_with_a_type entries -> row_type entries
  | _ -> row_fields entries >>| fun fields -> Ast.Row fields

(* Something in brackets: a relation type, which is one typed heading, as in
   [[{id: int64 key}]], or a relation literal with one or more
   comma-separated named rows, as in [[{id: 1}, {id: 2}]]. *)
let bracketed_value =
  char '[' *> commit *> whitespace *> braces >>= fun first_entries ->
  (if starts_with_a_type first_entries then relation_type first_entries
   else
     row_fields first_entries >>= fun first_row ->
     many
       (whitespace *> char ',' *> commit *> whitespace *> (braces >>= row_fields)
       )
     >>| fun rest -> Ast.Relation (first_row :: rest))
  <* whitespace <* expect ']'

(* Succeeds when the input starts a value, rather than an operator, a comma,
   a closing parenthesis or the end of the input. Consumes input when it
   succeeds, so it only suits deciding which error to report. *)
let starts_value =
  peek_char >>= function
  | Some ('"' | '-' | '(' | '{' | '[' | '0' .. '9') -> return ()
  | Some character when is_letter character ->
      word >>= fun word ->
      if List.mem word words_after_a_value then fail "expected a value"
      else return ()
  | _ -> fail "expected a value"

(* Something starting with a name: a qualified name, a call, or a bare name.
   Spacing before a call's parenthesis doesn't matter here. A bare name
   followed by another value would be a call without parentheses, which can
   only start a query or a stage, so it is an error. [argument_expression]
   parses each argument of a call. *)
let named_value argument_expression =
  name >>= fun first ->
  char '.' *> commit *> name
  >>| (fun name -> Ast.Qualified_name { qualifier = first; name })
  <|> ( whitespace *> argument_list argument_expression >>| fun arguments ->
        Ast.Call { name = first; arguments } )
  <|> take_while1 is_whitespace *> starts_value *> commit
      *> fail "a call inside an argument needs parentheses"
  <|> return (Ast.Name first)

(* A single value: a constant, a row, a relation, a type, a parenthesised
   expression, or something starting with a name. Parentheses only group, so
   they leave no node, but the expression inside them may be named with
   [as], as in [(users as u)]. [expression] parses the expression inside
   grouping parentheses, and [argument_expression] each argument of a call. *)
let value ~expression ~argument_expression =
  let literal = scalar >>| fun value -> Ast.Literal value in
  peek_char >>= function
  | Some ('"' | '-' | '0' .. '9') -> literal
  | Some '{' -> braced_value
  | Some '[' -> bracketed_value
  | Some '(' ->
      char '(' *> commit *> whitespace *> expression
      >>= optionally_named <* whitespace <* expect ')'
  | Some character when is_letter character ->
      literal <|> named_value argument_expression
  | _ -> fail "expected a value"

(* A [value], optionally followed by [??] and a default, as in [phone ?? ""].
   Defaults chain to the right, so [a ?? b ?? c] means [a ?? (b ?? c)]. *)
let defaulted value =
  fix (fun defaulted ->
      value >>= fun first ->
      option first
        ( whitespace *> string "??" *> commit *> whitespace *> defaulted
        >>| fun default -> Ast.Default { value = first; default } ))

(* A defaulted [value], optionally compared with a second one, or looked for
   in a subquery with [in], as in [id in ids]. Only one comparison or [in] is
   allowed, so [1 < id < 3] is an error rather than meaning something
   surprising. *)
let comparison value =
  let operand = defaulted value in
  operand >>= fun left ->
  let compare =
    whitespace *> comparison_operator >>= fun operator ->
    commit *> whitespace *> operand >>| fun right ->
    Ast.Compare { left; operator; right }
  in
  let look_up =
    take_while1 is_whitespace *> keyword "in" *> commit *> whitespace *> value
    >>| fun subquery -> Ast.In { value = left; subquery }
  in
  option left (compare <|> look_up)

(* A comparison, preceded by any number of [not]s. [not] binds more loosely
   than a comparison, so [not id = 1] means [not (id = 1)]. *)
let negation value =
  fix (fun negation ->
      keyword "not" *> commit *> whitespace *> negation
      >>| (fun operand -> Ast.Not operand)
      <|> comparison value)

(* One or more [operand]s joined by the reserved word [operator_word],
   grouped from the left, so [a and b and c] is [(a and b) and c]. *)
let chain operand ~operator_word ~combine =
  operand >>= fun first ->
  many (whitespace *> keyword operator_word *> commit *> whitespace *> operand)
  >>| fun rest -> List.fold_left combine first rest

(* A boolean expression over [value]s. [and] binds more tightly than [or], so
   [a or b and c] means [a or (b and c)]. *)
let disjunction value =
  let conjunction =
    chain (negation value) ~operator_word:"and" ~combine:(fun left right ->
        Ast.And (left, right))
  in
  chain conjunction ~operator_word:"or" ~combine:(fun left right ->
      Ast.Or (left, right))

(* The arguments of a call without parentheses: whitespace after the
   function's name, then comma-separated arguments running to the next pipe,
   closing parenthesis or the end of the input. [boolean_expression] parses
   each argument, so an argument can't contain a pipe. Fails without
   committing when no value follows the name, so the name can be read
   another way. *)
let arguments_without_parentheses boolean_expression =
  take_while1 is_whitespace *> comma_separated (argument boolean_expression)

(* A call without parentheses at the start of a whole expression, as in
   [restrict users, active]. Fails without committing when no value follows
   the name, as in [active and b] or [users | type], so the input can be read
   as a boolean expression instead. *)
let call_without_parentheses boolean_expression =
  name >>= fun name ->
  arguments_without_parentheses boolean_expression >>| fun arguments ->
  Ast.Call { name; arguments }

(* Fails, naming [function_name], when a boolean or comparison operator comes
   next. After a stage's parenthesised arguments, an operator means the user
   probably wanted the parenthesis to group the first argument. *)
let reject_operator_after_stage_call function_name =
  let binary_operator_word =
    word >>= fun word ->
    if List.mem word binary_operator_words then return ()
    else fail "expected an operator"
  in
  let operator = binary_operator_word <|> comparison_operator *> return () in
  whitespace *> operator *> commit
  *> fail
       (Printf.sprintf
          "`%s(` with no space opens an argument list; add a space to group \
           the first argument"
          function_name)
  <|> return ()

(* A pipeline stage: a call whose first argument will be the piped value. Its
   other arguments are in parentheses straight after its name, follow the
   name without parentheses, or are absent, as in [users | type]. A space
   before a parenthesis matters here: [restrict (a or b) and c] passes
   [(a or b) and c] as one argument, while [restrict(a or b) and c] is an
   error. Returns a function that builds the call once the piped value is
   known. *)
let stage ~boolean_expression ~argument_expression =
  name >>= fun name ->
  argument_list argument_expression
  <* reject_operator_after_stage_call name
  <|> arguments_without_parentheses boolean_expression
  <|> return []
  >>| fun arguments piped : Ast.t ->
  Call { name; arguments = { label = None; value = piped } :: arguments }

let pipe = whitespace *> char '|' *> commit *> whitespace

(* [head] followed by any number of piped stages. The pipe binds most loosely
   of all, and is removed here, so [a | f(b) | g(c)] becomes
   [g(f(a, b), c)]. *)
let pipeline head ~stage =
  head >>= fun first ->
  many (pipe *> stage) >>| fun stages ->
  List.fold_left (fun piped build_call -> build_call piped) first stages

(* A whole expression: the query itself, or the inside of grouping
   parentheses. It may start with a call without parentheses.

   Inside a call's parentheses, an argument expression may not, since that
   call's arguments would run on into the next argument. An argument
   expression can still pipe into stages without parentheses. Each form
   contains the other, through groups and calls, so they're defined
   together. *)
let expression =
  fix (fun expression ->
      let argument_expression =
        fix (fun argument_expression ->
            let boolean_expression =
              disjunction (value ~expression ~argument_expression)
            in
            pipeline boolean_expression
              ~stage:(stage ~boolean_expression ~argument_expression))
      in
      let boolean_expression =
        disjunction (value ~expression ~argument_expression)
      in
      pipeline
        (call_without_parentheses boolean_expression <|> boolean_expression)
        ~stage:(stage ~boolean_expression ~argument_expression))

(* The end of the input, or a failure naming the first character left over.
   Peeking rather than reading the character keeps the failure's offset on
   it. *)
let end_of_query =
  peek_char >>= function
  | None -> return ()
  | Some character -> fail (Printf.sprintf "unexpected %C" character)

let program = whitespace *> expression <* whitespace <* end_of_query

(* Runs [program] over the whole of [input], given to angstrom in one piece
   and marked complete. Matching angstrom's final state, rather than using
   [parse_string], keeps the bare failure message, without the ": " that
   [parse_string] puts before it. The unbuffered parser reports the offset of
   a failure directly; a single piece of input means nothing was committed
   before it, so the offset counts from the start of [input]. *)
let parse input =
  match Unbuffered.parse program with
  | Partial { continue; _ } -> (
      let buffer =
        Bigstringaf.of_string input ~off:0 ~len:(String.length input)
      in
      match continue buffer ~off:0 ~len:(String.length input) Complete with
      | Done (_, ast) -> Ok ast
      | Fail (offset, _, message) -> Error { message; offset }
      | Partial _ ->
          (* Marked [Complete], angstrom never asks for more input. *)
          assert false)
  | Done _ | Fail _ ->
      (* [program] starts by skipping whitespace, which waits for input. *)
      assert false
