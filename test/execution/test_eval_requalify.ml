(** End-to-end tests for [Eval] on [Physical.Requalify].

    Requalify is a row-shape rewriter that replaces the qualifier of every
    attribute of its input's row kind. The tests cover the two input shapes
    ([`Bag] relation and bare row). A collision is rejected by typecheck, so it
    never reaches the evaluator. *)

open Dovetail_execution
open Test_helpers
module Plan = Dovetail_plan
module Storage = Dovetail_storage
open Dovetail_core

let expect_row_value callback : [ `Set | `Bag ] Term.t -> 'a = function
  | Term.Row_value row -> callback row
  | Term.Scalar_value _ | Term.Scalar_kind _ | Term.Row_kind _
  | Term.Relation_value _ | Term.Relation_kind _ ->
      Alcotest.fail "expected a row value but got a different term arm"

let with_environment_and_transaction body =
  with_temp_directory @@ fun dir ->
  with_environment dir @@ fun environment ->
  Storage.Engine.with_read_transaction environment (fun transaction ->
      body environment transaction)

let test_requalify_sets_the_qualifier_of_a_relation () =
  with_fixture_environment @@ fun environment ->
  Storage.Engine.with_read_transaction environment (fun transaction ->
      let plan : Plan.Physical.t =
        Requalify
          { input = Full_scan { table_name = "users" }; qualifier = "people" }
      in
      Eval.eval_read environment transaction plan
        (expect_relation (fun relation ->
             Alcotest.(check (list (option string)))
               "every attribute is qualified people"
               (List.map (fun _ -> Some "people") relation.kind.row_kind)
               (List.map
                  (fun (attribute : Row.attribute) -> attribute.qualifier)
                  relation.kind.row_kind);
             Alcotest.(check (list string))
               "key kept, qualified people" [ "people.id" ]
               (List.map Row.attribute_reference_to_string
                  (Relation.key_references relation.kind));
             Alcotest.(check row_list_testable)
               "row values are unchanged" expected_users_rows
               (List.of_seq relation.value))))

let test_requalify_sets_the_qualifier_of_a_row () =
  with_environment_and_transaction @@ fun environment transaction ->
  let plan : Plan.Physical.t =
    Requalify
      {
        input =
          Row_literal
            {
              attribute_values =
                [
                  ( qualified_row_attribute_reference ~qualifier:"users"
                      ~name:"id",
                    Scalar.Int64 1L );
                  (row_attribute_reference "name", Scalar.String "alice");
                ];
            };
        qualifier = "people";
      }
  in
  let expected : Row.t =
    {
      kind =
        [
          { name = "id"; kind = Int64; qualifier = Some "people" };
          { name = "name"; kind = String; qualifier = Some "people" };
        ];
      value = [| Scalar.Int64 1L; Scalar.String "alice" |];
    }
  in
  Eval.eval_read environment transaction plan
    (expect_row_value (fun row ->
         Alcotest.(check row_testable)
           "the same row with every attribute qualified people" expected row))

let () =
  Alcotest.run "eval_requalify"
    [
      ( "requalify",
        [
          Alcotest.test_case "sets the qualifier of a relation" `Quick
            test_requalify_sets_the_qualifier_of_a_relation;
          Alcotest.test_case "sets the qualifier of a row" `Quick
            test_requalify_sets_the_qualifier_of_a_row;
        ] );
    ]
