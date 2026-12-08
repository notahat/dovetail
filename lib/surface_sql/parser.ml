(* Angstrom's [<|>], [option] and [many] backtrack on any failure and try
   something else, so on their own they would report the last alternative's
   failure, often at a later point in the input, rather than the one that
   matters. The parsers below call [commit] straight after a token that
   leaves only one way forward, such as [WHERE] or a comparison operator.
   Alternatives that started before a commit are no longer tried, so a later
   failure is reported as it is. *)

open Angstrom
open Dovetail_core

type error = { message : string; offset : int }

let is_letter character =
  (character >= 'a' && character <= 'z')
  || (character >= 'A' && character <= 'Z')

let is_digit character = character >= '0' && character <= '9'

let is_identifier_continuation character =
  is_letter character || is_digit character || character = '_'

let is_whitespace = function ' ' | '\t' | '\n' | '\r' -> true | _ -> false

(* Consume zero or more whitespace characters. Succeeds even when no
   whitespace is present, so it can sit between tokens as an optional
   separator. *)
let whitespace = skip_while is_whitespace

(* Exactly [character], failing with a message that names it. *)
let expect character =
  char character <|> fail (Printf.sprintf "expected %C" character)

(* The keywords, in lowercase. They can't be used as identifiers, so a
   misplaced keyword is reported as one rather than read as a column. The
   outer join words are reserved even though outer joins aren't supported,
   so [users LEFT JOIN orders] is an error rather than a join of [users]
   under the alias [LEFT]. *)
let keywords =
  [
    "select";
    "from";
    "where";
    "as";
    "and";
    "or";
    "not";
    "true";
    "false";
    "join";
    "inner";
    "cross";
    "on";
    "left";
    "right";
    "full";
    "outer";
  ]

(* An identifier: one letter, then any number of letters, digits, or
   underscores, and not a keyword in any case. Returned verbatim:
   identifiers are case-sensitive, matched byte-for-byte against the
   catalog. *)
let identifier =
  satisfy is_letter >>= fun first_character ->
  take_while is_identifier_continuation >>= fun continuation ->
  let word = String.make 1 first_character ^ continuation in
  if List.mem (String.lowercase_ascii word) keywords then
    fail (Printf.sprintf "%S is a reserved word" word)
  else return word

(* Match a single character case-insensitively. Used to assemble the
   case-insensitive keyword matcher; SQL keywords ignore case
   ([SELECT] = [select] = [SeLeCt]). *)
let character_ignoring_case expected =
  satisfy (fun character ->
      Char.lowercase_ascii character = Char.lowercase_ascii expected)
  *> return ()

(* Match a keyword case-insensitively, then require a word break (a
   non-identifier character or end of input) afterwards. [name] is the
   canonical lowercase spelling. The word break is what stops [keyword "from"]
   from matching the leading [from] of an identifier like [fromage]. Fails
   naming the keyword in uppercase. *)
let keyword name =
  let word_break =
    peek_char >>= function
    | Some character when is_identifier_continuation character -> fail ""
    | Some _ | None -> return ()
  in
  String.fold_left
    (fun matched_so_far character ->
      matched_so_far *> character_ignoring_case character)
    (return ()) name
  *> word_break
  <|> fail (Printf.sprintf "expected %s" (String.uppercase_ascii name))

(* A signed int64 literal: optional leading minus, then one or more digits.
   Fails (rather than producing a wrong value) on inputs that overflow int64,
   since [Int64.of_string_opt] handles range checking. *)
let int64_literal =
  option "" (string "-") >>= fun sign ->
  take_while1 is_digit <|> fail "expected a digit" >>= fun digits ->
  match Int64.of_string_opt (sign ^ digits) with
  | Some number -> return (Scalar.Int64 number)
  | None -> fail "int64 literal out of range"

(* A bool literal. [TRUE] and [FALSE] are keywords, so they are matched
   case-insensitively and require a word break afterwards -- [trueish] is a
   column reference, not the [TRUE] literal followed by [ish]. *)
let bool_literal =
  keyword "true" *> return (Scalar.Bool true)
  <|> keyword "false" *> return (Scalar.Bool false)

(* A single-quoted string literal. SQL's quote convention is single quotes;
   the double-quoted form is not a string here. Embedded quotes (SQL's ['']
   doubling) are not yet handled, so a string containing a quote is a parse
   error rather than silently mis-parsed. *)
let string_literal =
  char '\'' *> take_while (fun character -> character <> '\'')
  <* (char '\'' <|> fail "unterminated string")
  >>| fun text -> Scalar.String text

