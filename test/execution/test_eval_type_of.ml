(** End-to-end tests for [Eval] on [Physical.Type_of].

    [Type_of] is the only operator whose evaluation result is a
    [Term.Relation_kind] rather than a [Term.Relation_value]. The tests here
    exercise the kind-arm path: a [Type_of] over the [users] fixture yields the
    relation kind that [Storage.Table] records for [users], without opening any
    cursors. *)

open Dovetail_execution
open Test_helpers
open Dovetail_core
module Plan = Dovetail_plan
module Storage = Dovetail_storage

(** [expect_relation_kind callback term] applies [callback] to the kind inside
    [term], failing the running test with [Alcotest.fail] if [term] is the
    relation-value arm instead. *)
let expect_relation_kind callback : [ `Set | `Bag ] Term.t -> 'a = function
  | Term.Relation_kind kind -> callback kind
  | Term.Relation_value _ | Term.Scalar_value _ | Term.Scalar_kind _
  | Term.Row_value _ | Term.Row_kind _ ->
      Alcotest.fail "expected a relation kind but got a different term arm"

let test_type_of_over_full_scan_yields_users_catalog_kind () =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Fixture.populate_if_empty environment;
  Storage.Engine.with_read_transaction environment (fun transaction ->
      let expected_kind =
        match
          Storage.Table.find environment transaction ~table_name:"users"
        with
        | Some table -> Storage.Table.kind table
        | None -> Alcotest.fail "fixture did not populate the users catalog"
      in
      let plan : Plan.Physical.t =
        Type_of { input = Full_scan { table_name = "users" } }
      in
      Eval.eval_read environment transaction plan
        (expect_relation_kind (fun kind ->
             Alcotest.(check relation_kind_testable)
               "Type_of over Full_scan yields the users catalog kind"
               expected_kind kind)))

let test_type_of_over_missing_table_raises () =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Fixture.populate_if_empty environment;
  Storage.Engine.with_read_transaction environment (fun transaction ->
      let plan : Plan.Physical.t =
        Type_of { input = Full_scan { table_name = "ghost" } }
      in
      Alcotest.check_raises "missing table inside Type_of"
        (Invalid_argument "Physical.relation_kind_of: unknown table \"ghost\"")
        (fun () ->
          Eval.eval_read environment transaction plan (fun _term -> ())))

(* Dispatch on the [Term.Row_kind] arm or fail with a description of the
   wrong arm. *)
let expect_row_kind callback : [ `Set | `Bag ] Term.t -> 'a = function
  | Term.Row_kind kind -> callback kind
  | Term.Row_value _ | Term.Relation_value _ | Term.Relation_kind _
  | Term.Scalar_value _ | Term.Scalar_kind _ ->
      Alcotest.fail "expected a row kind but got a different term arm"

let test_type_of_over_requalified_row_yields_requalified_row_kind () =
  with_fixture_environment @@ fun environment ->
  Storage.Engine.with_read_transaction environment (fun transaction ->
      let plan : Plan.Physical.t =
        Type_of
          {
            input =
              Requalify
                {
                  input =
                    Row_literal
                      {
                        attribute_values =
                          [
                            ( { qualifier = Some "orders"; name = "id" },
                              Scalar.Int64 1L );
                          ];
                      };
                  qualifier = "o";
                };
          }
      in
      let expected_kind : Row.kind =
        [ { name = "id"; kind = Scalar.Int64; qualifier = Some "o" } ]
      in
      Eval.eval_read environment transaction plan
        (expect_row_kind (fun kind ->
             Alcotest.(check row_kind_testable)
               "the row kind with the new qualifier" expected_kind kind)))

let () =
  Alcotest.run "eval_type_of"
    [
      ( "type op",
        [
          Alcotest.test_case
            "yields the input's relation kind without opening cursors" `Quick
            test_type_of_over_full_scan_yields_users_catalog_kind;
          Alcotest.test_case "raises when the input references an unknown table"
            `Quick test_type_of_over_missing_table_raises;
          Alcotest.test_case
            "over a requalified row literal yields the requalified row kind"
            `Quick test_type_of_over_requalified_row_yields_requalified_row_kind;
        ] );
    ]
