(** Tests for [Parser]. *)

open Dovetail_surface_sql
open Dovetail_core

let ast_testable = Alcotest.testable (Fmt.of_to_string (fun _ -> "<ast>")) ( = )

(* Compare the parser's output against an expected [Ast.t]. *)
let parses input expected_ast =
  match Parser.parse input with
  | Ok actual_ast ->
      Alcotest.(check ast_testable)
        (Printf.sprintf "%S parses" input)
        expected_ast actual_ast
  | Error { message; _ } ->
      Alcotest.failf "expected %S to parse but got error: %s" input message

(* Check that the parser rejects [input] with [expected_message]. *)
let rejects input ~message:expected_message =
  match Parser.parse input with
  | Ok _ -> Alcotest.failf "expected %S to be rejected, but it parsed" input
  | Error { message = actual_message; _ } ->
      Alcotest.(check string)
        (Printf.sprintf "%S's error" input)
        expected_message actual_message

(* A [FROM] entry that is one table, [table_name], with no alias. *)
let unaliased table_name : Ast.table_reference =
  Table { table_name; alias = None }

let select_all_from table_name =
  Ast.Select
    { select_list = Ast.All; from = [ unaliased table_name ]; where = None }

(* A [SELECT * FROM <table_name> WHERE <predicate>] expectation. *)
let select_where table_name predicate =
  Ast.Select
    {
      select_list = Ast.All;
      from = [ unaliased table_name ];
      where = Some predicate;
    }

(* Build a bare (unqualified) column reference in expression position. *)
let column name : Ast.expression = Ast.Column { qualifier = None; name }

(* A qualified column reference, as in [users.id], in expression position. *)
let qualified_column qualifier name : Ast.expression =
  Ast.Column { qualifier = Some qualifier; name }

(* A bare column with no alias, for a select list. *)
let select_column name : Ast.select_item =
  Named_column { column = { qualifier = None; name }; alias = None }

(* A [SELECT <items> FROM <table>] expectation. *)
let select_items table_name items =
  Ast.Select
    {
      select_list = Ast.Columns items;
      from = [ unaliased table_name ];
      where = None;
    }

(* A [SELECT <columns> FROM <table_name>] expectation with a column-list select. *)
let select_columns table_name names =
  Ast.Select
    {
      select_list = Ast.Columns (List.map select_column names);
      from = [ unaliased table_name ];
      where = None;
    }

(* Build an int64-literal expression. *)
let int64 number : Ast.expression = Ast.Literal (Scalar.Int64 number)

let test_parses_select_star_from_table () =
  parses "SELECT * FROM users" (select_all_from "users")

let test_keywords_are_case_insensitive () =
  parses "select * from users" (select_all_from "users")

let test_keywords_tolerate_mixed_case () =
  parses "SeLeCt * FrOm users" (select_all_from "users")

let test_identifier_is_case_sensitive () =
  parses "SELECT * FROM Users" (select_all_from "Users")

let test_tolerates_extra_whitespace_between_tokens () =
  parses "SELECT   *   FROM   users" (select_all_from "users")

let test_tolerates_surrounding_whitespace () =
  parses "\n\t  SELECT * FROM users  \n" (select_all_from "users")

let test_accepts_optional_trailing_semicolon () =
  parses "SELECT * FROM users;" (select_all_from "users")

let test_tolerates_whitespace_before_semicolon () =
  parses "SELECT * FROM users ;" (select_all_from "users")

let test_rejects_empty_input () = rejects "" ~message:"expected `SELECT`"

let test_rejects_whitespace_only_input () =
  rejects "   " ~message:"expected `SELECT`"

let test_rejects_missing_from () =
  rejects "SELECT * users" ~message:"expected `FROM`"

let test_rejects_missing_star () =
  rejects "SELECT FROM users" ~message:"expected `*` or a column name"

let test_rejects_missing_table () =
  rejects "SELECT * FROM" ~message:"expected a table name"

let select_all_from_tables tables =
  Ast.Select
    { select_list = Ast.All; from = List.map unaliased tables; where = None }

let test_parses_two_tables_in_from () =
  parses "SELECT * FROM users, orders"
    (select_all_from_tables [ "users"; "orders" ])

let test_parses_three_tables_in_order () =
  parses "SELECT * FROM a,b , c" (select_all_from_tables [ "a"; "b"; "c" ])

let test_rejects_a_comma_with_no_table_after_it () =
  rejects "SELECT * FROM users," ~message:"expected a table name"

let select_all_from_items from_items =
  Ast.Select { select_list = Ast.All; from = from_items; where = None }

let test_parses_an_alias_after_a_table () =
  parses "SELECT * FROM users u"
    (select_all_from_items [ Table { table_name = "users"; alias = Some "u" } ])

let test_parses_an_alias_after_as () =
  parses "SELECT * FROM users as u, orders AS o"
    (select_all_from_items
       [
         Table { table_name = "users"; alias = Some "u" };
         Table { table_name = "orders"; alias = Some "o" };
       ])

let test_parses_where_after_an_alias () =
  parses "SELECT * FROM users u WHERE active"
    (Ast.Select
       {
         select_list = Ast.All;
         from = [ Table { table_name = "users"; alias = Some "u" } ];
         where = Some (column "active");
       })

let test_rejects_as_with_no_alias () =
  rejects "SELECT * FROM users AS" ~message:"expected an alias after `AS`"

let test_rejects_trailing_junk_after_alias () =
  rejects "SELECT * FROM users u orders" ~message:"unexpected `o`"

let test_rejects_as_as_a_column_name () =
  rejects "SELECT * FROM users WHERE as" ~message:"`as` is a reserved word"

let test_rejects_trailing_junk_after_semicolon () =
  rejects "SELECT * FROM users; SELECT * FROM orders" ~message:"unexpected `S`"

let test_rejects_double_semicolon () =
  rejects "SELECT * FROM users;;" ~message:"unexpected `;`"

let test_parses_simple_comparison () =
  parses "SELECT * FROM users WHERE id = 1"
    (select_where "users"
       (Ast.Compare { left = column "id"; operator = Equal; right = int64 1L }))

let test_parses_single_quoted_string_literal () =
  parses "SELECT * FROM users WHERE name = 'Alice'"
    (select_where "users"
       (Ast.Compare
          {
            left = column "name";
            operator = Expression.Equal;
            right = Ast.Literal (Scalar.String "Alice");
          }))

let test_parses_each_comparison_operator () =
  List.iter
    (fun (operator_text, expected_operator) ->
      parses
        (Printf.sprintf "SELECT * FROM t WHERE a %s 1" operator_text)
        (select_where "t"
           (Ast.Compare
              {
                left = column "a";
                operator = expected_operator;
                right = int64 1L;
              })))
    [
      ("=", Expression.Equal);
      ("<>", Expression.Not_equal);
      ("!=", Expression.Not_equal);
      ("<", Expression.Less);
      ("<=", Expression.Less_equal);
      (">", Expression.Greater);
      (">=", Expression.Greater_equal);
    ]

let test_where_keyword_is_case_insensitive () =
  parses "SELECT * FROM users where id = 1"
    (select_where "users"
       (Ast.Compare { left = column "id"; operator = Equal; right = int64 1L }))

let test_parses_bare_boolean_column_as_predicate () =
  parses "SELECT * FROM users WHERE active"
    (select_where "users" (column "active"))

let test_parses_true_and_false_literals () =
  parses "SELECT * FROM users WHERE TRUE"
    (select_where "users" (Ast.Literal (Scalar.Bool true)));
  parses "SELECT * FROM users WHERE false"
    (select_where "users" (Ast.Literal (Scalar.Bool false)))

let test_parses_and_chain () =
  parses "SELECT * FROM t WHERE a AND b"
    (select_where "t" (Ast.And (column "a", column "b")))

let test_parses_or_chain () =
  parses "SELECT * FROM t WHERE a OR b"
    (select_where "t" (Ast.Or (column "a", column "b")))

let test_and_binds_tighter_than_or () =
  parses "SELECT * FROM t WHERE a OR b AND c"
    (select_where "t" (Ast.Or (column "a", Ast.And (column "b", column "c"))))

let test_and_is_left_associative () =
  parses "SELECT * FROM t WHERE a AND b AND c"
    (select_where "t" (Ast.And (Ast.And (column "a", column "b"), column "c")))

let test_parses_not_prefix () =
  parses "SELECT * FROM t WHERE NOT active"
    (select_where "t" (Ast.Not (column "active")))

let test_not_binds_looser_than_comparison () =
  parses "SELECT * FROM t WHERE NOT a = 1"
    (select_where "t"
       (Ast.Not
          (Ast.Compare
             {
               left = column "a";
               operator = Expression.Equal;
               right = int64 1L;
             })))

let test_parens_override_precedence () =
  parses "SELECT * FROM t WHERE (a OR b) AND c"
    (select_where "t" (Ast.And (Ast.Or (column "a", column "b"), column "c")))

let test_keywords_in_predicate_tolerate_mixed_case () =
  parses "SELECT * FROM t WHERE NoT a aNd b oR c"
    (select_where "t"
       (Ast.Or (Ast.And (Ast.Not (column "a"), column "b"), column "c")))

let test_parses_qualified_column_in_predicate () =
  parses "SELECT * FROM users WHERE users.id = 1"
    (select_where "users"
       (Ast.Compare
          {
            left = qualified_column "users" "id";
            operator = Equal;
            right = int64 1L;
          }))

let test_rejects_a_dot_with_no_column_name () =
  rejects "SELECT * FROM users WHERE users. = 1"
    ~message:"expected a column name after `.`"

let test_rejects_where_with_no_predicate () =
  rejects "SELECT * FROM users WHERE"
    ~message:"expected a column reference, literal, or `(`"

let test_rejects_double_quoted_string_literal () =
  rejects "SELECT * FROM users WHERE name = \"Alice\""
    ~message:"expected a column reference, literal, or `(`"

let test_rejects_comparison_with_no_right_side () =
  rejects "SELECT * FROM users WHERE id ="
    ~message:"expected a column reference, literal, or `(`"

let test_rejects_a_minus_with_no_digits () =
  rejects "SELECT * FROM users WHERE id = -x" ~message:"expected a digit"

let test_rejects_and_with_no_right_side () =
  rejects "SELECT * FROM users WHERE active AND"
    ~message:"expected a column reference, literal, or `(`"

let test_rejects_unclosed_parenthesis () =
  rejects "SELECT * FROM users WHERE (active" ~message:"expected `)`"

let test_rejects_unterminated_string () =
  rejects "SELECT * FROM users WHERE name = 'Al" ~message:"unterminated string"

let test_rejects_keyword_as_column_name () =
  rejects "SELECT * FROM users WHERE from" ~message:"`from` is a reserved word"

let test_parses_single_column_select () =
  parses "SELECT id FROM users" (select_columns "users" [ "id" ])

let test_parses_multiple_column_select_preserving_order () =
  parses "SELECT id, name, email FROM users"
    (select_columns "users" [ "id"; "name"; "email" ])

let test_tolerates_whitespace_around_select_list_commas () =
  parses "SELECT id,name , email FROM users"
    (select_columns "users" [ "id"; "name"; "email" ])

let test_star_and_column_list_parse_distinctly () =
  parses "SELECT * FROM users" (select_all_from "users");
  parses "SELECT id FROM users" (select_columns "users" [ "id" ])

let test_parses_column_list_with_where () =
  parses "SELECT id, name FROM users WHERE active"
    (Ast.Select
       {
         select_list = Ast.Columns [ select_column "id"; select_column "name" ];
         from = [ unaliased "users" ];
         where = Some (column "active");
       })

let test_rejects_trailing_comma_in_select_list () =
  rejects "SELECT id, FROM users" ~message:"`FROM` is a reserved word"

let test_parses_qualified_column_in_select_list () =
  parses "SELECT users.id, name FROM users"
    (Ast.Select
       {
         select_list =
           Ast.Columns
             [
               Named_column
                 {
                   column = { qualifier = Some "users"; name = "id" };
                   alias = None;
                 };
               select_column "name";
             ];
         from = [ unaliased "users" ];
         where = None;
       })

let test_rejects_leading_comma_in_select_list () =
  rejects "SELECT , id FROM users" ~message:"expected `*` or a column name"

let test_parses_a_column_alias_after_as () =
  parses "SELECT name AS customer, email FROM users"
    (select_items "users"
       [
         Named_column
           {
             column = { qualifier = None; name = "name" };
             alias = Some "customer";
           };
         select_column "email";
       ])

let test_parses_a_column_alias_without_as () =
  parses "SELECT name customer FROM users"
    (select_items "users"
       [
         Named_column
           {
             column = { qualifier = None; name = "name" };
             alias = Some "customer";
           };
       ])

let test_parses_an_alias_on_a_qualified_column () =
  parses "SELECT users.name as customer FROM users"
    (select_items "users"
       [
         Named_column
           {
             column = { qualifier = Some "users"; name = "name" };
             alias = Some "customer";
           };
       ])

let test_rejects_as_with_no_column_alias () =
  rejects "SELECT name AS FROM users" ~message:"expected an alias after `AS`"

let test_rejects_a_dotted_column_alias () =
  rejects "SELECT name AS a.b FROM users" ~message:"expected `FROM`"

let test_parses_every_column_of_a_qualifier () =
  parses "SELECT users.* FROM users"
    (select_items "users" [ Every_column_of "users" ])

let test_parses_every_column_of_a_qualifier_among_columns () =
  parses "SELECT name, orders.*, email FROM users"
    (select_items "users"
       [ select_column "name"; Every_column_of "orders"; select_column "email" ])

let test_rejects_an_alias_on_every_column_of_a_qualifier () =
  rejects "SELECT users.* AS everything FROM users" ~message:"expected `FROM`"

let test_rejects_a_bare_star_among_columns () =
  rejects "SELECT *, name FROM users" ~message:"expected `FROM`"

(* A [FROM] table with no alias, for a join's right side. *)
let table table_name : Ast.from_item = { table_name; alias = None }

let users_id_is_user_id =
  Ast.Compare
    {
      left = qualified_column "users" "id";
      operator = Equal;
      right = column "user_id";
    }

let test_parses_join_on () =
  parses "SELECT * FROM users JOIN orders ON users.id = user_id"
    (select_all_from_items
       [
         Join
           {
             left = unaliased "users";
             right = table "orders";
             condition = users_id_is_user_id;
           };
       ])

let test_parses_inner_join_as_join () =
  parses "SELECT * FROM users inner join orders on users.id = user_id"
    (select_all_from_items
       [
         Join
           {
             left = unaliased "users";
             right = table "orders";
             condition = users_id_is_user_id;
           };
       ])

let test_parses_cross_join () =
  parses "SELECT * FROM users CROSS JOIN orders"
    (select_all_from_items
       [ Cross_join { left = unaliased "users"; right = table "orders" } ])

let test_parses_joins_chained_to_the_left () =
  parses "SELECT * FROM a CROSS JOIN b JOIN c ON x"
    (select_all_from_items
       [
         Join
           {
             left = Cross_join { left = unaliased "a"; right = table "b" };
             right = table "c";
             condition = column "x";
           };
       ])

let test_a_comma_binds_more_loosely_than_join () =
  parses "SELECT * FROM a, b JOIN c ON x"
    (select_all_from_items
       [
         unaliased "a";
         Join
           { left = unaliased "b"; right = table "c"; condition = column "x" };
       ])

let test_parses_aliases_in_a_join () =
  parses "SELECT * FROM users u JOIN orders AS o ON x WHERE y"
    (Ast.Select
       {
         select_list = Ast.All;
         from =
           [
             Join
               {
                 left = Table { table_name = "users"; alias = Some "u" };
                 right = { table_name = "orders"; alias = Some "o" };
                 condition = column "x";
               };
           ];
         where = Some (column "y");
       })

let test_rejects_a_join_without_on () =
  rejects "SELECT * FROM users JOIN orders" ~message:"expected `ON`"

let test_rejects_on_with_no_condition () =
  rejects "SELECT * FROM users JOIN orders ON"
    ~message:"expected a column reference, literal, or `(`"

let test_rejects_a_join_with_no_table () =
  rejects "SELECT * FROM users JOIN ON x" ~message:"expected a table name"

let test_rejects_outer_joins () =
  rejects "SELECT * FROM users LEFT JOIN orders ON x"
    ~message:"`LEFT JOIN` isn't supported";
  rejects "SELECT * FROM users right outer join orders ON x"
    ~message:"`RIGHT JOIN` isn't supported";
  rejects "SELECT * FROM users FULL JOIN orders ON x"
    ~message:"`FULL JOIN` isn't supported"

let test_join_words_are_reserved () =
  rejects "SELECT * FROM users WHERE on" ~message:"`on` is a reserved word";
  rejects "SELECT * FROM users WHERE left" ~message:"`left` is a reserved word"

let () =
  Alcotest.run "sql_parser"
    [
      ( "select star",
        [
          Alcotest.test_case "parses SELECT * FROM <table>" `Quick
            test_parses_select_star_from_table;
          Alcotest.test_case "keywords are case-insensitive" `Quick
            test_keywords_are_case_insensitive;
          Alcotest.test_case "keywords tolerate mixed case" `Quick
            test_keywords_tolerate_mixed_case;
          Alcotest.test_case "identifiers are case-sensitive" `Quick
            test_identifier_is_case_sensitive;
          Alcotest.test_case "tolerates extra whitespace between tokens" `Quick
            test_tolerates_extra_whitespace_between_tokens;
          Alcotest.test_case "tolerates surrounding whitespace" `Quick
            test_tolerates_surrounding_whitespace;
          Alcotest.test_case "accepts an optional trailing semicolon" `Quick
            test_accepts_optional_trailing_semicolon;
          Alcotest.test_case "tolerates whitespace before the semicolon" `Quick
            test_tolerates_whitespace_before_semicolon;
          Alcotest.test_case "parses two tables in FROM" `Quick
            test_parses_two_tables_in_from;
          Alcotest.test_case "parses three tables, in the order written" `Quick
            test_parses_three_tables_in_order;
          Alcotest.test_case "rejects a comma with no table after it" `Quick
            test_rejects_a_comma_with_no_table_after_it;
          Alcotest.test_case "parses an alias after a table" `Quick
            test_parses_an_alias_after_a_table;
          Alcotest.test_case "parses an alias after AS" `Quick
            test_parses_an_alias_after_as;
          Alcotest.test_case "parses WHERE after an alias" `Quick
            test_parses_where_after_an_alias;
          Alcotest.test_case "rejects AS with no alias" `Quick
            test_rejects_as_with_no_alias;
        ] );
      ( "rejection",
        [
          Alcotest.test_case "rejects empty input" `Quick
            test_rejects_empty_input;
          Alcotest.test_case "rejects whitespace-only input" `Quick
            test_rejects_whitespace_only_input;
          Alcotest.test_case "rejects a missing FROM" `Quick
            test_rejects_missing_from;
          Alcotest.test_case "rejects a missing *" `Quick
            test_rejects_missing_star;
          Alcotest.test_case "rejects a missing table name" `Quick
            test_rejects_missing_table;
          Alcotest.test_case "rejects trailing junk after an alias" `Quick
            test_rejects_trailing_junk_after_alias;
          Alcotest.test_case "rejects trailing junk after the semicolon" `Quick
            test_rejects_trailing_junk_after_semicolon;
          Alcotest.test_case "rejects a double semicolon" `Quick
            test_rejects_double_semicolon;
        ] );
      ( "where",
        [
          Alcotest.test_case "parses a simple comparison predicate" `Quick
            test_parses_simple_comparison;
          Alcotest.test_case "parses a single-quoted string literal" `Quick
            test_parses_single_quoted_string_literal;
          Alcotest.test_case "parses each comparison operator" `Quick
            test_parses_each_comparison_operator;
          Alcotest.test_case "the WHERE keyword is case-insensitive" `Quick
            test_where_keyword_is_case_insensitive;
          Alcotest.test_case "parses a bare boolean column as a predicate"
            `Quick test_parses_bare_boolean_column_as_predicate;
          Alcotest.test_case "parses TRUE and FALSE literals" `Quick
            test_parses_true_and_false_literals;
          Alcotest.test_case "parses an AND chain" `Quick test_parses_and_chain;
          Alcotest.test_case "parses an OR chain" `Quick test_parses_or_chain;
          Alcotest.test_case "AND binds tighter than OR" `Quick
            test_and_binds_tighter_than_or;
          Alcotest.test_case "AND is left-associative" `Quick
            test_and_is_left_associative;
          Alcotest.test_case "parses a NOT prefix" `Quick test_parses_not_prefix;
          Alcotest.test_case "NOT binds looser than comparison" `Quick
            test_not_binds_looser_than_comparison;
          Alcotest.test_case "parentheses override precedence" `Quick
            test_parens_override_precedence;
          Alcotest.test_case "predicate keywords tolerate mixed case" `Quick
            test_keywords_in_predicate_tolerate_mixed_case;
          Alcotest.test_case "parses a qualified column in the predicate" `Quick
            test_parses_qualified_column_in_predicate;
          Alcotest.test_case "rejects a dot with no column name after it" `Quick
            test_rejects_a_dot_with_no_column_name;
          Alcotest.test_case "rejects WHERE with no predicate" `Quick
            test_rejects_where_with_no_predicate;
          Alcotest.test_case "rejects a double-quoted string literal" `Quick
            test_rejects_double_quoted_string_literal;
          Alcotest.test_case "rejects a comparison with no right side" `Quick
            test_rejects_comparison_with_no_right_side;
          Alcotest.test_case "rejects a minus with no digits after it" `Quick
            test_rejects_a_minus_with_no_digits;
          Alcotest.test_case "rejects AND with no right side" `Quick
            test_rejects_and_with_no_right_side;
          Alcotest.test_case "rejects an unclosed parenthesis" `Quick
            test_rejects_unclosed_parenthesis;
          Alcotest.test_case "rejects an unterminated string" `Quick
            test_rejects_unterminated_string;
          Alcotest.test_case "rejects a keyword as a column name" `Quick
            test_rejects_keyword_as_column_name;
          Alcotest.test_case "rejects AS as a column name" `Quick
            test_rejects_as_as_a_column_name;
        ] );
      ( "select list",
        [
          Alcotest.test_case "parses a single-column select" `Quick
            test_parses_single_column_select;
          Alcotest.test_case "parses a multi-column select preserving order"
            `Quick test_parses_multiple_column_select_preserving_order;
          Alcotest.test_case "tolerates whitespace around select-list commas"
            `Quick test_tolerates_whitespace_around_select_list_commas;
          Alcotest.test_case "* and a column list parse to distinct ASTs" `Quick
            test_star_and_column_list_parse_distinctly;
          Alcotest.test_case "parses a column list with a WHERE clause" `Quick
            test_parses_column_list_with_where;
          Alcotest.test_case "rejects a trailing comma in the select list"
            `Quick test_rejects_trailing_comma_in_select_list;
          Alcotest.test_case "parses a qualified column in the select list"
            `Quick test_parses_qualified_column_in_select_list;
          Alcotest.test_case "rejects a leading comma in the select list" `Quick
            test_rejects_leading_comma_in_select_list;
          Alcotest.test_case "parses a column alias after AS" `Quick
            test_parses_a_column_alias_after_as;
          Alcotest.test_case "parses a column alias without AS" `Quick
            test_parses_a_column_alias_without_as;
          Alcotest.test_case "parses an alias on a qualified column" `Quick
            test_parses_an_alias_on_a_qualified_column;
          Alcotest.test_case "rejects AS with no column alias" `Quick
            test_rejects_as_with_no_column_alias;
          Alcotest.test_case "rejects a dotted column alias" `Quick
            test_rejects_a_dotted_column_alias;
          Alcotest.test_case "parses every column of a qualifier" `Quick
            test_parses_every_column_of_a_qualifier;
          Alcotest.test_case "parses every column of a qualifier among columns"
            `Quick test_parses_every_column_of_a_qualifier_among_columns;
          Alcotest.test_case "rejects an alias on every column of a qualifier"
            `Quick test_rejects_an_alias_on_every_column_of_a_qualifier;
          Alcotest.test_case "rejects a bare star among columns" `Quick
            test_rejects_a_bare_star_among_columns;
        ] );
      ( "joins",
        [
          Alcotest.test_case "parses JOIN ... ON" `Quick test_parses_join_on;
          Alcotest.test_case "parses INNER JOIN as JOIN" `Quick
            test_parses_inner_join_as_join;
          Alcotest.test_case "parses CROSS JOIN" `Quick test_parses_cross_join;
          Alcotest.test_case "joins chain to the left" `Quick
            test_parses_joins_chained_to_the_left;
          Alcotest.test_case "a comma binds more loosely than JOIN" `Quick
            test_a_comma_binds_more_loosely_than_join;
          Alcotest.test_case "parses aliases in a join" `Quick
            test_parses_aliases_in_a_join;
          Alcotest.test_case "rejects a join without ON" `Quick
            test_rejects_a_join_without_on;
          Alcotest.test_case "rejects ON with no condition" `Quick
            test_rejects_on_with_no_condition;
          Alcotest.test_case "rejects a join with no table" `Quick
            test_rejects_a_join_with_no_table;
          Alcotest.test_case "rejects outer joins" `Quick
            test_rejects_outer_joins;
          Alcotest.test_case "join words are reserved" `Quick
            test_join_words_are_reserved;
        ] );
    ]
