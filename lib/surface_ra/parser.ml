(* Angstrom's [<|>], [option] and [many] backtrack on any failure and try
   something else, so on their own they would report the last alternative's
   failure, often a confusing "end_of_input", rather than the one that
   matters. The parsers below call [commit] straight after a token that
   leaves only one way forward, such as an opening parenthesis or [and].
   Alternatives that started before a commit are no longer tried, so a later
   failure is reported as it is. *)

open Angstrom
open Dovetail_core
module Surface_parsing = Dovetail_surface_parsing
module Lexical = Surface_parsing.Lexical

(* A word: one letter, then any number of letters, digits or underscores.
   Reading the whole word before looking at it means [android] is never
   mistaken for [and]. *)
let word =
  satisfy Lexical.is_letter <|> fail "expected a name"
  >>= fun first_character ->
  take_while Lexical.is_word_continuation >>| fun continuation ->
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
  @ [ "not"; "let"; "true"; "false"; "none"; "int64"; "string"; "bool"; "uuid" ]

(* A name: a word that isn't reserved. *)
let name =
  word >>= fun word ->
  if List.mem word reserved_words then
    fail (Printf.sprintf "`%s` is a reserved word" word)
  else return word

(* The word [expected], as a whole word, such as [and] or [key]. *)
let keyword expected =
  word >>= fun found ->
  if String.equal found expected then return ()
  else fail (Printf.sprintf "expected `%s`" expected)

(* A literal written as a word: [true], [false], or [none] for a missing
   value. *)
let word_literal : Scalar.value t =
  word >>= function
  | "true" -> return (Scalar.Bool true)
  | "false" -> return (Scalar.Bool false)
  | "none" -> return Scalar.None
  | _ -> fail "expected `true`, `false` or `none`"

let integer : Scalar.value t =
  Lexical.integer >>| fun number -> Scalar.Int64 number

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

(* A UUID, written without quotes as 8, 4, 4, 4 and 12 hex digits joined by
   hyphens. It can start like an integer or a name, so it has to be tried
   before either. Nothing else that parses has 8 hex digits and then a
   hyphen, so anything that does is reported as a malformed UUID rather than
   read another way. *)
let uuid : Scalar.value t =
  let is_uuid_character = function
    | '0' .. '9' | 'a' .. 'f' | 'A' .. 'F' | '-' -> true
    | _ -> false
  in
  let starts_like_a_uuid text = String.index_opt text '-' = Some 8 in
  take_while1 is_uuid_character >>= fun text ->
  match Uuidm.of_string text with
  | Some uuid when String.length text = 36 -> return (Scalar.Uuid uuid)
  | (Some _ | None) when starts_like_a_uuid text ->
      commit *> fail "expected a UUID, as 8-4-4-4-12 hex digits"
  | Some _ | None -> fail "expected a UUID"

(* A constant: a string, a UUID, an integer, [true], [false] or [none]. *)
let scalar =
  peek_char >>= function
  | Some '"' -> string_literal
  | Some ('-' | '0' .. '9') -> uuid <|> integer
  | _ -> uuid <|> word_literal <|> fail "expected a literal"

(* An attribute's name, bare or qualified, as in [id] or [users.id]. *)
let attribute_name : Row.attribute_reference t =
  name >>= fun first ->
  char '.' *> commit *> name
  >>| (fun name : Row.attribute_reference -> { qualifier = Some first; name })
  <|> return { Row.qualifier = None; name = first }

(* One of the scalar type names, such as [int64]. *)
let plain_type_name : Scalar.kind t =
  word >>= function
  | "int64" -> return (Int64 : Scalar.kind)
  | "string" -> return (String : Scalar.kind)
  | "bool" -> return (Bool : Scalar.kind)
  | "uuid" -> return (Uuid : Scalar.kind)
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
  | Some character when Lexical.is_letter character ->
      type_name
      >>| (fun kind -> Type kind)
      <|> (scalar >>| fun value -> Value value)
      <|> fail expected
  | _ -> fail expected

(* The word [key], which starts a key, and any whitespace before it. *)
let start_of_key = Lexical.whitespace *> keyword "key" *> commit

(* Fails with [message] if a key comes next, somewhere it can't go. *)
let reject_key message = start_of_key *> fail message <|> return ()

(* Fails if a key comes next, inside a relation or relation type that isn't
   finished yet. *)
let reject_key_before_closing_bracket =
  reject_key "a key goes after the closing bracket, as in `[...] key {id}`"

(* One entry in braces, which may belong to a row, as [id: 1] does, or to a
   heading, as [id] and [id: int64] do. Which one isn't known until after the
   closing brace. *)
type brace_entry = {
  reference : Row.attribute_reference;
  annotation : annotation;
}

(* A brace entry: an attribute name, then optionally a colon and a literal
   or type name. The colon must follow the name with no space between, as a
   label's does. An entry with neither must be followed by a comma or the
   closing brace, so that [{id 1}] reports the missing colon. A key written
   here, as in [{id: int64 key}], fails with where to put it instead. *)
let brace_entry =
  attribute_name >>= fun reference ->
  option No_annotation
    (char ':' *> commit *> Lexical.whitespace *> value_or_type)
  >>= fun annotation ->
  let check_what_follows =
    match annotation with
    | No_annotation -> (
        Lexical.whitespace *> peek_char >>= function
        | Some (',' | '}') -> return ()
        | _ -> fail "expected `:`")
    | Value _ | Type _ -> return ()
  in
  reject_key_before_closing_bracket *> check_what_follows >>| fun () ->
  { reference; annotation }

(* The six comparison operators. [<] and [>] look one character ahead, so
   [<=], [<>] and [>=] are never read as [<] or [>]. *)
let comparison_operator : Expression.comparison_operator t =
  peek_char >>= function
  | Some '=' -> char '=' *> return Expression.Equal
  | Some '<' -> (
      char '<' *> peek_char >>= function
      | Some '>' -> char '>' *> return Expression.Not_equal
      | Some '=' -> char '=' *> return Expression.Less_equal
      | _ -> return Expression.Less)
  | Some '>' -> (
      char '>' *> peek_char >>= function
      | Some '=' -> char '=' *> return Expression.Greater_equal
      | _ -> return Expression.Greater)
  | _ -> fail "expected a comparison operator"

(* A label: a name followed directly by a colon, as in [on:]. *)
let label = name <* char ':' <* commit

(* [value], optionally followed by [as] and a new name. [as] comes after the
   whole expression, so it binds more loosely than any operator in it. *)
let optionally_named value =
  option value
    ( take_while1 Lexical.is_whitespace
    *> keyword "as" *> commit *> Lexical.whitespace *> name
    >>| fun name -> Ast.As { value; name } )

(* One argument of a call: an optional label, then an expression, optionally
   named with [as]. [expression] parses the argument's expression, and is
   passed in because expressions contain calls. *)
let argument expression =
  option None (label <* Lexical.whitespace >>| Option.some) >>= fun label ->
  expression >>= optionally_named >>| fun value : Ast.argument ->
  { label; value }

(* The parenthesised, comma-separated argument list of a call. The opening
   parenthesis must follow the function's name with no space between. The
   list is empty only when the closing parenthesis comes straight away, so a
   bad first argument is reported rather than skipped. *)
let argument_list expression =
  char '(' *> commit *> Lexical.whitespace *> peek_char
  >>= ( function
  | Some ')' -> return []
  | _ -> Lexical.comma_separated (argument expression) )
  <* Lexical.whitespace <* Lexical.expect ')'

(* One or more comma-separated brace entries, in braces. *)
let braces =
  Lexical.expect '{' *> commit *> Lexical.whitespace
  *> Lexical.comma_separated brace_entry
  <* Lexical.whitespace <* Lexical.expect '}'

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

(* [entries] as a row's attribute values, or a failure naming the first entry
   that can't belong to a row. *)
let row_attribute_values entries =
  let attribute_value entry =
    match entry with
    | { annotation = Value value; reference } -> Ok (reference, value)
    | { annotation = No_annotation | Type _; reference } ->
        Error
          (Printf.sprintf "expected a value for %S"
             (Row.attribute_reference_to_string reference))
  in
  all_or_first_error (List.map attribute_value entries)

(* [entries] as a heading, or a failure if any entry gives a value. *)
let heading entries =
  let heading_attribute { reference; annotation } :
      (Ast.heading_attribute, string) result =
    match annotation with
    | Value _ -> Error "a heading can't give values"
    | No_annotation -> Ok { reference; kind = None }
    | Type kind -> Ok { reference; kind = Some kind }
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
  | { annotation = Type kind; reference } -> Ok (reference, kind)
  | { annotation = No_annotation | Value _; reference } ->
      Error
        (Printf.sprintf "expected a type for %S"
           (Row.attribute_reference_to_string reference))

(* [entries] as a row type, or a failure naming the first entry that can't
   belong to one. *)
let row_type entries =
  all_or_first_error (List.map attribute_type entries)
  >>| fun attribute_types -> Ast.Row_type attribute_types

(* [entries] as a relation type's attributes, or a failure naming the first
   with no type. *)
let relation_attribute_types entries =
  all_or_first_error (List.map attribute_type entries)

(* The key that may follow a relation's closing bracket, as in [key {id}], or
   no attributes when none does. *)
let relation_key : Row.attribute_reference list t =
  let key =
    start_of_key *> Lexical.whitespace *> Lexical.expect '{'
    *> Lexical.whitespace
    *> Lexical.comma_separated attribute_name
    <* Lexical.whitespace <* Lexical.expect '}'
  in
  option [] key >>= fun references ->
  start_of_key *> fail "a relation can have only one key" <|> return references

(* A row of a positional relation literal: comma-separated literals in
   parentheses, as in [(1, "Alice")]. *)
let positional_row =
  Lexical.expect '(' *> commit *> Lexical.whitespace
  *> Lexical.comma_separated scalar
  <* Lexical.whitespace <* Lexical.expect ')'

(* The rows of a positional relation literal: comma-separated, in brackets.
   There may be none, as in [[]]. *)
let positional_rows =
  char '[' *> Lexical.whitespace *> peek_char
  >>= ( function
  | Some ']' -> return []
  | _ -> Lexical.comma_separated positional_row )
  <* Lexical.whitespace <* Lexical.expect ']'

(* Something starting with braces: a row literal, as in [{id: 1}], a row
   type, as in [{id: int64}], or a positional relation literal, whose
   heading is directly followed by its rows in brackets, as in
   [{id, name}[(1, "Alice"), (2, "Bob")]], then perhaps a key.

   Only a heading can have an attribute with neither a value nor a type, so a
   key straight after one has been written before the rows. *)
let braced_value =
  braces >>= fun entries ->
  let has_bare_attribute =
    List.exists (fun entry -> entry.annotation = No_annotation) entries
  in
  (if has_bare_attribute then reject_key_before_closing_bracket else return ())
  *> peek_char
  >>= function
  | Some '[' ->
      heading entries >>= fun heading ->
      positional_rows >>= fun rows ->
      relation_key >>| fun key -> Ast.Positional_relation { heading; key; rows }
  | _ when starts_with_a_type entries ->
      row_type entries <* reject_key "a row type can't have a key"
  | _ ->
      row_attribute_values entries <* reject_key "a row can't have a key"
      >>| fun attribute_values -> Ast.Row attribute_values

(* Something in brackets: a relation type, which is one typed heading, as in
   [[{id: int64}] key {id}], or a relation literal with one or more
   comma-separated named rows, as in [[{id: 1}, {id: 2}]]. Either may have a
   key after the closing bracket. *)
let bracketed_value =
  char '[' *> commit *> Lexical.whitespace *> braces >>= fun first_entries ->
  let close =
    reject_key_before_closing_bracket *> Lexical.whitespace
    *> Lexical.expect ']'
  in
  if starts_with_a_type first_entries then
    relation_attribute_types first_entries <* close >>= fun attribute_types ->
    relation_key >>| fun key -> Ast.Relation_type { attribute_types; key }
  else
    row_attribute_values first_entries >>= fun first_row ->
    many
      (Lexical.whitespace *> char ',' *> commit *> Lexical.whitespace
      *> (braces >>= row_attribute_values))
    <* close
    >>= fun rest ->
    relation_key >>| fun key -> Ast.Relation { rows = first_row :: rest; key }

(* Succeeds when the input starts a value, rather than an operator, a comma,
   a closing parenthesis or the end of the input. Consumes input when it
   succeeds, so it only suits deciding which error to report. *)
let starts_value =
  peek_char >>= function
  | Some ('"' | '-' | '(' | '{' | '[' | '0' .. '9') -> return ()
  | Some character when Lexical.is_letter character ->
      word >>= fun word ->
      if List.mem word words_after_a_value then fail "expected a value"
      else return ()
  | _ -> fail "expected a value"

(* Fails if a key comes next, where the only thing it could belong to is a
   query. Looks for [key] and an opening brace, since [key] on its own may be a
   name. *)
let reject_key_on_a_query =
  Lexical.whitespace *> keyword "key" *> Lexical.whitespace *> char '{'
  *> commit
  *> fail "only a relation literal or type can be given a key"
  <|> return ()

(* Something starting with a name: a qualified name, a call, or a bare name.
   Spacing before a call's parenthesis doesn't matter here. A bare name
   followed by another value would be a call without parentheses, which can
   only start a query or a stage, so it is an error. [argument_expression]
   parses each argument of a call.

   Checks for a key after a bare name, as in [project name key {name}], before
   looking for another value, since [key] would be read as one. *)
let named_value argument_expression =
  name >>= fun first ->
  char '.' *> commit *> name
  >>| (fun name -> Ast.Qualified_name { qualifier = first; name })
  <|> ( Lexical.whitespace *> argument_list argument_expression
      >>| fun arguments -> Ast.Call { name = first; arguments } )
  <|> reject_key_on_a_query
      *> take_while1 Lexical.is_whitespace
      *> starts_value *> commit
      *> fail "a call inside an argument needs parentheses"
  <|> return (Ast.Name first)

(* A single value: a constant, a row, a relation, a type, a parenthesised
   expression, or something starting with a name. Parentheses only group, so
   they leave no node, but the expression inside them may be named with
   [as], as in [(users as u)]. [expression] parses the expression inside
   grouping parentheses, and [argument_expression] each argument of a call.

   Relation literals and types read their own keys, so a key after any value is
   on a query. So is a key where a value should start: in [authors key {id}],
   [authors] has been read as a function, and [key] would be its argument. *)
let value ~expression ~argument_expression =
  let literal = scalar >>| fun value -> Ast.Literal value in
  let any_value =
    peek_char >>= function
    | Some ('"' | '-' | '0' .. '9') -> literal
    | Some '{' -> braced_value
    | Some '[' -> bracketed_value
    | Some '(' ->
        char '(' *> commit *> Lexical.whitespace *> expression
        >>= optionally_named <* Lexical.whitespace <* Lexical.expect ')'
    | Some character when Lexical.is_letter character ->
        literal <|> named_value argument_expression
    | _ -> fail "expected a value"
  in
  reject_key_on_a_query *> any_value <* reject_key_on_a_query

(* A [value], optionally followed by [??] and a default, as in [phone ?? ""].
   Defaults chain to the right, so [a ?? b ?? c] means [a ?? (b ?? c)]. *)
let defaulted value =
  fix (fun defaulted ->
      value >>= fun first ->
      option first
        ( Lexical.whitespace *> string "??" *> commit *> Lexical.whitespace
          *> defaulted
        >>| fun default -> Ast.Default { value = first; default } ))

(* A defaulted [value], optionally compared with a second one, or looked for
   in a subquery with [in], as in [id in ids]. Only one comparison or [in] is
   allowed, so [1 < id < 3] is an error rather than meaning something
   surprising. *)
let comparison value =
  let operand = defaulted value in
  operand >>= fun left ->
  let compare =
    Lexical.whitespace *> comparison_operator >>= fun operator ->
    commit *> Lexical.whitespace *> operand >>| fun right ->
    Ast.Compare { left; operator; right }
  in
  let look_up =
    take_while1 Lexical.is_whitespace
    *> keyword "in" *> commit *> Lexical.whitespace *> value
    >>| fun subquery -> Ast.In { value = left; subquery }
  in
  option left (compare <|> look_up)

(* A comparison, preceded by any number of [not]s. [not] binds more loosely
   than a comparison, so [not id = 1] means [not (id = 1)]. *)
let negation value =
  fix (fun negation ->
      keyword "not" *> commit *> Lexical.whitespace *> negation
      >>| (fun operand -> Ast.Not operand)
      <|> comparison value)

(* One or more [operand]s joined by the reserved word [operator_word],
   grouped from the left, so [a and b and c] is [(a and b) and c]. *)
let chain operand ~operator_word ~combine =
  operand >>= fun first ->
  many
    (Lexical.whitespace *> keyword operator_word *> commit *> Lexical.whitespace
   *> operand)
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
  take_while1 Lexical.is_whitespace
  *> Lexical.comma_separated (argument boolean_expression)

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
  Lexical.whitespace *> operator *> commit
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
  <* reject_key_on_a_query
  <|> arguments_without_parentheses boolean_expression
  <|> return []
  >>| fun arguments piped : Ast.t ->
  Call { name; arguments = { label = None; value = piped } :: arguments }

let pipe = Lexical.whitespace *> char '|' *> commit *> Lexical.whitespace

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
  | Some character -> fail (Printf.sprintf "unexpected `%c`" character)

let program =
  Lexical.whitespace *> expression <* Lexical.whitespace <* end_of_query

let parse input = Surface_parsing.Parse.run program input