(* A column reference: a bare name, as in [id], or a qualifier and a name
   joined by a dot with no spaces, as in [users.id]. Once the dot is read, a
   name must follow. *)
let column_reference =
  let name_after_dot =
    peek_char >>= function
    | Some character when is_letter character -> identifier
    | _ -> fail "expected a column name after '.'"
  in
  identifier >>= fun first_name ->
  option None (char '.' *> commit *> name_after_dot >>| Option.some)
  >>| function
  | None -> ({ qualifier = None; name = first_name } : Row.column_reference)
  | Some name -> { qualifier = Some first_name; name }

(* The six comparison operators. Dispatched by lookahead on the leading
   character, with a second lookahead disambiguating [<]/[<=]/[<>] and
   [>]/[>=]. Both [<>] and [!=] produce [NotEqual]. *)
let comparison_operator =
  peek_char >>= function
  | Some '=' -> char '=' *> return Expression.Equal
  | Some '!' -> char '!' *> expect '=' *> return Expression.NotEqual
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

(* The predicate grammar, built bottom-up inside [fix] so an atom can recurse
   into the full expression via parens. From loosest to tightest precedence:
   [or], [and], [not], comparison, then the atomic [term]. The five tiers live
   as nested [let]s inside one [fix] so the precedence chain reads top-to-bottom
   in one place, matching the relational-algebra surface's expression parser.
   That makes the function long, deliberately. *)
let expression =
  fix (fun expression ->
      (* A single atom: a literal, a column reference, or a parenthesised
         sub-expression. [TRUE] / [FALSE] start with a letter that would
         otherwise begin an identifier, so on a leading letter the bool literal
         is tried first, falling back to a column reference. *)
      let term =
        peek_char >>= function
        | Some '\'' ->
            string_literal >>| fun literal_value -> Ast.Literal literal_value
        | Some character when character = '-' || is_digit character ->
            int64_literal >>| fun literal_value -> Ast.Literal literal_value
        | Some character when is_letter character ->
            bool_literal
            >>| (fun literal_value -> Ast.Literal literal_value)
            <|> (column_reference >>| fun reference -> Ast.Column reference)
        | Some '(' ->
            char '(' *> commit *> whitespace *> expression
            <* whitespace <* expect ')'
        | _ -> fail "expected a column reference, literal, or '('"
      in
      (* A comparison: a term, optionally followed by a comparison operator and
         a second term. The term alone is a valid predicate atom; the kind
         check happens at the logical layer, not at parse time. *)
      let comparison_expression =
        term >>= fun left ->
        let with_comparison =
          whitespace *> comparison_operator >>= fun operator ->
          commit *> whitespace *> term >>| fun right ->
          Ast.Compare { left; operator; right }
        in
        with_comparison <|> return left
      in
      (* A [NOT]-prefixed expression: the prefix may stack and binds tighter
         than [AND] / [OR] but looser than comparison ([NOT a = 5] is
         [NOT (a = 5)]). *)
      let not_expression =
        fix (fun not_expression ->
            keyword "not" *> commit *> whitespace *> not_expression
            >>| (fun operand -> Ast.Not operand)
            <|> comparison_expression)
      in
      (* An [AND]-chain: one or more [NOT]-expressions joined by [AND],
         left-associative. *)
      let and_expression =
        not_expression >>= fun first ->
        many
          (whitespace *> keyword "and" *> commit *> whitespace *> not_expression)
        >>| fun rest ->
        List.fold_left
          (fun accumulator next -> Ast.And (accumulator, next))
          first rest
      in
      (* The top of the predicate grammar: one or more [AND]-chains joined by
         [OR], left-associative. *)
      and_expression >>= fun first ->
      many (whitespace *> keyword "or" *> commit *> whitespace *> and_expression)
      >>| fun rest ->
      List.fold_left
        (fun accumulator next -> Ast.Or (accumulator, next))
        first rest)

(* An optional [WHERE <predicate>] clause. Returns [Some predicate] when
   present, [None] otherwise; the leading whitespace and [where] keyword are
   consumed only on a match, so [option] cleanly rewinds when no clause
   follows. *)
let where_clause =
  option None
    ( whitespace *> keyword "where" *> commit *> whitespace *> expression
    >>| fun predicate -> Some predicate )

(* An optional alias after a column or a table: written straight after it, as
   in [users u], or after [AS], as in [users AS u]. A keyword such as [FROM]
   or [WHERE] can't be an identifier, so it ends the item rather than being
   read as an alias. *)
