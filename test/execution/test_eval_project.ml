(** End-to-end tests for [Eval] on [Physical.Project]. Includes the two
    project/filter combinations, since they exercise projection's interaction
    with filter resolution.

    Attribute-resolution and duplicate-attribute validation live in
    [Plan.Typecheck]; these tests exercise the happy-path closure behaviour
    against fixture rows. *)

open Dovetail_execution
open Test_helpers
open Dovetail_core
module Plan = Dovetail_plan
module Storage = Dovetail_storage

(* Build a Project wrapping [input_plan] over the users fixture, evaluate
   it, and return the resulting rows. [attribute_names] is a list of bare
   names, wrapped into unqualified {!Row.attribute_reference}s -- the test
   bodies don't need qualifiers here. *)
let evaluate_users_project ~input_plan attribute_names =
  let items =
    Plan.Projection.of_references
      (List.map
         (fun name : Row.attribute_reference -> { qualifier = None; name })
         attribute_names)
  in
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Fixture.populate_if_empty environment;
  Storage.Engine.with_read_transaction environment (fun transaction ->
      let plan = Plan.Physical.Project { input = input_plan; items } in
      Eval.eval_read environment transaction plan
        (expect_relation (fun relation -> List.of_seq relation.value)))

let users_full_scan = Plan.Physical.Full_scan { table_name = "users" }

let test_project_single_attribute () =
  let rows = evaluate_users_project ~input_plan:users_full_scan [ "name" ] in
  let expected =
    [
      [| Scalar.String "Alice" |];
      [| Scalar.String "Bob" |];
      [| Scalar.String "Carol" |];
      [| Scalar.String "Dave" |];
      [| Scalar.String "Eve" |];
    ]
  in
  Alcotest.(check row_list_testable) "five single-attribute rows" expected rows

let test_project_multi_attribute () =
  let rows =
    evaluate_users_project ~input_plan:users_full_scan [ "name"; "email" ]
  in
  let expected =
    [
      [| Scalar.String "Alice"; Scalar.String "alice@example.com" |];
      [| Scalar.String "Bob"; Scalar.String "bob@example.com" |];
      [| Scalar.String "Carol"; Scalar.String "carol@example.com" |];
      [| Scalar.String "Dave"; Scalar.String "dave@example.com" |];
      [| Scalar.String "Eve"; Scalar.String "eve@example.com" |];
    ]
  in
  Alcotest.(check row_list_testable) "five two-attribute rows" expected rows

let test_project_reorders_attributes () =
  let rows =
    evaluate_users_project ~input_plan:users_full_scan [ "email"; "id" ]
  in
  let expected =
    [
      [| Scalar.String "alice@example.com"; Scalar.Int64 1L |];
      [| Scalar.String "bob@example.com"; Scalar.Int64 2L |];
      [| Scalar.String "carol@example.com"; Scalar.Int64 3L |];
      [| Scalar.String "dave@example.com"; Scalar.Int64 4L |];
      [| Scalar.String "eve@example.com"; Scalar.Int64 5L |];
    ]
  in
  Alcotest.(check row_list_testable) "rows in requested order" expected rows

let test_project_then_filter () =
  (* Build Filter(Project(scan, [name; active]), active = true) by hand.
     Tests that a Filter can read attributes from a projected row kind. *)
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Fixture.populate_if_empty environment;
  Storage.Engine.with_read_transaction environment (fun transaction ->
      let plan =
        Plan.Physical.Filter
          {
            input =
              Plan.Physical.Project
                {
                  input = users_full_scan;
                  items =
                    Plan.Projection.of_references
                      [
                        { qualifier = None; name = "name" };
                        { qualifier = None; name = "active" };
                      ];
                };
            predicate =
              expression_compare
                ~left:(expression_attribute_reference "active")
                ~operator:Equal
                ~right:(expression_literal (Scalar.Bool true));
          }
      in
      Eval.eval_read environment transaction plan
        (expect_relation (fun relation ->
             let rows = List.of_seq relation.value in
             let expected =
               [
                 [| Scalar.String "Alice"; Scalar.Bool true |];
                 [| Scalar.String "Carol"; Scalar.Bool true |];
                 [| Scalar.String "Dave"; Scalar.Bool true |];
               ]
             in
             Alcotest.(check row_list_testable)
               "three active projected rows" expected rows)))

let test_filter_then_project () =
  let filter_active_true =
    Plan.Physical.Filter
      {
        input = users_full_scan;
        predicate =
          expression_compare
            ~left:(expression_attribute_reference "active")
            ~operator:Equal
            ~right:(expression_literal (Scalar.Bool true));
      }
  in
  let rows = evaluate_users_project ~input_plan:filter_active_true [ "name" ] in
  let expected =
    [
      [| Scalar.String "Alice" |];
      [| Scalar.String "Carol" |];
      [| Scalar.String "Dave" |];
    ]
  in
  Alcotest.(check row_list_testable) "three active names" expected rows

let () =
  Alcotest.run "eval_project"
    [
      ( "project",
        [
          Alcotest.test_case "single attribute projection yields that attribute"
            `Quick test_project_single_attribute;
          Alcotest.test_case
            "multi-attribute projection yields attributes in order" `Quick
            test_project_multi_attribute;
          Alcotest.test_case "projection reorders attributes" `Quick
            test_project_reorders_attributes;
          Alcotest.test_case
            "project then filter applies the filter to projected rows" `Quick
            test_project_then_filter;
          Alcotest.test_case
            "filter then project narrows the survivors to the named attributes"
            `Quick test_filter_then_project;
        ] );
    ]
