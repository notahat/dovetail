(** Tests for [Parser]. *)

open Dovetail_surface_ra
open Dovetail_core

let describe_comparison_operator : Expression.comparison_operator -> string =
  function
  | Equal -> "="
  | Not_equal -> "<>"
  | Less -> "<"
  | Less_equal -> "<="
  | Greater -> ">"
  | Greater_equal -> ">="

let rec describe : Ast.t -> string = function
  | Name name -> "Name " ^ name
  | Qualified_name { qualifier; name } ->
      Printf.sprintf "Qualified_name %s.%s" qualifier name
  | Literal (Int64 number) -> "Int64 " ^ Int64.to_string number
  | Literal (String text) -> Printf.sprintf "String %S" text
  | Literal (Bool value) -> "Bool " ^ Bool.to_string value
  | Literal (Uuid uuid) -> "Uuid " ^ Uuidm.to_string uuid
  | Literal None -> "None"
  | Compare { left; operator; right } ->
      Printf.sprintf "Compare(%s %s %s)" (describe left)
        (describe_comparison_operator operator)
        (describe right)
  | And (left, right) ->
      Printf.sprintf "And(%s, %s)" (describe left) (describe right)
  | Or (left, right) ->
      Printf.sprintf "Or(%s, %s)" (describe left) (describe right)
  | Not operand -> Printf.sprintf "Not(%s)" (describe operand)
  | Call { name; arguments } ->
      Printf.sprintf "Call %s(%s)" name
        (String.concat ", " (List.map describe_argument arguments))
  | Row attribute_values -> "Row " ^ describe_attribute_values attribute_values
  | Relation { rows; key } ->
      Printf.sprintf "Relation [%s] key {%s}"
        (String.concat ", " (List.map describe_attribute_values rows))
        (String.concat ", " (List.map Row.attribute_reference_to_string key))
  | Positional_relation { heading; key; rows } ->
      Printf.sprintf "Positional_relation {%s} key {%s}[%s]"
        (String.concat ", " (List.map describe_heading_attribute heading))
        (String.concat ", " (List.map Row.attribute_reference_to_string key))
        (String.concat ", " (List.map describe_positional_row rows))
  | Row_type attribute_types -> "Row_type " ^ describe_types attribute_types
  | Relation_type { attribute_types; key } ->
      Printf.sprintf "Relation_type %s key {%s}"
        (describe_types attribute_types)
        (String.concat ", " (List.map Row.attribute_reference_to_string key))
  | As { value; name } -> Printf.sprintf "As(%s, %s)" (describe value) name
  | In { value; subquery } ->
      Printf.sprintf "In(%s, %s)" (describe value) (describe subquery)
  | Default { value; default } ->
      Printf.sprintf "Default(%s, %s)" (describe value) (describe default)

and describe_types attribute_types =
  let describe_type (reference, kind) =
    Row.attribute_reference_to_string reference
    ^ ": " ^ Scalar.kind_to_string kind
  in
  Printf.sprintf "{%s}"
    (String.concat ", " (List.map describe_type attribute_types))

and describe_heading_attribute ({ reference; kind } : Ast.heading_attribute) =
  Row.attribute_reference_to_string reference
  ^
  match kind with
  | Some kind -> ": " ^ Scalar.kind_to_string kind
  | None -> ""

and describe_positional_row values =
  Printf.sprintf "(%s)"
    (String.concat ", "
       (List.map (fun value -> describe (Literal value)) values))

and describe_attribute_values attribute_values =
  Printf.sprintf "{%s}"
    (String.concat ", " (List.map describe_attribute_value attribute_values))

and describe_attribute_value (reference, value) =
  Row.attribute_reference_to_string reference ^ ": " ^ describe (Literal value)

and describe_argument (argument : Ast.argument) =
  match argument.label with
  | None -> describe argument.value
  | Some label -> label ^ ": " ^ describe argument.value

let ast_testable : Ast.t Alcotest.testable =
  Alcotest.testable (Fmt.of_to_string describe) ( = )

let check_parses_to label expected input =
  match Parser.parse input with
  | Ok ast -> Alcotest.check ast_testable label expected ast
  | Error { message; _ } ->
      Alcotest.failf "%s: expected Ok, got Error %S" label message

let check_rejects label input =
  match Parser.parse input with
  | Ok _ -> Alcotest.failf "%s: expected a parse error for %S" label input
  | Error _ -> ()

let check_rejects_with label expected_message input =
  match Parser.parse input with
  | Ok _ -> Alcotest.failf "%s: expected a parse error for %S" label input
  | Error { message; _ } ->
      Alcotest.(check string) label expected_message message

let check_fails_at label expected_offset input =
  match Parser.parse input with
  | Ok _ -> Alcotest.failf "%s: expected a parse error for %S" label input
  | Error { offset; _ } -> Alcotest.(check int) label expected_offset offset

let positional value : Ast.argument = { label = None; value }
let named label value : Ast.argument = { label = Some label; value }
let test_parses_a_bare_name () = check_parses_to "users" (Name "users") "users"

let test_accepts_digits_and_underscores_after_the_first_letter () =
  check_parses_to "order_items2" (Name "order_items2") "order_items2"

let test_ignores_surrounding_whitespace () =
  check_parses_to "padded" (Name "users") "  users \n"

let test_rejects_empty_input () = check_rejects "empty" ""

let test_rejects_a_name_starting_with_a_digit () =
  check_rejects "leading digit" "1users"

let test_rejects_trailing_input () = check_rejects "trailing" "users;"

let test_parses_a_call_with_positional_arguments () =
  check_parses_to "cross"
    (Call
       {
         name = "cross";
         arguments = [ positional (Name "users"); positional (Name "orders") ];
       })
    "cross(users, orders)"

let test_ignores_whitespace_inside_the_parentheses () =
  check_parses_to "spaced"
    (Call
       {
         name = "cross";
         arguments = [ positional (Name "users"); positional (Name "orders") ];
       })
    "cross( users ,orders )"

let test_parses_a_named_argument () =
  check_parses_to "named"
    (Call
       {
         name = "join";
         arguments =
           [
             positional (Name "users");
             positional (Name "orders");
             named "on" (Name "matches");
           ];
       })
    "join(users, orders, on: matches)"

let test_parses_a_call_with_no_arguments () =
  check_parses_to "no arguments"
    (Call { name = "tables"; arguments = [] })
    "tables()"

let test_parses_a_call_inside_an_argument () =
  check_parses_to "nested"
    (Call
       {
         name = "cross";
         arguments =
           [
             positional
               (Call
                  {
                    name = "cross";
                    arguments =
                      [ positional (Name "users"); positional (Name "orders") ];
                  });
             positional (Name "users");
           ];
       })
    "cross(cross(users, orders), users)"

let test_rejects_a_tuple_as_the_first_argument () =
  check_rejects "tuple" "cross (users, orders)"

