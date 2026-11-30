(** Tests for [Simplify]. *)

open Dovetail_plan
open Test_helpers
open Dovetail_core

let logical_testable : Logical.t Alcotest.testable =
  Alcotest.testable Logical.format ( = )

let check_simplifies label ~from ~expected =
  Alcotest.check logical_testable label expected (Simplify.simplify from)

let users : Logical.t = Scan { table = "users" }
let restrict predicate input : Logical.t = Restrict { input; predicate }

(* Two restricts in a row, as in [users | restrict active | restrict admin],
   and the one restrict they merge into. *)
let unmerged =
  users
  |> restrict (expression_column "active")
  |> restrict (expression_column "admin")

let merged =
  users
  |> restrict
       (expression_and
          ~left:(expression_column "active")
          ~right:(expression_column "admin"))

let test_merges_two_restricts_with_the_earlier_predicate_first () =
  check_simplifies "one restrict" ~from:unmerged ~expected:merged

let test_merges_three_restricts_in_order () =
  check_simplifies "one restrict"
    ~from:(unmerged |> restrict (expression_column "verified"))
    ~expected:
      (users
      |> restrict
           (expression_and
              ~left:
                (expression_and
                   ~left:(expression_column "active")
                   ~right:(expression_column "admin"))
              ~right:(expression_column "verified")))

let test_merges_restricts_over_a_cross_product () =
  let product : Logical.t =
    CrossProduct { left = users; right = Scan { table = "orders" } }
  in
  check_simplifies "one restrict"
    ~from:
      (product
      |> restrict (expression_column "active")
      |> restrict (expression_column "admin"))
    ~expected:
      (product
      |> restrict
           (expression_and
              ~left:(expression_column "active")
              ~right:(expression_column "admin")))

let test_does_not_merge_restricts_with_an_operator_between_them () =
  let plan =
    Logical.Requalify
      {
        input = users |> restrict (expression_column "active");
        qualifier = "u";
      }
    |> restrict (expression_column "admin")
  in
  check_simplifies "unchanged" ~from:plan ~expected:plan

let test_leaves_a_plan_with_nothing_to_merge_unchanged () =
  check_simplifies "unchanged" ~from:merged ~expected:merged

(* Check that [Simplify] merges the restricts in the plan [wrap] is given,
   wherever [wrap] puts it. *)
let check_simplifies_inside label wrap =
  check_simplifies label ~from:(wrap unmerged) ~expected:(wrap merged)

let test_simplifies_operator_inputs () =
  check_simplifies_inside "project" (fun input ->
      Project
        {
          input;
          columns = Projection.of_references [ row_column_reference "id" ];
        });
  check_simplifies_inside "as" (fun input ->
      Requalify { input; qualifier = "u" });
  check_simplifies_inside "left of cross" (fun left ->
      CrossProduct { left; right = Scan { table = "orders" } });
  check_simplifies_inside "right of cross" (fun right ->
      CrossProduct { left = Scan { table = "orders" }; right });
  check_simplifies_inside "type" (fun input -> Type_op { input })

let test_simplifies_the_sources_of_writes () =
  check_simplifies_inside "insert" (fun source ->
      Insert { table = "archive"; source });
  check_simplifies_inside "create" (fun source ->
      Create_table { table_name = "archive"; source })

let test_simplifies_subqueries_in_a_restrict () =
  let orders : Logical.t = Scan { table = "orders" } in
  check_simplifies_inside "exists" (fun subquery ->
      orders |> restrict (Exists subquery));
  check_simplifies_inside "in" (fun subquery ->
      orders |> restrict (In { value = expression_column "user_id"; subquery }));
  check_simplifies_inside "only" (fun subquery ->
      orders
      |> restrict
           (expression_compare
              ~left:(expression_column "user_id")
              ~operator:Equal ~right:(Only subquery)))

let test_simplifies_subqueries_in_merged_restricts () =
  let orders : Logical.t = Scan { table = "orders" } in
  check_simplifies "both subqueries and the restricts holding them"
    ~from:(orders |> restrict (Exists unmerged) |> restrict (Exists unmerged))
    ~expected:
      (orders
      |> restrict (expression_and ~left:(Exists merged) ~right:(Exists merged))
      )

let test_simplifies_subqueries_in_a_whole_query_expression () =
  check_simplifies_inside "query" (fun subquery -> Expression (Exists subquery))

let () =
  Alcotest.run "simplify"
    [
      ( "merging restricts",
        [
          Alcotest.test_case
            "merges two restricts with the earlier predicate first" `Quick
            test_merges_two_restricts_with_the_earlier_predicate_first;
          Alcotest.test_case "merges three restricts in order" `Quick
            test_merges_three_restricts_in_order;
          Alcotest.test_case "merges restricts over a cross product" `Quick
            test_merges_restricts_over_a_cross_product;
          Alcotest.test_case
            "does not merge restricts with an operator between them" `Quick
            test_does_not_merge_restricts_with_an_operator_between_them;
          Alcotest.test_case "leaves a plan with nothing to merge unchanged"
            `Quick test_leaves_a_plan_with_nothing_to_merge_unchanged;
        ] );
      ( "whole plan",
        [
          Alcotest.test_case "simplifies operator inputs" `Quick
            test_simplifies_operator_inputs;
          Alcotest.test_case "simplifies the sources of insert and create"
            `Quick test_simplifies_the_sources_of_writes;
          Alcotest.test_case "simplifies subqueries in a restrict" `Quick
            test_simplifies_subqueries_in_a_restrict;
          Alcotest.test_case "simplifies subqueries in merged restricts" `Quick
            test_simplifies_subqueries_in_merged_restricts;
          Alcotest.test_case
            "simplifies subqueries in a query that is an expression" `Quick
            test_simplifies_subqueries_in_a_whole_query_expression;
        ] );
    ]