let optional_alias =
  let alias_after_as =
    keyword "as" *> commit *> whitespace
    *> (identifier <|> fail "expected an alias after AS")
  in
  option None (whitespace *> (alias_after_as <|> identifier) >>| Option.some)

(* An item in the select list: every column of a table, as in [users.*], or
   a column with an optional alias, as in [name AS customer]. [users.*] is
   tried first; it commits to nothing, so [users.id] falls back to a column. *)
let select_item =
  let every_column_of =
    identifier <* char '.' <* char '*' >>| fun qualifier : Ast.select_item ->
    Every_column_of qualifier
  in
  let column =
    column_reference >>= fun column ->
    optional_alias >>| fun alias : Ast.select_item ->
    Named_column { column; alias }
  in
  every_column_of <|> column

(* The select list: either [*] (every column) or a non-empty comma-separated
   list of columns, in the order written. The leading [*] is tried first; on
   a non-[*] input the column list is parsed, requiring at least one column
   and a column after every comma, so leading and trailing commas are
   rejected. *)
let select_list =
  char '*' *> return Ast.All
  <|> ( select_item >>= fun first_item ->
        many (whitespace *> char ',' *> commit *> whitespace *> select_item)
        >>| fun more_items -> Ast.Columns (first_item :: more_items) )
  <|> fail "expected * or a column name"

(* A table in the [FROM] list, with an optional alias, as in [users u]. *)
let from_item =
  identifier <|> fail "expected a table name" >>= fun table_name ->
  optional_alias >>| fun alias : Ast.from_item -> { table_name; alias }

(* An outer join, which fails naming its kind, since outer joins need SQL's
   [NULL], which isn't supported. *)
let outer_join =
  let unsupported name =
    keyword name *> commit
    *> fail (String.uppercase_ascii name ^ " JOIN isn't supported")
  in
  unsupported "left" <|> unsupported "right" <|> unsupported "full"

(* A join of [left] with the next table: [CROSS JOIN <table>], or
   [[INNER] JOIN <table> ON <condition>]. *)
let join_clause left =
  let cross_join =
    keyword "cross" *> commit *> whitespace *> keyword "join" *> whitespace
    *> from_item
    >>| fun right -> Ast.Cross_join { left; right }
  in
  let inner_join =
    option () (keyword "inner" *> commit *> whitespace)
    *> keyword "join" *> commit *> whitespace *> from_item
    >>= fun right ->
    whitespace *> keyword "on" *> commit *> whitespace *> expression
    >>| fun condition -> Ast.Join { left; right; condition }
  in
  whitespace *> (cross_join <|> inner_join <|> outer_join)

(* One entry in the [FROM] list: a table, then any number of joins, each
   joining everything before it with one more table. *)
let table_reference =
  let rec joins left = join_clause left >>= joins <|> return left in
  from_item >>= fun first_table -> joins (Ast.Table first_table)

(* The [FROM] list: one or more comma-separated entries, in the order
   written. An entry must follow every comma. A comma binds more loosely than
   a join, so [a, b JOIN c ON p] joins [b] and [c]. *)
let from_list =
  table_reference >>= fun first_entry ->
  many (whitespace *> char ',' *> commit *> whitespace *> table_reference)
  >>| fun more_entries -> first_entry :: more_entries

(* A [SELECT <select-list> FROM <tables> [WHERE <predicate>]] statement. *)
let select_statement =
  keyword "select" *> whitespace *> select_list >>= fun select_list ->
  whitespace *> keyword "from" *> whitespace *> from_list >>= fun from ->
  where_clause >>| fun where -> Ast.Select { select_list; from; where }

(* The end of the input, or a failure naming the first character left over. *)
let end_of_statement =
  peek_char >>= function
  | None -> return ()
  | Some character -> fail (Printf.sprintf "unexpected %C" character)

(* The top-level grammar: optional leading whitespace, one statement, an
   optional trailing semicolon, then end of input. Trailing junk, including a
   second statement after the semicolon, is rejected. *)
let statement =
  whitespace *> select_statement
  <* whitespace
  <* option () (char ';' *> return ())
  <* whitespace <* end_of_statement

(* Runs [statement] over the whole of [input], given to angstrom in one piece
   and marked complete. Matching angstrom's final state, rather than using
   [parse_string], keeps the bare failure message, without the ": " that
   [parse_string] puts before it. *)
let parse input =
  match Unbuffered.parse statement with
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
      (* [statement] starts by skipping whitespace, which waits for input. *)
      assert false
