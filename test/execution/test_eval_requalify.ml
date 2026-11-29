(** End-to-end tests for [Eval] on [Physical.Requalify].

    Requalify is a row-shape rewriter that replaces the qualifier of every field
    of its input's row kind; with no qualifier it strips them. The tests cover
    the two input shapes ([`Bag] relation and bare row), setting a qualifier,
    and the no-op when the input already has no qualifiers. A collision is
    rejected by typecheck, so it never reaches the evaluator. *)

open Dovetail_execution
open Test_helpers
module Plan = Dovetail_plan
module Storage = Dovetail_storage
module Scalar = Dovetail_core.Scalar
module Row = Dovetail_core.Row
module Relation = Dovetail_core.Relation

let expect_row_value callback : [ `Set | `Bag ] Term.t -> 'a = function
  | Term.Row_value row -> callback row
  | Term.Scalar_value _ | Term.Scalar_kind _ | Term.Row_kind _
  | Term.Relation_value _ | Term.Relation_kind _ | Term.Catalog_value _
  | Term.Catalog_kind _ ->
      Alcotest.fail "expected a row value but got a different term arm"

let row_testable : Row.t Alcotest.testable = Alcotest.testable Row.format ( = )

let with_environment_and_transaction body =
  with_temp_dir @@ fun dir ->
  with_environment dir @@ fun environment ->
  Storage.Engine.with_read_transaction environment (fun transaction ->
      body environment transaction)

let test_unqualify_strips_qualifiers_from_relation () =
  with_fixture_environment @@ fun environment ->
  Storage.Engine.with_read_transaction environment (fun transaction ->
      let plan : Plan.Physical.t =
        Requalify { input = FullScan { table = "users" }; qualifier = None }
      in
      Eval.eval environment transaction plan
        (expect_relation (fun relation ->
             let qualifiers =
               List.map
                 (fun (field : Row.field) -> field.qualifier)
                 relation.kind.row_kind
             in
             Alcotest.(check (list (option string)))
               "every field of the result kind has qualifier = None"
               (List.map (fun _ -> None) relation.kind.row_kind)
               qualifiers;
             Alcotest.(check row_list_testable)
               "row values are unchanged" expected_users_rows
               (List.of_seq relation.value))))

let test_unqualify_is_identity_on_already_unqualified_relation () =
  with_fixture_environment @@ fun environment ->
  Storage.Engine.with_read_transaction environment (fun transaction ->
      let inner = Plan.Physical.FullScan { table = "users" } in
      let plan : Plan.Physical.t =
        Requalify { input = inner; qualifier = None }
      in
      Eval.eval environment transaction inner
        (expect_relation (fun before ->
             Eval.eval environment transaction plan
               (expect_relation (fun after ->
                    Alcotest.(check row_list_testable)
                      "unqualify on an already-unqualified relation is a no-op"
                      (List.of_seq before.value) (List.of_seq after.value))))))

let test_requalify_sets_the_qualifier_of_a_relation () =
  with_fixture_environment @@ fun environment ->
  Storage.Engine.with_read_transaction environment (fun transaction ->
      let plan : Plan.Physical.t =
        Requalify
          { input = FullScan { table = "users" }; qualifier = Some "people" }
      in
      Eval.eval environment transaction plan
        (expect_relation (fun relation ->
             Alcotest.(check (list (option string)))
               "every field is qualified people"
               (List.map (fun _ -> Some "people") relation.kind.row_kind)
               (List.map
                  (fun (field : Row.field) -> field.qualifier)
                  relation.kind.row_kind);
             Alcotest.(check (list string))
               "key kept" [ "id" ]
               (Relation.primary_key_names relation.kind);
             Alcotest.(check row_list_testable)
               "row values are unchanged" expected_users_rows
               (List.of_seq relation.value))))

let test_unqualify_strips_qualifiers_from_row () =
  with_environment_and_transaction @@ fun environment transaction ->
  let plan : Plan.Physical.t =
    Requalify
      {
        input =
          Row_literal
            {
              fields =
                [
                  ( qualified_row_column_reference ~qualifier:"users" ~name:"id",
                    Scalar.Int64 1L );
                  ( qualified_row_column_reference ~qualifier:"users"
                      ~name:"name",
                    Scalar.String "alice" );
                ];
            };
        qualifier = None;
      }
  in
  let expected : Row.t =
    {
      kind =
        [
          { name = "id"; kind = Int64; qualifier = None };
          { name = "name"; kind = String; qualifier = None };
        ];
      value = [| Scalar.Int64 1L; Scalar.String "alice" |];
    }
  in
  Eval.eval environment transaction plan
    (expect_row_value (fun row ->
         Alcotest.(check row_testable)
           "row literal becomes the same row with bare names" expected row))

let () =
  Alcotest.run "eval_requalify"
    [
      ( "no qualifier",
        [
          Alcotest.test_case
            "strips qualifiers from every field of a relation input" `Quick
            test_unqualify_strips_qualifiers_from_relation;
          Alcotest.test_case
            "is the identity on a relation that already has no qualifiers"
            `Quick test_unqualify_is_identity_on_already_unqualified_relation;
          Alcotest.test_case "sets the qualifier of a relation" `Quick
            test_requalify_sets_the_qualifier_of_a_relation;
          Alcotest.test_case "strips qualifiers from a row literal input" `Quick
            test_unqualify_strips_qualifiers_from_row;
        ] );
    ]
