(** Tests for how often [Translate] marks a subquery to run: once, when it
    doesn't use the row its expression is evaluated against, or once per row. *)

open Dovetail_plan
open Test_helpers
open Dovetail_core

(* Attributes of [table_name], each qualified by the table's name, with [id] as the
   key. *)
let table_kind table_name names : Relation.kind =
  {
    row_kind =
      List.map
        (fun name : Row.attribute ->
          { name; kind = Int64; qualifier = Some table_name })
        names;
    refinements = [ Key [ { qualifier = Some table_name; name = "id" } ] ];
  }

let catalog = function
  | "users" -> Some (table_kind "users" [ "id"; "name"; "active" ])
  | "orders" -> Some (table_kind "orders" [ "id"; "user_id"; "description" ])
  | _ -> None

let scan table_name : Logical.t = Scan { table_name; written_as = "scan" }

let restrict input predicate : Logical.t =
  Restrict { input; predicate; written_as = "restrict" }

let qualified qualifier name =
  expression_qualified_attribute_reference ~qualifier ~name

let equal left right = expression_compare ~left ~operator:Equal ~right
let one = expression_literal (Scalar.Int64 1L)

(* [exists(orders | restrict orders.user_id = qualifier.id)]. *)
let orders_of qualifier : Logical.t Expression.t =
  Exists
    (restrict (scan "orders")
       (equal (qualified "orders" "user_id") (qualified qualifier "id")))

let format_runs formatter (runs : Physical.runs) =
  Format.pp_print_string formatter
    (match runs with Once -> "Once" | Once_per_row -> "Once_per_row")

let runs_testable = Alcotest.testable format_runs ( = )

(* The marks of the subqueries in the expression of [plan]'s top operator,
   left to right. *)
let top_subquery_marks (plan : Physical.t) =
  let expression =
    match plan with
    | Filter { predicate; _ } | Nested_loop_join { predicate; _ } -> predicate
    | Expression expression -> expression
    | _ -> Alcotest.failf "no expression at the top of the plan"
  in
  List.map
    (fun ({ runs; _ } : Physical.subquery) -> runs)
    (Expression.subqueries expression)

let check_marks label expected logical =
  Alcotest.(check (list runs_testable))
    label expected
    (top_subquery_marks
       (Translate.translate ~find_table_kind:catalog
          ~find_row_count:find_equal_row_count logical))

let test_a_subquery_with_no_outer_references_runs_once () =
  check_marks "once" [ Once ] (restrict (scan "users") (Exists (scan "orders")))

let test_a_subquery_using_the_current_row_runs_once_per_row () =
  check_marks "once per row" [ Once_per_row ]
    (restrict (scan "users") (orders_of "users"))

let test_a_subquery_using_only_an_enclosing_row_runs_once () =
  check_marks "once" [ Once ] (restrict (scan "users") (orders_of "c"))

let test_a_renamed_tables_old_name_isnt_the_current_row () =
  check_marks "once" [ Once ]
    (restrict
       (Requalify { input = scan "users"; qualifier = "u" })
       (orders_of "users"))

let test_each_subquery_is_marked_on_its_own () =
  check_marks "once per row, then once" [ Once_per_row; Once ]
    (restrict (scan "users")
       (expression_and ~left:(orders_of "users") ~right:(orders_of "c")))

let test_a_nested_loop_joins_subquery_sees_the_joined_row () =
  check_marks "once per row" [ Once_per_row ]
    (restrict
       (Cross_product
          { left = scan "orders"; right = scan "users"; written_as = "cross" })
       (orders_of "users"))

let test_a_nested_loop_joins_subquery_can_run_once () =
  check_marks "once" [ Once ]
    (restrict
       (Cross_product
          { left = scan "orders"; right = scan "users"; written_as = "cross" })
       (orders_of "c"))

let test_a_key_lookups_leftover_subquery_sees_the_looked_up_row () =
  check_marks "once per row" [ Once_per_row ]
    (restrict (scan "users")
       (expression_and
          ~left:(equal (qualified "users" "id") one)
          ~right:(orders_of "users")))

let test_an_key_lookup_joins_leftover_subquery_sees_the_joined_row () =
  let plan =
    Translate.translate ~find_table_kind:catalog
      ~find_row_count:find_equal_row_count
      (restrict
         (Cross_product
            { left = scan "orders"; right = scan "users"; written_as = "cross" })
         (expression_and
            ~left:
              (equal (qualified "users" "id") (qualified "orders" "user_id"))
            ~right:(orders_of "users")))
  in
  (match plan with
  | Filter { input = Key_lookup_join _; _ } -> ()
  | _ -> Alcotest.fail "expected a filter over a key lookup join");
  Alcotest.(check (list runs_testable))
    "once per row" [ Once_per_row ] (top_subquery_marks plan)

let test_a_whole_query_expressions_subquery_runs_once () =
  check_marks "once" [ Once ] (Expression (Only (scan "users")))

let () =
  Alcotest.run "translate_subquery_runs"
    [
      ( "marks",
        [
          Alcotest.test_case "a subquery with no outer references runs once"
            `Quick test_a_subquery_with_no_outer_references_runs_once;
          Alcotest.test_case
            "a subquery using the current row runs once per row" `Quick
            test_a_subquery_using_the_current_row_runs_once_per_row;
          Alcotest.test_case "a subquery using only an enclosing row runs once"
            `Quick test_a_subquery_using_only_an_enclosing_row_runs_once;
          Alcotest.test_case "a renamed table's old name isn't the current row"
            `Quick test_a_renamed_tables_old_name_isnt_the_current_row;
          Alcotest.test_case "each subquery is marked on its own" `Quick
            test_each_subquery_is_marked_on_its_own;
        ] );
      ( "operators",
        [
          Alcotest.test_case "a nested loop join's subquery sees the joined row"
            `Quick test_a_nested_loop_joins_subquery_sees_the_joined_row;
          Alcotest.test_case "a nested loop join's subquery can run once" `Quick
            test_a_nested_loop_joins_subquery_can_run_once;
          Alcotest.test_case
            "a key lookup's leftover subquery sees the looked-up row" `Quick
            test_a_key_lookups_leftover_subquery_sees_the_looked_up_row;
          Alcotest.test_case
            "a key lookup join's leftover subquery sees the joined row" `Quick
            test_an_key_lookup_joins_leftover_subquery_sees_the_joined_row;
          Alcotest.test_case "a whole-query expression's subquery runs once"
            `Quick test_a_whole_query_expressions_subquery_runs_once;
        ] );
    ]
