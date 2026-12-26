(** Tests for [Stored_table_summary]. *)

open Dovetail_execution
open Test_helpers
open Dovetail_core
module Plan = Dovetail_plan
module Storage = Dovetail_storage

(* The summary of the fixture table [table_name], with an index on [users]'
   [active], passed to [check]. *)
let with_summary table_name check =
  with_fixture_environment @@ fun environment ->
  Storage.Engine.with_write_transaction environment @@ fun transaction ->
  Storage.Table.create_index environment transaction ~table_name:"users"
    ~attribute_name:"active";
  let schema = Storage.Table.catalog_schema environment transaction in
  check (Stored_table_summary.find ~schema environment transaction table_name)

let expect_summary = function
  | Some summary -> summary
  | None -> Alcotest.fail "expected a summary"

let test_gives_the_declaration_and_row_count () =
  with_summary "users" @@ fun summary ->
  let summary : Plan.Table_summary.t = expect_summary summary in
  Alcotest.(check (list string))
    "indexed attributes" [ "active" ] summary.declaration.indexed_attributes;
  Alcotest.(check int)
    "row count"
    (List.length expected_users_rows)
    (Lazy.force summary.row_count)

let test_finds_which_index_takes_the_fewest_reads () =
  with_summary "users" @@ fun summary ->
  let summary : Plan.Table_summary.t = expect_summary summary in
  let is_active : Index.t * Attribute_range.t =
    ( index_on "active",
      { equalities = [ ("active", Bool true) ]; limits = None } )
  in
  let has_id : Index.t * Attribute_range.t =
    (key_index [ "id" ], { equalities = [ ("id", Int64 3L) ]; limits = None })
  in
  Alcotest.(check bool)
    "the key's" true
    (summary.find_index_with_fewest_reads ~limit:100 [ is_active; has_id ]
    = Some has_id)

let test_gives_nothing_for_an_unknown_table () =
  with_summary "ghosts" @@ fun summary ->
  Alcotest.(check bool) "no summary" true (Option.is_none summary)

let () =
  Alcotest.run "stored_table_summary"
    [
      ( "find",
        [
          Alcotest.test_case "gives the declaration and row count" `Quick
            test_gives_the_declaration_and_row_count;
          Alcotest.test_case "finds which index takes the fewest reads" `Quick
            test_finds_which_index_takes_the_fewest_reads;
          Alcotest.test_case "gives nothing for an unknown table" `Quick
            test_gives_nothing_for_an_unknown_table;
        ] );
    ]
