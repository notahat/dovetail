(** End-to-end tests for [Eval] on [Physical.Full_scan]. *)

open Dovetail_execution
open Test_helpers
open Dovetail_core
module Plan = Dovetail_plan
module Storage = Dovetail_storage

let test_full_scan_yields_fixture_rows () =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Fixture.populate_if_empty environment;
  Storage.Engine.with_read_transaction environment (fun transaction ->
      Eval.eval_read environment transaction
        (Plan.Physical.Full_scan { table_name = "users" })
        (expect_relation (fun relation ->
             Alcotest.(check (list string))
               "kind key" [ "users.id" ]
               (List.map Row.attribute_reference_to_string
                  (Relation.key_references relation.kind));
             let rows = List.of_seq relation.value in
             Alcotest.(check row_list_testable)
               "five rows in key order" expected_users_rows rows)))

let () =
  Alcotest.run "eval_full_scan"
    [
      ( "full scan",
        [
          Alcotest.test_case "yields the five fixture rows in key order" `Quick
            test_full_scan_yields_fixture_rows;
        ] );
    ]
