(** Tests for [Table]. *)

open Dovetail_core
open Dovetail_storage
open Test_helpers

let kind_testable =
  Alcotest.testable (Fmt.of_to_string (fun _ -> "<kind>")) ( = )

let find_users environment transaction =
  match Table.find environment transaction ~table_name:"users" with
  | Some table -> table
  | None -> Alcotest.fail "expected the fixture's users table"

let test_find_returns_none_for_an_unknown_table () =
  with_fixture_environment @@ fun environment ->
  Engine.with_read_transaction environment (fun transaction ->
      Alcotest.(check bool)
        "no such table" true
        (Option.is_none
           (Table.find environment transaction ~table_name:"never-created")))

let test_kind_is_the_catalog_kind () =
  with_fixture_environment @@ fun environment ->
  Engine.with_read_transaction environment (fun transaction ->
      let table = find_users environment transaction in
      Alcotest.(check (option kind_testable))
        "kind"
        (Some (Table.kind table))
        (Catalog.get environment transaction ~table_name:"users"))

let test_with_rows_yields_rows_in_key_order () =
  with_fixture_environment @@ fun environment ->
  Engine.with_read_transaction environment (fun transaction ->
      let table = find_users environment transaction in
      Table.with_rows table transaction (fun rows ->
          Alcotest.(check row_list_testable)
            "rows" expected_users_rows (List.of_seq rows)))

let test_lookup_returns_the_row_with_that_key () =
  with_fixture_environment @@ fun environment ->
  Engine.with_read_transaction environment (fun transaction ->
      let table = find_users environment transaction in
      Alcotest.(check row_list_testable)
        "row 3"
        [ List.nth expected_users_rows 2 ]
        (Option.to_list (Table.lookup table transaction 3L)))

let test_lookup_returns_none_for_a_missing_key () =
  with_fixture_environment @@ fun environment ->
  Engine.with_read_transaction environment (fun transaction ->
      let table = find_users environment transaction in
      Alcotest.(check row_list_testable)
        "no row 99" []
        (Option.to_list (Table.lookup table transaction 99L)))

let test_find_fails_when_the_rows_are_missing () =
  with_temp_dir @@ fun directory ->
  with_environment directory @@ fun environment ->
  let kind : Relation.kind = { row_kind = []; refinements = [] } in
  Engine.with_write_transaction environment (fun transaction ->
      Catalog.put environment transaction ~table_name:"orphan" kind);
  Engine.with_read_transaction environment (fun transaction ->
      Alcotest.check_raises "catalog entry without rows"
        (Failure
           "Storage.Table.find: catalog has \"orphan\" but no rows sub-database")
        (fun () ->
          ignore (Table.find environment transaction ~table_name:"orphan")))

let () =
  Alcotest.run "table"
    [
      ( "find",
        [
          Alcotest.test_case "returns None for an unknown table" `Quick
            test_find_returns_none_for_an_unknown_table;
          Alcotest.test_case "fails when the rows are missing" `Quick
            test_find_fails_when_the_rows_are_missing;
        ] );
      ( "kind",
        [
          Alcotest.test_case "is the catalog kind" `Quick
            test_kind_is_the_catalog_kind;
        ] );
      ( "with_rows",
        [
          Alcotest.test_case "yields rows in key order" `Quick
            test_with_rows_yields_rows_in_key_order;
        ] );
      ( "lookup",
        [
          Alcotest.test_case "returns the row with that key" `Quick
            test_lookup_returns_the_row_with_that_key;
          Alcotest.test_case "returns None for a missing key" `Quick
            test_lookup_returns_none_for_a_missing_key;
        ] );
    ]