let test_rejects_a_missing_closing_parenthesis () =
  check_rejects "unclosed" "cross(users, orders"

let test_rejects_a_trailing_comma () =
  check_rejects "trailing comma" "cross(users, orders,)"

let test_rejects_a_space_before_a_label_colon () =
  check_rejects "space before colon" "join(users, orders, on : matches)"

let cross left right : Ast.t =
  Call { name = "cross"; arguments = [ positional left; positional right ] }

let test_passes_the_piped_value_as_the_first_argument () =
  check_parses_to "pipe"
    (cross (Name "users") (Name "orders"))
    "users | cross(orders)"

let test_puts_the_piped_value_before_named_arguments () =
  check_parses_to "pipe with label"
    (Call
       {
         name = "join";
         arguments =
           [
             positional (Name "users");
             positional (Name "orders");
             named "on" (Name "matches");
           ];
       })
    "users | join(orders, on: matches)"

let test_pipes_into_a_call_with_no_other_arguments () =
  check_parses_to "pipe into empty call"
    (Call { name = "type"; arguments = [ positional (Name "users") ] })
    "users | type()"

let test_chains_stages_left_to_right () =
  check_parses_to "chain"
    (cross (cross (Name "users") (Name "orders")) (Name "items"))
    "users | cross(orders) | cross(items)"

let test_needs_no_whitespace_around_the_pipe () =
  check_parses_to "tight pipe"
    (cross (Name "users") (Name "orders"))
    "users|cross(orders)"

let test_allows_a_pipeline_inside_an_argument () =
  check_parses_to "pipeline argument"
    (cross (cross (Name "users") (Name "orders")) (Name "items"))
    "cross(users | cross(orders), items)"

let test_rejects_a_pipe_with_nothing_after_it () =
  check_rejects "dangling pipe" "users |"

let test_rejects_a_pipe_with_nothing_before_it () =
  check_rejects "leading pipe" "| cross(orders)"

let test_parses_a_qualified_name () =
  check_parses_to "qualified"
    (Qualified_name { qualifier = "users"; name = "id" })
    "users.id"

let test_parses_an_integer () =
  check_parses_to "integer" (Literal (Int64 42L)) "42"

let test_parses_a_negative_integer () =
  check_parses_to "negative" (Literal (Int64 (-7L))) "-7"

let test_rejects_an_integer_out_of_range () =
  check_rejects "too big" "99999999999999999999"

