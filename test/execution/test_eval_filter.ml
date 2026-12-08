(** End-to-end tests for [Eval] on [Physical.Filter].

    Predicate validation lives in [Plan.Typecheck]; these tests exercise the
    happy-path closure behaviour against fixture rows. *)

open Dovetail_execution
open Test_helpers
open Dovetail_core
module Plan = Dovetail_plan
module Storage = Dovetail_storage

(* Build a Filter wrapping a Full_scan over the users fixture, evaluate it,
   and return the resulting rows. *)
let evaluate_users_filter predicate =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Fixture.populate_if_empty environment;
  Storage.Engine.with_read_transaction environment (fun transaction ->
      let plan =
        Plan.Physical.Filter
          {
            input = Plan.Physical.Full_scan { table_name = "users" };
            predicate;
          }
      in
      Eval.eval_read environment transaction plan
        (expect_relation (fun relation -> List.of_seq relation.value)))

let test_filter_equality_on_int64_yields_one_row () =
  let rows =
    evaluate_users_filter
      (expression_compare
         ~left:(expression_attribute_reference "id")
         ~operator:Equal
         ~right:(expression_literal (Scalar.Int64 3L)))
  in
  Alcotest.(check row_list_testable)
    "Carol's row"
    [ List.nth expected_users_rows 2 ]
    rows

let test_filter_equality_on_string_yields_one_row () =
  let rows =
    evaluate_users_filter
      (expression_compare
         ~left:(expression_attribute_reference "name")
         ~operator:Equal
         ~right:(expression_literal (Scalar.String "Alice")))
  in
  Alcotest.(check row_list_testable)
    "Alice's row"
    [ List.nth expected_users_rows 0 ]
    rows

let test_filter_equality_on_bool_yields_active_rows () =
  let rows =
    evaluate_users_filter
      (expression_compare
         ~left:(expression_attribute_reference "active")
         ~operator:Equal
         ~right:(expression_literal (Scalar.Bool true)))
  in
  Alcotest.(check int) "three active rows" 3 (List.length rows)

let test_filter_inequality_yields_complement () =
  let rows =
    evaluate_users_filter
      (expression_compare
         ~left:(expression_attribute_reference "id")
         ~operator:Not_equal
         ~right:(expression_literal (Scalar.Int64 3L)))
  in
  Alcotest.(check int) "four rows with id <> 3" 4 (List.length rows)

let test_filter_matches_all_rows () =
  let rows =
    evaluate_users_filter
      (expression_compare
         ~left:(expression_attribute_reference "id")
         ~operator:Not_equal
         ~right:(expression_literal (Scalar.Int64 999L)))
  in
  Alcotest.(check row_list_testable)
    "all five fixture rows" expected_users_rows rows

let test_filter_matches_zero_rows () =
  let rows =
    evaluate_users_filter
      (expression_compare
         ~left:(expression_attribute_reference "id")
         ~operator:Equal
         ~right:(expression_literal (Scalar.Int64 999L)))
  in
  Alcotest.(check row_list_testable) "no rows" [] rows

let test_filter_attribute_equals_attribute_yields_no_rows () =
  let rows =
    evaluate_users_filter
      (expression_compare
         ~left:(expression_attribute_reference "name")
         ~operator:Equal
         ~right:(expression_attribute_reference "email"))
  in
  Alcotest.(check row_list_testable) "no rows where name = email" [] rows

(* [exists(orders | filter orders.user_id = users.id)]: whether the user in
   the enclosing row has any orders. *)
let user_has_orders : Plan.Physical.expression =
  Exists
    (physical_subquery
       (Filter
          {
            input = Full_scan { table_name = "orders" };
            predicate =
              expression_compare
                ~left:
                  (expression_qualified_attribute_reference ~qualifier:"orders"
                     ~name:"user_id")
                ~operator:Equal
                ~right:
                  (expression_qualified_attribute_reference ~qualifier:"users"
                     ~name:"id");
          }))

let test_filter_exists_keeps_rows_whose_subquery_has_rows () =
  let rows = evaluate_users_filter user_has_orders in
  let user index = List.nth expected_users_rows index in
  Alcotest.(check row_list_testable)
    "every user but Dave"
    [ user 0; user 1; user 2; user 4 ]
    rows

let test_filter_not_exists_keeps_rows_whose_subquery_is_empty () =
  let rows = evaluate_users_filter (expression_not user_has_orders) in
  Alcotest.(check row_list_testable)
    "only Dave"
    [ List.nth expected_users_rows 3 ]
    rows

let () =
  Alcotest.run "eval_filter"
    [
      ( "exists",
        [
          Alcotest.test_case "keeps rows whose subquery has rows" `Quick
            test_filter_exists_keeps_rows_whose_subquery_has_rows;
          Alcotest.test_case "not exists keeps rows whose subquery is empty"
            `Quick test_filter_not_exists_keeps_rows_whose_subquery_is_empty;
        ] );
      ( "filter",
        [
          Alcotest.test_case
            "equality on int64 attribute yields the matching row" `Quick
            test_filter_equality_on_int64_yields_one_row;
          Alcotest.test_case
            "equality on string attribute yields the matching row" `Quick
            test_filter_equality_on_string_yields_one_row;
          Alcotest.test_case "equality on bool attribute yields all active rows"
            `Quick test_filter_equality_on_bool_yields_active_rows;
          Alcotest.test_case "inequality yields the complement" `Quick
            test_filter_inequality_yields_complement;
          Alcotest.test_case "predicate that matches every row yields them all"
            `Quick test_filter_matches_all_rows;
          Alcotest.test_case "predicate that matches no row yields empty" `Quick
            test_filter_matches_zero_rows;
          Alcotest.test_case
            "attribute = attribute with no matches yields no rows" `Quick
            test_filter_attribute_equals_attribute_yields_no_rows;
        ] );
    ]
