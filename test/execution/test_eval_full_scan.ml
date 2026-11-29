(** End-to-end tests for [Eval] on [Physical.FullScan]. *)

open Dovetail_execution
open Test_helpers
open Dovetail_core
module Plan = Dovetail_plan
module Storage = Dovetail_storage

let test_full_scan_yields_fixture_rows () =
  with_temp_directory @@ fun dir ->
  with_environment dir @@ fun environment ->
  Fixture.populate_if_empty environment;
  Storage.Engine.with_read_transaction environment (fun transaction ->
      Eval.eval_read environment transaction
        (Plan.Physical.FullScan { table = "users" })
        (expect_relation (fun relation ->
             let primary_keys =
               List.map
                 (function Relation.Primary_key keys -> keys)
                 relation.kind.refinements
             in
             Alcotest.(check (list (list string)))
               "kind primary key" [ [ "id" ] ] primary_keys;
             let rows = List.of_seq relation.value in
             Alcotest.(check row_list_testable)
               "five rows in primary-key order" expected_users_rows rows)))

let () =
  Alcotest.run "eval_full_scan"
    [
      ( "full scan",
        [
          Alcotest.test_case "yields the five fixture rows in primary-key order"
            `Quick test_full_scan_yields_fixture_rows;
        ] );
    ]