(* [text] as a UUID literal's value. *)
let uuid text : Scalar.value = Uuid (Option.get (Uuidm.of_string text))

let test_parses_a_uuid () =
  let starting_with_a_digit = "0198c2f1-7a3b-7c1d-9e2f-4a5b6c7d8e9f" in
  let starting_with_a_letter = "deadbeef-7a3b-7c1d-9e2f-4a5b6c7d8e9f" in
  let without_letters = "12345678-1234-7234-9234-123456789012" in
  List.iter
    (fun text -> check_parses_to text (Literal (uuid text)) text)
    [ starting_with_a_digit; starting_with_a_letter; without_letters ]

let test_parses_an_upper_case_uuid () =
  check_parses_to "upper case"
    (Literal (uuid "deadbeef-7a3b-7c1d-9e2f-4a5b6c7d8e9f"))
    "DEADBEEF-7A3B-7C1D-9E2F-4A5B6C7D8E9F"

let test_reports_a_malformed_uuid () =
  List.iter
    (fun (label, text) ->
      check_rejects_with label "expected a UUID, as 8-4-4-4-12 hex digits" text)
    [
      ("too short", "0198c2f1-7a3b-7c1d-9e2f-4a5b6c7d8e9");
      ("too long", "0198c2f1-7a3b-7c1d-9e2f-4a5b6c7d8e9f0");
      ("cut off", "id = deadbeef-7a3b");
      ("not hex", "{id: deadbeef-7a3b-7c1d-9e2f-4a5b6c7d8e9g}");
      ("in a positional row", "{id}[(12345678-1234)]");
    ]

let test_parses_a_name_that_looks_like_hex () =
  check_parses_to "hex name" (Name "deadbeef") "deadbeef"

let test_parses_a_string () =
  check_parses_to "string" (Literal (String "Bob")) "\"Bob\""

let test_parses_escapes_in_a_string () =
  check_parses_to "escapes" (Literal (String "say \"hi\" \\ bye"))
    "\"say \\\"hi\\\" \\\\ bye\""

let test_rejects_an_unknown_escape () = check_rejects "escape" "\"a\\nb\""

let test_parses_true_and_false () =
  check_parses_to "true" (Literal (Bool true)) "true";
  check_parses_to "false" (Literal (Bool false)) "false"

let test_parses_none () = check_parses_to "none" (Literal None) "none"

let test_parses_none_in_a_comparison () =
  check_parses_to "compare"
    (Compare { left = Name "phone"; operator = Equal; right = Literal None })
    "phone = none"

let test_parses_a_default () =
  check_parses_to "default"
    (Default { value = Name "phone"; default = Literal (String "") })
    "phone ?? \"\""

let test_parses_a_default_without_spaces () =
  check_parses_to "tight"
    (Default { value = Name "phone"; default = Literal (String "") })
    "phone??\"\""

let test_a_default_binds_tighter_than_a_comparison () =
  check_parses_to "compare"
    (Compare
       {
         left = Default { value = Name "age"; default = Literal (Int64 0L) };
         operator = Greater;
         right = Literal (Int64 18L);
       })
    "age ?? 0 > 18"

let test_defaults_chain_to_the_right () =
  check_parses_to "chain"
    (Default
       {
         value = Name "mobile";
         default =
           Default { value = Name "phone"; default = Literal (String "") };
       })
    "mobile ?? phone ?? \"\""

let test_rejects_a_default_with_nothing_after_it () =
  check_rejects "missing default" "phone ?? "

let test_rejects_none_as_a_name () =
  check_rejects_with "attribute" "`none` is a reserved word" "{none: 1}"

let test_parses_a_name_that_starts_with_a_reserved_word () =
  check_parses_to "android" (Name "android") "android";
  check_parses_to "order_id" (Name "order_id") "order_id";
  check_parses_to "trueish" (Name "trueish") "trueish";
  check_parses_to "letter" (Name "letter") "letter"

let test_rejects_a_reserved_word_as_a_name () =
  List.iter
    (fun word -> check_rejects word word)
    [ "and"; "or"; "not"; "in"; "let"; "int64"; "string"; "bool" ]

let test_rejects_a_reserved_word_in_a_qualified_name () =
  check_rejects "qualifier" "and.id";
  check_rejects "attribute" "users.not"

let test_rejects_a_reserved_word_as_a_function_name () =
  check_rejects "stage" "users | not(active)"

let compare left operator right : Ast.t = Compare { left; operator; right }

let test_parses_each_comparison_operator () =
  List.iter
    (fun (spelling, (operator : Expression.comparison_operator)) ->
      check_parses_to spelling
        (compare (Name "id") operator (Literal (Int64 1L)))
        ("id " ^ spelling ^ " 1"))
    [
      ("=", Equal);
      ("<>", Not_equal);
      ("<", Less);
      ("<=", Less_equal);
      (">", Greater);
      (">=", Greater_equal);
    ]

let test_needs_no_whitespace_around_a_comparison () =
  check_parses_to "tight comparison"
    (compare (Name "id") Less_equal (Literal (Int64 1L)))
    "id<=1"

let test_rejects_a_chained_comparison () = check_rejects "chained" "1 < id < 3"

let test_parses_a_comparison_inside_an_argument () =
  check_parses_to "restrict"
    (Call
       {
         name = "restrict";
         arguments =
           [
             positional (Name "users");
             positional
               (compare
                  (Qualified_name { qualifier = "users"; name = "name" })
                  Equal (Literal (String "Bob")));
           ];
       })
    "users | restrict(users.name = \"Bob\")"

let test_parses_in () =
  check_parses_to "in"
    (In { value = Name "id"; subquery = Name "ids" })
    "id in ids"

let test_parses_in_with_a_grouped_pipeline () =
  check_parses_to "grouped pipeline"
    (In
       {
         value = Name "author_id";
         subquery =
           Call
             {
               name = "project";
               arguments =
                 [ positional (Name "authors"); positional (Name "id") ];
             };
       })
    "author_id in (authors | project id)"

let test_parses_in_as_a_stage_argument_without_parentheses () =
  check_parses_to "stage argument"
    (Call
       {
         name = "restrict";
         arguments =
           [
             positional (Name "books");
             positional (In { value = Name "author_id"; subquery = Name "ids" });
           ];
       })
    "books | restrict author_id in ids"

let test_binds_in_more_tightly_than_and_and_not () =
  check_parses_to "in then and"
    (And (In { value = Name "a"; subquery = Name "r" }, Name "b"))
    "a in r and b";
  check_parses_to "not in"
    (Not (In { value = Name "a"; subquery = Name "r" }))
    "not a in r"

let test_reads_a_name_starting_with_in_as_a_name () =
  check_parses_to "index"
    (Compare { left = Name "index"; operator = Equal; right = Name "inner" })
    "index = inner"

let test_parses_and () =
  check_parses_to "and" (And (Name "a", Name "b")) "a and b"

let test_parses_or () = check_parses_to "or" (Or (Name "a", Name "b")) "a or b"
let test_parses_not () = check_parses_to "not" (Not (Name "a")) "not a"

let test_chains_and_from_left_to_right () =
  check_parses_to "and chain"
    (And (And (Name "a", Name "b"), Name "c"))
    "a and b and c"

let test_binds_and_more_tightly_than_or () =
  check_parses_to "or then and"
    (Or (Name "a", And (Name "b", Name "c")))
    "a or b and c";
  check_parses_to "and then or"
    (Or (And (Name "a", Name "b"), Name "c"))
    "a and b or c"

let test_binds_not_more_loosely_than_a_comparison () =
  check_parses_to "not comparison"
    (Not (compare (Name "id") Equal (Literal (Int64 1L))))
    "not id = 1"

let test_allows_not_to_repeat () =
  check_parses_to "not not" (Not (Not (Name "a"))) "not not a"

let test_groups_with_parentheses () =
  check_parses_to "grouped"
    (And (Or (Name "a", Name "b"), Name "c"))
    "(a or b) and c"

let test_allows_a_pipeline_inside_parentheses () =
  check_parses_to "grouped pipeline"
    (cross (Name "users") (Name "orders"))
    "( users | cross(orders) )"

let test_reads_names_that_start_with_a_keyword () =
  check_parses_to "android and order"
    (And (Name "android", Name "order"))
    "android and order"

let test_rejects_and_with_nothing_after_it () =
  check_rejects "dangling and" "a and"

let test_rejects_an_unclosed_parenthesis () = check_rejects "unclosed" "(a or b"

let test_reports_a_reserved_word_inside_a_call () =
  check_rejects_with "argument" "`and` is a reserved word" "cross(users, and)"

let test_reports_a_reserved_word_as_a_first_argument () =
  check_rejects_with "first argument" "`or` is a reserved word" "cross(or)"

let test_reports_a_reserved_word_after_a_pipe () =
  check_rejects_with "stage" "`not` is a reserved word"
    "users | cross(orders) | not(active)"

let test_reports_a_reserved_word_after_and () =
  check_rejects_with "operand" "`or` is a reserved word" "a and or"

let test_reports_a_reserved_word_after_a_comparison () =
  check_rejects_with "right side" "`not` is a reserved word"
    "users | restrict(id = not)"

let test_reports_a_reserved_word_in_a_qualified_name () =
  check_rejects_with "attribute" "`not` is a reserved word"
    "users | restrict(users.not)"

let test_reports_an_unknown_escape_inside_a_call () =
  check_rejects_with "escape" "unrecognised escape sequence"
    "users | restrict(name = \"a\\nb\")"

let test_reports_an_integer_out_of_range_inside_a_call () =
  check_rejects_with "range" "integer out of range"
    "users | restrict(id = 99999999999999999999)"

let test_reports_trailing_input () =
  check_rejects_with "trailing" "unexpected `;`" "users;"

let test_reports_a_missing_value () =
  check_rejects_with "after comparison" "expected a value"
    "users | restrict(id = )";
  check_rejects_with "after comma" "expected a value" "cross(users, orders,)";
  check_rejects_with "after and" "expected a value" "a and"

let test_reports_a_missing_closing_parenthesis () =
  check_rejects_with "call" "expected `)`" "cross(users, orders";
  check_rejects_with "group" "expected `)`" "(a or b"

let test_reports_a_missing_name_after_a_pipe () =
  check_rejects_with "stage" "expected a name" "users |"

let test_reports_an_unterminated_string () =
  check_rejects_with "string" "unterminated string"
    "users | restrict(name = \"Bob)"

let test_reports_a_minus_sign_without_digits () =
  check_rejects_with "minus" "expected a digit" "users | restrict(id = -x)"

let test_reports_where_trailing_input_starts () =
  check_fails_at "trailing" 5 "users;"

let test_reports_where_a_value_was_expected () =
  check_fails_at "after comparison" 22 "users | restrict(id = )"

let test_reports_the_end_of_input_for_a_missing_parenthesis () =
  check_fails_at "call" 19 "cross(users, orders"

let test_counts_line_breaks_in_the_offset () =
  check_fails_at "second line" 6 "users\n;"

let test_places_a_reserved_word_error_just_after_the_word () =
  check_fails_at "reserved word" 16 "cross(users, and)"

let call name arguments : Ast.t =
  Call { name; arguments = List.map positional arguments }

let test_parses_as_on_a_call_argument () =
  check_parses_to "as"
    (call "project"
       [ Name "users"; As { value = Name "name"; name = "full_name" } ])
    "project(users, name as full_name)"

let test_parses_as_on_a_stage_argument_without_parentheses () =
  check_parses_to "as"
    (call "project"
       [
         Name "users"; Name "id"; As { value = Name "name"; name = "full_name" };
       ])
    "users | project id, name as full_name"

let test_parses_as_inside_grouping_parentheses () =
  check_parses_to "as"
    (call "cross" [ As { value = Name "users"; name = "u" }; Name "orders" ])
    "(users as u) | cross(orders)"

let test_as_binds_more_loosely_than_a_comparison () =
  check_parses_to "as"
    (call "restrict"
       [
         Name "users";
         As
           {
             value =
               Compare
                 {
                   left = Name "id";
                   operator = Equal;
                   right = Literal (Int64 1L);
                 };
             name = "matched";
           };
       ])
    "restrict(users, id = 1 as matched)"

let test_rejects_as_inside_a_comparison () =
  check_rejects_with "as" "unexpected `>`" "users | restrict year as y > 1980"

let test_reports_a_missing_name_after_as () =
  check_rejects_with "as" "expected a name" "project(users, name as)"

let test_rejects_as_as_a_name () =
  check_rejects_with "as" "`as` is a reserved word" "project(users, as)"

let test_reads_a_bare_name_after_a_pipe_as_a_call () =
  check_parses_to "bare stage" (call "type" [ Name "users" ]) "users | type"

let test_parses_a_stage_without_parentheses () =
  check_parses_to "stage"
    (call "restrict" [ Name "users"; Name "active" ])
    "users | restrict active"

let test_runs_stage_arguments_to_the_next_pipe () =
  check_parses_to "two stages"
    (call "restrict" [ cross (Name "users") (Name "orders"); Name "active" ])
    "users | cross orders | restrict active"

let test_separates_stage_arguments_with_commas () =
  check_parses_to "join"
    (Call
       {
         name = "join";
         arguments =
           [
             positional (Name "users");
             positional (Name "orders");
             named "on" (Name "matches");
           ];
       })
    "users | join orders, on: matches"

let test_takes_a_whole_boolean_expression_as_a_stage_argument () =
  check_parses_to "boolean"
    (call "restrict"
       [ Name "users"; Or (And (Name "a", Name "b"), Not (Name "c")) ])
    "users | restrict a and b or not c"

let test_groups_the_first_argument_after_a_space () =
  check_parses_to "grouped first argument"
    (call "restrict" [ Name "users"; And (Or (Name "a", Name "b"), Name "c") ])
    "users | restrict (a or b) and c"

let test_parses_a_whole_query_as_a_call_without_parentheses () =
  check_parses_to "whole query"
    (call "restrict" [ Name "users"; Name "active" ])
    "restrict users, active"

let test_pipes_a_call_without_parentheses () =
  check_parses_to "piped"
    (call "type" [ call "restrict" [ Name "users"; Name "active" ] ])
    "restrict users, active | type"

let test_keeps_a_call_with_parentheses_at_the_start_of_an_expression () =
  check_parses_to "call then and"
    (And (call "f" [ Name "a" ], Name "b"))
    "f(a) and b"

let test_allows_a_stage_without_parentheses_inside_parentheses () =
  check_parses_to "inside a call"
    (call "exists"
       [
         call "restrict" [ Name "orders"; compare (Name "a") Equal (Name "b") ];
       ])
    "exists(orders | restrict a = b)";
  check_parses_to "inside a group"
    (call "type" [ call "restrict" [ Name "users"; Name "active" ] ])
    "(restrict users, active) | type"

let test_ignores_a_space_before_the_parenthesis_inside_an_argument () =
  check_parses_to "spaced call"
    (call "restrict" [ Name "users"; call "exists" [ Name "orders" ] ])
    "users | restrict exists (orders)"

let test_rejects_a_call_without_parentheses_inside_an_argument () =
  let message = "a call inside an argument needs parentheses" in
  check_rejects_with "stage argument" message "users | restrict exists orders";
  check_rejects_with "call argument" message "cross(restrict users, orders)";
  check_rejects_with "later argument" message
    "join users, restrict orders, active";
  check_rejects_with "row argument" message "users | restrict exists {id: 1}"

let test_suggests_a_space_when_an_operator_follows_a_stage_call () =
  let message name =
    Printf.sprintf
      "`%s(` with no space opens an argument list; add a space to group the \
       first argument"
      name
  in
  check_rejects_with "and" (message "restrict") "users | restrict(a or b) and c";
  check_rejects_with "or" (message "restrict") "users | restrict(a) or b";
  check_rejects_with "comparison" (message "f") "users | f(id) = 1";
  check_rejects_with "in" (message "f") "users | f(id) in ids"

let bare name : Row.attribute_reference = { qualifier = None; name }

let test_parses_a_row () =
  check_parses_to "row"
    (Row
       [
         (bare "id", Int64 1L);
         (bare "name", String "Alice");
         (bare "active", Bool true);
       ])
    "{id: 1, name: \"Alice\", active: true}"

let test_parses_a_qualified_attribute_in_a_row () =
  check_parses_to "qualified"
    (Row [ ({ qualifier = Some "users"; name = "id" }, Int64 1L) ])
    "{users.id: 1}"

let test_ignores_whitespace_inside_a_row () =
  check_parses_to "spaced"
    (Row [ (bare "id", Int64 1L); (bare "name", String "Alice") ])
    "{ id: 1 , name:\"Alice\" }"

let test_pipes_a_row_into_a_stage () =
  check_parses_to "piped"
    (call "type" [ Row [ (bare "id", Int64 1L) ] ])
    "{id: 1} | type"

let test_reports_a_missing_colon_in_a_row () =
  check_rejects_with "missing colon" "expected `:`" "{id 1}"

let test_reports_a_row_value_that_is_not_a_literal () =
  check_rejects_with "name as value" "expected a literal or a type name"
    "{id: other}";
  check_rejects_with "comparison as value" "expected `}`" "{id: 1 = 1}"

let test_reports_a_missing_closing_brace () =
  check_rejects_with "unclosed" "expected `}`" "{id: 1"

let test_rejects_an_empty_row () =
  check_rejects_with "empty" "expected a name" "{}"

let test_parses_a_relation_of_named_rows () =
  check_parses_to "relation"
    (Relation
       {
         rows = [ [ (bare "id", Int64 1L) ]; [ (bare "id", Int64 2L) ] ];
         key = [];
       })
    "[{id: 1}, {id: 2}]"

let test_ignores_whitespace_inside_a_relation () =
  check_parses_to "spaced"
    (Relation
       {
         rows = [ [ (bare "id", Int64 1L) ]; [ (bare "id", Int64 2L) ] ];
         key = [];
       })
    "[ {id: 1} ,{id: 2} ]"

let test_reports_a_relation_element_that_is_not_a_row () =
  check_rejects_with "scalar element" "expected `{`" "[1]"

let test_reports_a_missing_closing_bracket () =
  check_rejects_with "unclosed" "expected `]`" "[{id: 1}"

let test_rejects_an_empty_relation_without_a_type () =
  check_rejects_with "empty" "expected `{`" "[]"

let test_reports_a_named_row_without_values () =
  check_rejects_with "heading as a row" "expected a value for \"id\"" "[{id}]"

let heading_attribute ?kind name : Ast.heading_attribute =
  { reference = bare name; kind }

let test_parses_a_positional_relation () =
  check_parses_to "positional"
    (Positional_relation
       {
         heading = [ heading_attribute "id"; heading_attribute "name" ];
         key = [ bare "id" ];
         rows = [ [ Int64 1L; String "Alice" ]; [ Int64 2L; String "Bob" ] ];
       })
    "{id, name}[(1, \"Alice\"), (2, \"Bob\")] key {id}"

let test_ignores_whitespace_and_newlines_in_a_positional_relation () =
  check_parses_to "printed form"
    (Positional_relation
       {
         heading = [ heading_attribute "id"; heading_attribute "name" ];
         key = [ bare "id" ];
         rows = [ [ Int64 1L; String "Alice" ]; [ Int64 2L; String "Bob" ] ];
       })
    "{ id , name }[\n  (1, \"Alice\"),\n  (2,  \"Bob\" )\n]\n key { id }"

let test_parses_qualified_attributes_in_a_heading () =
  check_parses_to "qualified"
    (Positional_relation
       {
         heading =
           [
             {
               reference = { qualifier = Some "users"; name = "id" };
               kind = None;
             };
             {
               reference = { qualifier = Some "orders"; name = "id" };
               kind = None;
             };
           ];
         key = [];
         rows = [ [ Int64 1L; Int64 2L ] ];
       })
    "{users.id, orders.id}[(1, 2)]"

let test_parses_types_in_a_heading () =
  check_parses_to "typed"
    (Positional_relation
       {
         heading =
           [
             heading_attribute ~kind:Int64 "id";
             heading_attribute "name";
             heading_attribute ~kind:Bool "active";
           ];
         key = [ bare "id" ];
         rows = [ [ Int64 1L; String "Alice"; Bool true ] ];
       })
    "{id: int64, name, active: bool}[(1, \"Alice\", true)] key {id}"

let test_parses_an_empty_relation () =
  check_parses_to "empty"
    (Positional_relation
       {
         heading =
           [
             heading_attribute ~kind:Int64 "id";
             heading_attribute ~kind:String "name";
           ];
         key = [ bare "id" ];
         rows = [];
       })
    "{id: int64, name: string}[ ] key {id}"

let test_reads_braces_without_a_bracket_as_a_row () =
  check_rejects_with "heading alone" "expected a value for \"id\"" "{id, name}";
  check_rejects_with "space before bracket" "expected a value for \"id\""
    "{id} [(1)]"

let test_rejects_a_value_in_a_heading () =
  check_rejects_with "value in heading" "a heading can't give values"
    "{id: 1}[(1)]"

let test_reports_a_positional_row_without_parentheses () =
  check_rejects_with "bare value" "expected `(`" "{id}[1]"

let test_reports_a_missing_closing_parenthesis_in_a_positional_row () =
  check_rejects_with "unclosed row" "expected `)`" "{id}[(1]"

let test_reports_a_missing_closing_bracket_after_positional_rows () =
  check_rejects_with "unclosed relation" "expected `]`" "{id}[(1)"

let test_parses_a_row_type () =
  check_parses_to "row type"
    (Row_type [ (bare "id", Int64); (bare "name", String) ])
    "{id: int64, name: string}"

let test_parses_a_uuid_in_braces () =
  let text = "deadbeef-7a3b-7c1d-9e2f-4a5b6c7d8e9f" in
  check_parses_to "row"
    (Row [ (bare "id", uuid text) ])
    (Printf.sprintf "{id: %s}" text);
  check_parses_to "row type" (Row_type [ (bare "id", Uuid) ]) "{id: uuid}"

let test_parses_a_key_after_a_relation_type () =
  check_parses_to "two attributes"
    (Relation_type
       {
         attribute_types =
           [ (bare "book_id", Int64); (bare "member_id", Int64) ];
         key = [ bare "book_id"; bare "member_id" ];
       })
    "[{book_id: int64, member_id: int64}] key { book_id , member_id }"

let test_parses_a_qualified_key_after_positional_rows () =
  check_parses_to "qualified"
    (Positional_relation
       {
         heading =
           [
             {
               reference = { qualifier = Some "users"; name = "id" };
               kind = None;
             };
           ];
         key = [ { qualifier = Some "users"; name = "id" } ];
         rows = [ [ Int64 1L ] ];
       })
    "{users.id}[(1)] key {users.id}"

let test_rejects_a_second_key () =
  check_rejects_with "second key" "a relation can have only one key"
    "[{id: int64, email: string}] key {id} key {email}"

let test_rejects_an_empty_key () =
  check_rejects_with "empty key" "expected a name" "[{id: int64}] key {}"

let test_rejects_a_key_with_no_braces () =
  check_rejects_with "no braces" "expected `{`" "[{id: int64}] key id"

let test_rejects_a_key_after_a_row () =
  check_rejects_with "after a row" "a row can't have a key" "{id: 1} key {id}";
  check_rejects_with "after a row type" "a row type can't have a key"
    "{id: int64} key {id}"

let test_rejects_a_key_on_a_querys_result () =
  let message = "only a relation literal or type can be given a key" in
  check_rejects_with "after a table" message "authors key {id}";
  check_rejects_with "after an argument" message
    "authors | project name key {name}";
  check_rejects_with "after a stage's parentheses" message
    "authors | project(name) key {name}";
  check_rejects_with "after a stage with no arguments" message
    "authors | type key {name}";
  check_rejects_with "after a call" message "cross(users, orders) key {id}";
  check_rejects_with "after a group" message "(authors) key {id}";
  check_rejects_with "after a comparison" message
    "authors | restrict id = 1 key {id}";
  check_rejects_with "after a default" message
    "authors | restrict active ?? true key {id}";
  check_rejects_with "after a qualified name" message
    "authors | project authors.name key {name}"

let test_rejects_a_key_inside_the_braces () =
  let message =
    "a key goes after the closing bracket, as in `[...] key {id}`"
  in
  check_rejects_with "in a type" message "[{id: int64 key, name: string}]";
  check_rejects_with "in a heading" message "{id key, name}[(1, \"Alice\")]";
  check_rejects_with "in a row" message "[{id: 1 key}]"

let test_rejects_a_key_before_the_closing_bracket () =
  let message =
    "a key goes after the closing bracket, as in `[...] key {id}`"
  in
  check_rejects_with "before the rows" message
    "{id, name} key {id} [(1, \"Alice\")]";
  check_rejects_with "before typed rows" message "{id: int64, name} key {id}[]";
  check_rejects_with "in a type's brackets" message "[{id: int64} key {id}]";
  check_rejects_with "in a relation's brackets" message
    "[{id: 1}, {id: 2} key {id}]"

let test_reports_a_value_in_a_row_type () =
  check_rejects_with "value in row type" "expected a type for \"name\""
    "{id: int64, name: \"Alice\"}"

let test_parses_a_relation_type () =
  check_parses_to "relation type"
    (Relation_type
       {
         attribute_types = [ (bare "id", Int64); (bare "name", String) ];
         key = [ bare "id" ];
       })
    "[{id: int64, name: string}] key {id}"

let test_parses_a_relation_type_without_a_key () =
  check_parses_to "no key"
    (Relation_type { attribute_types = [ (bare "active", Bool) ]; key = [] })
    "[ { active: bool } ]"

let test_reports_an_untyped_attribute_in_a_relation_type () =
  check_rejects_with "untyped" "expected a type for \"name\""
    "[{id: int64, name}] key {id}"

let test_parses_an_optional_type_in_a_relation_type () =
  check_parses_to "optional"
    (Relation_type
       {
         attribute_types =
           [ (bare "id", Int64); (bare "phone", Optional String) ];
         key = [ bare "id" ];
       })
    "[{id: int64, phone: string?}] key {id}"

let test_parses_an_optional_type_in_a_heading () =
  check_parses_to "optional"
    (Positional_relation
       {
         heading =
           [
             heading_attribute "id";
             heading_attribute ~kind:(Optional String) "phone";
           ];
         key = [];
         rows = [ [ Int64 1L; String "555" ] ];
       })
    "{id, phone: string?}[(1, \"555\")]"

let test_parses_an_optional_type_in_a_row_type () =
  check_parses_to "optional"
    (Row_type [ (bare "age", Optional Int64) ])
    "{age: int64?}"

let test_rejects_an_optional_optional_type () =
  check_rejects_with "two marks" "a type can be optional only once"
    "{age: int64??}"

let test_rejects_a_second_row_after_a_relation_type () =
  check_rejects_with "two types" "expected `]`" "[{id: int64}, {id: int64}]"

let () =
  Alcotest.run "ra_parser"
    [
      ( "names",
        [
          Alcotest.test_case "parses a bare name" `Quick test_parses_a_bare_name;
          Alcotest.test_case
            "accepts digits and underscores after the first letter" `Quick
            test_accepts_digits_and_underscores_after_the_first_letter;
          Alcotest.test_case "ignores surrounding whitespace" `Quick
            test_ignores_surrounding_whitespace;
          Alcotest.test_case "rejects empty input" `Quick
            test_rejects_empty_input;
          Alcotest.test_case "rejects a name starting with a digit" `Quick
            test_rejects_a_name_starting_with_a_digit;
          Alcotest.test_case "rejects trailing input" `Quick
            test_rejects_trailing_input;
        ] );
      ( "calls",
        [
          Alcotest.test_case "parses a call with positional arguments" `Quick
            test_parses_a_call_with_positional_arguments;
          Alcotest.test_case "ignores whitespace inside the parentheses" `Quick
            test_ignores_whitespace_inside_the_parentheses;
          Alcotest.test_case "parses a named argument" `Quick
            test_parses_a_named_argument;
          Alcotest.test_case "parses a call with no arguments" `Quick
            test_parses_a_call_with_no_arguments;
          Alcotest.test_case "parses a call inside an argument" `Quick
            test_parses_a_call_inside_an_argument;
          Alcotest.test_case "rejects a tuple as the first argument" `Quick
            test_rejects_a_tuple_as_the_first_argument;
          Alcotest.test_case "rejects a missing closing parenthesis" `Quick
            test_rejects_a_missing_closing_parenthesis;
          Alcotest.test_case "rejects a trailing comma" `Quick
            test_rejects_a_trailing_comma;
          Alcotest.test_case "rejects a space before a label's colon" `Quick
            test_rejects_a_space_before_a_label_colon;
        ] );
      ( "pipes",
        [
          Alcotest.test_case "passes the piped value as the first argument"
            `Quick test_passes_the_piped_value_as_the_first_argument;
          Alcotest.test_case "puts the piped value before named arguments"
            `Quick test_puts_the_piped_value_before_named_arguments;
          Alcotest.test_case "pipes into a call with no other arguments" `Quick
            test_pipes_into_a_call_with_no_other_arguments;
          Alcotest.test_case "chains stages left to right" `Quick
            test_chains_stages_left_to_right;
          Alcotest.test_case "needs no whitespace around the pipe" `Quick
            test_needs_no_whitespace_around_the_pipe;
          Alcotest.test_case "allows a pipeline inside an argument" `Quick
            test_allows_a_pipeline_inside_an_argument;
          Alcotest.test_case "rejects a pipe with nothing after it" `Quick
            test_rejects_a_pipe_with_nothing_after_it;
          Alcotest.test_case "rejects a pipe with nothing before it" `Quick
            test_rejects_a_pipe_with_nothing_before_it;
        ] );
      ( "expressions",
        [
          Alcotest.test_case "parses a qualified name" `Quick
            test_parses_a_qualified_name;
          Alcotest.test_case "parses an integer" `Quick test_parses_an_integer;
          Alcotest.test_case "parses a UUID" `Quick test_parses_a_uuid;
          Alcotest.test_case "parses an upper-case UUID" `Quick
            test_parses_an_upper_case_uuid;
          Alcotest.test_case "reports a malformed UUID" `Quick
            test_reports_a_malformed_uuid;
          Alcotest.test_case "parses a UUID and its type in braces" `Quick
            test_parses_a_uuid_in_braces;
          Alcotest.test_case "parses a name that looks like hex" `Quick
            test_parses_a_name_that_looks_like_hex;
          Alcotest.test_case "parses a negative integer" `Quick
            test_parses_a_negative_integer;
          Alcotest.test_case "rejects an integer out of range" `Quick
            test_rejects_an_integer_out_of_range;
          Alcotest.test_case "parses a string" `Quick test_parses_a_string;
          Alcotest.test_case "parses escapes in a string" `Quick
            test_parses_escapes_in_a_string;
          Alcotest.test_case "rejects an unknown escape" `Quick
            test_rejects_an_unknown_escape;
          Alcotest.test_case "parses true and false" `Quick
            test_parses_true_and_false;
          Alcotest.test_case "parses none" `Quick test_parses_none;
          Alcotest.test_case "parses none in a comparison" `Quick
            test_parses_none_in_a_comparison;
          Alcotest.test_case "parses a default" `Quick test_parses_a_default;
          Alcotest.test_case "parses a default without spaces" `Quick
            test_parses_a_default_without_spaces;
          Alcotest.test_case "a default binds tighter than a comparison" `Quick
            test_a_default_binds_tighter_than_a_comparison;
          Alcotest.test_case "defaults chain to the right" `Quick
            test_defaults_chain_to_the_right;
          Alcotest.test_case "rejects a default with nothing after it" `Quick
            test_rejects_a_default_with_nothing_after_it;
          Alcotest.test_case "rejects none as a name" `Quick
            test_rejects_none_as_a_name;
          Alcotest.test_case "parses a name that starts with a reserved word"
            `Quick test_parses_a_name_that_starts_with_a_reserved_word;
          Alcotest.test_case "rejects a reserved word as a name" `Quick
            test_rejects_a_reserved_word_as_a_name;
          Alcotest.test_case "rejects a reserved word in a qualified name"
            `Quick test_rejects_a_reserved_word_in_a_qualified_name;
          Alcotest.test_case "rejects a reserved word as a function name" `Quick
            test_rejects_a_reserved_word_as_a_function_name;
          Alcotest.test_case "parses each comparison operator" `Quick
            test_parses_each_comparison_operator;
          Alcotest.test_case "needs no whitespace around a comparison" `Quick
            test_needs_no_whitespace_around_a_comparison;
          Alcotest.test_case "rejects a chained comparison" `Quick
            test_rejects_a_chained_comparison;
          Alcotest.test_case "parses a comparison inside an argument" `Quick
            test_parses_a_comparison_inside_an_argument;
        ] );
      ( "in",
        [
          Alcotest.test_case "parses in" `Quick test_parses_in;
          Alcotest.test_case "parses in with a grouped pipeline" `Quick
            test_parses_in_with_a_grouped_pipeline;
          Alcotest.test_case "parses in as a stage argument without parentheses"
            `Quick test_parses_in_as_a_stage_argument_without_parentheses;
          Alcotest.test_case "binds in more tightly than and and not" `Quick
            test_binds_in_more_tightly_than_and_and_not;
          Alcotest.test_case "reads a name starting with in as a name" `Quick
            test_reads_a_name_starting_with_in_as_a_name;
        ] );
      ( "boolean operators",
        [
          Alcotest.test_case "parses and" `Quick test_parses_and;
          Alcotest.test_case "parses or" `Quick test_parses_or;
          Alcotest.test_case "parses not" `Quick test_parses_not;
          Alcotest.test_case "chains and from left to right" `Quick
            test_chains_and_from_left_to_right;
          Alcotest.test_case "binds and more tightly than or" `Quick
            test_binds_and_more_tightly_than_or;
          Alcotest.test_case "binds not more loosely than a comparison" `Quick
            test_binds_not_more_loosely_than_a_comparison;
          Alcotest.test_case "allows not to repeat" `Quick
            test_allows_not_to_repeat;
          Alcotest.test_case "groups with parentheses" `Quick
            test_groups_with_parentheses;
          Alcotest.test_case "allows a pipeline inside parentheses" `Quick
            test_allows_a_pipeline_inside_parentheses;
          Alcotest.test_case "reads names that start with a keyword" `Quick
            test_reads_names_that_start_with_a_keyword;
          Alcotest.test_case "rejects and with nothing after it" `Quick
            test_rejects_and_with_nothing_after_it;
          Alcotest.test_case "rejects an unclosed parenthesis" `Quick
            test_rejects_an_unclosed_parenthesis;
        ] );
      ( "error messages",
        [
          Alcotest.test_case "reports a reserved word inside a call" `Quick
            test_reports_a_reserved_word_inside_a_call;
          Alcotest.test_case "reports a reserved word as a first argument"
            `Quick test_reports_a_reserved_word_as_a_first_argument;
          Alcotest.test_case "reports a reserved word after a pipe" `Quick
            test_reports_a_reserved_word_after_a_pipe;
          Alcotest.test_case "reports a reserved word after and" `Quick
            test_reports_a_reserved_word_after_and;
          Alcotest.test_case "reports a reserved word after a comparison" `Quick
            test_reports_a_reserved_word_after_a_comparison;
          Alcotest.test_case "reports a reserved word in a qualified name"
            `Quick test_reports_a_reserved_word_in_a_qualified_name;
          Alcotest.test_case "reports an unknown escape inside a call" `Quick
            test_reports_an_unknown_escape_inside_a_call;
          Alcotest.test_case "reports an integer out of range inside a call"
            `Quick test_reports_an_integer_out_of_range_inside_a_call;
          Alcotest.test_case "reports trailing input" `Quick
            test_reports_trailing_input;
          Alcotest.test_case "reports a missing value" `Quick
            test_reports_a_missing_value;
          Alcotest.test_case "reports a missing closing parenthesis" `Quick
            test_reports_a_missing_closing_parenthesis;
          Alcotest.test_case "reports a missing name after a pipe" `Quick
            test_reports_a_missing_name_after_a_pipe;
          Alcotest.test_case "reports an unterminated string" `Quick
            test_reports_an_unterminated_string;
          Alcotest.test_case "reports a minus sign without digits" `Quick
            test_reports_a_minus_sign_without_digits;
          Alcotest.test_case "reports where trailing input starts" `Quick
            test_reports_where_trailing_input_starts;
          Alcotest.test_case "reports where a value was expected" `Quick
            test_reports_where_a_value_was_expected;
          Alcotest.test_case
            "reports the end of input for a missing parenthesis" `Quick
            test_reports_the_end_of_input_for_a_missing_parenthesis;
          Alcotest.test_case "counts line breaks in the offset" `Quick
            test_counts_line_breaks_in_the_offset;
          Alcotest.test_case "places a reserved word error just after the word"
            `Quick test_places_a_reserved_word_error_just_after_the_word;
        ] );
      ( "as",
        [
          Alcotest.test_case "parses as on a call argument" `Quick
            test_parses_as_on_a_call_argument;
          Alcotest.test_case "parses as on a stage argument without parentheses"
            `Quick test_parses_as_on_a_stage_argument_without_parentheses;
          Alcotest.test_case "parses as inside grouping parentheses" `Quick
            test_parses_as_inside_grouping_parentheses;
          Alcotest.test_case "as binds more loosely than a comparison" `Quick
            test_as_binds_more_loosely_than_a_comparison;
          Alcotest.test_case "rejects as inside a comparison" `Quick
            test_rejects_as_inside_a_comparison;
          Alcotest.test_case "reports a missing name after as" `Quick
            test_reports_a_missing_name_after_as;
          Alcotest.test_case "rejects as as a name" `Quick
            test_rejects_as_as_a_name;
        ] );
      ( "calls without parentheses",
        [
          Alcotest.test_case "reads a bare name after a pipe as a call" `Quick
            test_reads_a_bare_name_after_a_pipe_as_a_call;
          Alcotest.test_case "parses a stage without parentheses" `Quick
            test_parses_a_stage_without_parentheses;
          Alcotest.test_case "runs stage arguments to the next pipe" `Quick
            test_runs_stage_arguments_to_the_next_pipe;
          Alcotest.test_case "separates stage arguments with commas" `Quick
            test_separates_stage_arguments_with_commas;
          Alcotest.test_case
            "takes a whole boolean expression as a stage argument" `Quick
            test_takes_a_whole_boolean_expression_as_a_stage_argument;
          Alcotest.test_case "groups the first argument after a space" `Quick
            test_groups_the_first_argument_after_a_space;
          Alcotest.test_case
            "parses a whole query as a call without parentheses" `Quick
            test_parses_a_whole_query_as_a_call_without_parentheses;
          Alcotest.test_case "pipes a call without parentheses" `Quick
            test_pipes_a_call_without_parentheses;
          Alcotest.test_case
            "keeps a call with parentheses at the start of an expression" `Quick
            test_keeps_a_call_with_parentheses_at_the_start_of_an_expression;
          Alcotest.test_case
            "allows a stage without parentheses inside parentheses" `Quick
            test_allows_a_stage_without_parentheses_inside_parentheses;
          Alcotest.test_case
            "ignores a space before the parenthesis inside an argument" `Quick
            test_ignores_a_space_before_the_parenthesis_inside_an_argument;
          Alcotest.test_case
            "rejects a call without parentheses inside an argument" `Quick
            test_rejects_a_call_without_parentheses_inside_an_argument;
          Alcotest.test_case
            "suggests a space when an operator follows a stage call" `Quick
            test_suggests_a_space_when_an_operator_follows_a_stage_call;
        ] );
      ( "rows",
        [
          Alcotest.test_case "parses a row" `Quick test_parses_a_row;
          Alcotest.test_case "parses a qualified attribute in a row" `Quick
            test_parses_a_qualified_attribute_in_a_row;
          Alcotest.test_case "ignores whitespace inside a row" `Quick
            test_ignores_whitespace_inside_a_row;
          Alcotest.test_case "pipes a row into a stage" `Quick
            test_pipes_a_row_into_a_stage;
          Alcotest.test_case "reports a missing colon in a row" `Quick
            test_reports_a_missing_colon_in_a_row;
          Alcotest.test_case "reports a row value that is not a literal" `Quick
            test_reports_a_row_value_that_is_not_a_literal;
          Alcotest.test_case "reports a missing closing brace" `Quick
            test_reports_a_missing_closing_brace;
          Alcotest.test_case "rejects an empty row" `Quick
            test_rejects_an_empty_row;
        ] );
      ( "relations",
        [
          Alcotest.test_case "parses a relation of named rows" `Quick
            test_parses_a_relation_of_named_rows;
          Alcotest.test_case "ignores whitespace inside a relation" `Quick
            test_ignores_whitespace_inside_a_relation;
          Alcotest.test_case "reports a relation element that is not a row"
            `Quick test_reports_a_relation_element_that_is_not_a_row;
          Alcotest.test_case "reports a missing closing bracket" `Quick
            test_reports_a_missing_closing_bracket;
          Alcotest.test_case "rejects an empty relation without a type" `Quick
            test_rejects_an_empty_relation_without_a_type;
          Alcotest.test_case "reports a named row without values" `Quick
            test_reports_a_named_row_without_values;
          Alcotest.test_case "parses a positional relation" `Quick
            test_parses_a_positional_relation;
          Alcotest.test_case
            "ignores whitespace and newlines in a positional relation" `Quick
            test_ignores_whitespace_and_newlines_in_a_positional_relation;
          Alcotest.test_case "parses qualified attributes in a heading" `Quick
            test_parses_qualified_attributes_in_a_heading;
          Alcotest.test_case "parses types in a heading" `Quick
            test_parses_types_in_a_heading;
          Alcotest.test_case "parses an empty relation" `Quick
            test_parses_an_empty_relation;
          Alcotest.test_case "reads braces without a bracket as a row" `Quick
            test_reads_braces_without_a_bracket_as_a_row;
          Alcotest.test_case "rejects a value in a heading" `Quick
            test_rejects_a_value_in_a_heading;
          Alcotest.test_case "reports a positional row without parentheses"
            `Quick test_reports_a_positional_row_without_parentheses;
          Alcotest.test_case
            "reports a missing closing parenthesis in a positional row" `Quick
            test_reports_a_missing_closing_parenthesis_in_a_positional_row;
          Alcotest.test_case
            "reports a missing closing bracket after positional rows" `Quick
            test_reports_a_missing_closing_bracket_after_positional_rows;
        ] );
      ( "types",
        [
          Alcotest.test_case "parses a row type" `Quick test_parses_a_row_type;
          Alcotest.test_case "parses a key after a relation type" `Quick
            test_parses_a_key_after_a_relation_type;
          Alcotest.test_case "parses a qualified key after positional rows"
            `Quick test_parses_a_qualified_key_after_positional_rows;
          Alcotest.test_case "rejects a second key" `Quick
            test_rejects_a_second_key;
          Alcotest.test_case "rejects an empty key" `Quick
            test_rejects_an_empty_key;
          Alcotest.test_case "rejects a key with no braces" `Quick
            test_rejects_a_key_with_no_braces;
          Alcotest.test_case "rejects a key after a row" `Quick
            test_rejects_a_key_after_a_row;
          Alcotest.test_case "rejects a key on a query's result" `Quick
            test_rejects_a_key_on_a_querys_result;
          Alcotest.test_case "rejects a key inside the braces" `Quick
            test_rejects_a_key_inside_the_braces;
          Alcotest.test_case "rejects a key before the closing bracket" `Quick
            test_rejects_a_key_before_the_closing_bracket;
          Alcotest.test_case "reports a value in a row type" `Quick
            test_reports_a_value_in_a_row_type;
          Alcotest.test_case "parses a relation type" `Quick
            test_parses_a_relation_type;
          Alcotest.test_case "parses a relation type without a key" `Quick
            test_parses_a_relation_type_without_a_key;
          Alcotest.test_case "reports an untyped attribute in a relation type"
            `Quick test_reports_an_untyped_attribute_in_a_relation_type;
          Alcotest.test_case "rejects a second row after a relation type" `Quick
            test_rejects_a_second_row_after_a_relation_type;
          Alcotest.test_case "parses an optional type in a relation type" `Quick
            test_parses_an_optional_type_in_a_relation_type;
          Alcotest.test_case "parses an optional type in a heading" `Quick
            test_parses_an_optional_type_in_a_heading;
          Alcotest.test_case "parses an optional type in a row type" `Quick
            test_parses_an_optional_type_in_a_row_type;
          Alcotest.test_case "rejects an optional optional type" `Quick
            test_rejects_an_optional_optional_type;
        ] );
    ]
