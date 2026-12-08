(* Angstrom's [<|>], [option] and [many] backtrack on any failure and try
   something else, so on their own they would report the last alternative's
   failure, often at a later point in the input, rather than the one that
   matters. The parsers below call [commit] straight after a token that
   leaves only one way forward, such as [WHERE] or a comparison operator.
   Alternatives that started before a commit are no longer tried, so a later
   failure is reported as it is. *)

open Angstrom
open Dovetail_core
module Surface_parsing = Dovetail_surface_parsing
module Lexical = Surface_parsing.Lexical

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
  satisfy Lexical.is_letter >>= fun first_character ->
  take_while Lexical.is_word_continuation >>= fun continuation ->
  let word = String.make 1 first_character ^ continuation in
  if List.mem (String.lowercase_ascii word) keywords then
    fail (Printf.sprintf "%S is a reserved word" word)
  else return word

(* Match a keyword case-insensitively, as SQL keywords are
   ([SELECT] = [select] = [SeLeCt]), then require a word break (a
   non-identifier character or end of input) afterwards. [name] is the
   canonical lowercase spelling. The word break is what stops [keyword "from"]
   from matching the leading [from] of an identifier like [fromage]. Fails
   naming the keyword in uppercase. *)
let keyword name =
  let word_break =
    peek_char >>= function
    | Some character when Lexical.is_word_continuation character -> fail ""
    | Some _ | None -> return ()
  in
  string_ci name *> word_break
  <|> fail (Printf.sprintf "expected %s" (String.uppercase_ascii name))

let int64_literal = Lexical.integer >>| fun number -> Scalar.Int64 number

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
    | Some character when Lexical.is_letter character -> identifier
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
  | Some '!' -> char '!' *> Lexical.expect '=' *> return Expression.NotEqual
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
        | Some character when character = '-' || Lexical.is_digit character ->
            int64_literal >>| fun literal_value -> Ast.Literal literal_value
        | Some character when Lexical.is_letter character ->
            bool_literal
            >>| (fun literal_value -> Ast.Literal literal_value)
            <|> (column_reference >>| fun reference -> Ast.Column reference)
        | Some '(' ->
            char '(' *> commit *> Lexical.whitespace *> expression
            <* Lexical.whitespace <* Lexical.expect ')'
        | _ -> fail "expected a column reference, literal, or '('"
      in
      (* A comparison: a term, optionally followed by a comparison operator and
         a second term. The term alone is a valid predicate atom; the kind
         check happens at the logical layer, not at parse time. *)
      let comparison_expression =
        term >>= fun left ->
        let with_comparison =
          Lexical.whitespace *> comparison_operator >>= fun operator ->
          commit *> Lexical.whitespace *> term >>| fun right ->
          Ast.Compare { left; operator; right }
        in
        with_comparison <|> return left
      in
      (* A [NOT]-prefixed expression: the prefix may stack and binds tighter
         than [AND] / [OR] but looser than comparison ([NOT a = 5] is
         [NOT (a = 5)]). *)
      let not_expression =
        fix (fun not_expression ->
            keyword "not" *> commit *> Lexical.whitespace *> not_expression
            >>| (fun operand -> Ast.Not operand)
            <|> comparison_expression)
      in
      (* An [AND]-chain: one or more [NOT]-expressions joined by [AND],
         left-associative. *)
      let and_expression =
        not_expression >>= fun first ->
        many
          (Lexical.whitespace *> keyword "and" *> commit *> Lexical.whitespace
         *> not_expression)
        >>| fun rest ->
        List.fold_left
          (fun accumulator next -> Ast.And (accumulator, next))
          first rest
      in
      (* The top of the predicate grammar: one or more [AND]-chains joined by
         [OR], left-associative. *)
      and_expression >>= fun first ->
      many
        (Lexical.whitespace *> keyword "or" *> commit *> Lexical.whitespace
       *> and_expression)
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
    ( Lexical.whitespace *> keyword "where" *> commit *> Lexical.whitespace
      *> expression
    >>| fun predicate -> Some predicate )

(* An optional alias after a column or a table: written straight after it, as
   in [users u], or after [AS], as in [users AS u]. A keyword such as [FROM]
   or [WHERE] can't be an identifier, so it ends the item rather than being
   read as an alias. *)
let optional_alias =
  let alias_after_as =
    keyword "as" *> commit *> Lexical.whitespace
    *> (identifier <|> fail "expected an alias after AS")
  in
  option None
    (Lexical.whitespace *> (alias_after_as <|> identifier) >>| Option.some)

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
        many
          (Lexical.whitespace *> char ',' *> commit *> Lexical.whitespace
         *> select_item)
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
    keyword "cross" *> commit *> Lexical.whitespace *> keyword "join"
    *> Lexical.whitespace *> from_item
    >>| fun right -> Ast.Cross_join { left; right }
  in
  let inner_join =
    option () (keyword "inner" *> commit *> Lexical.whitespace)
    *> keyword "join" *> commit *> Lexical.whitespace *> from_item
    >>= fun right ->
    Lexical.whitespace *> keyword "on" *> commit *> Lexical.whitespace
    *> expression
    >>| fun condition -> Ast.Join { left; right; condition }
  in
  Lexical.whitespace *> (cross_join <|> inner_join <|> outer_join)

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
  many
    (Lexical.whitespace *> char ',' *> commit *> Lexical.whitespace
   *> table_reference)
  >>| fun more_entries -> first_entry :: more_entries

(* A [SELECT <select-list> FROM <tables> [WHERE <predicate>]] statement. *)
let select_statement =
  keyword "select" *> Lexical.whitespace *> select_list >>= fun select_list ->
  Lexical.whitespace *> keyword "from" *> Lexical.whitespace *> from_list
  >>= fun from ->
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
  Lexical.whitespace *> select_statement
  <* Lexical.whitespace
  <* option () (char ';' *> return ())
  <* Lexical.whitespace <* end_of_statement

let parse input = Surface_parsing.Parse.run statement input
