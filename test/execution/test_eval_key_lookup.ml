(** End-to-end tests for [Eval] on [Physical.Key_lookup]. *)

open Dovetail_execution
open Test_helpers
open Dovetail_core
module Plan = Dovetail_plan
module Storage = Dovetail_storage

(* Build a [Key_lookup] over [table] with [key], evaluate it against the
   populated fixture, and return the resulting rows. *)
let evaluate_key_lookup ~table_name ~key =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Fixture.populate_if_empty environment;
  Storage.Engine.with_read_transaction environment (fun transaction ->
      let plan =
        Plan.Physical.Key_lookup { table_name; key = [ ("id", Int64 key) ] }
      in
      Eval.eval_read environment transaction plan
        (expect_relation (fun relation ->
             (relation.kind, List.of_seq relation.value))))

let test_key_lookup_returns_the_matching_row () =
  let _kind, rows = evaluate_key_lookup ~table_name:"users" ~key:1L in
  Alcotest.(check row_list_testable)
    "Alice's row by key"
    [ List.nth expected_users_rows 0 ]
    rows

let test_key_lookup_returns_a_different_row_for_a_different_key () =
  (* A second key, to confirm the helper isn't accidentally hard-coding the
     first fixture row. *)
  let _kind, rows = evaluate_key_lookup ~table_name:"users" ~key:3L in
  Alcotest.(check row_list_testable)
    "Carol's row by key"
    [ List.nth expected_users_rows 2 ]
    rows

let test_key_lookup_returns_no_rows_for_a_missing_key () =
  let _kind, rows = evaluate_key_lookup ~table_name:"users" ~key:99L in
  Alcotest.(check row_list_testable) "no rows for missing key" [] rows

let test_key_lookup_preserves_table_kind () =
  (* The resulting relation should carry the table's full kind, including
     its key refinement, so downstream operators see the same shape
     they would from a [Full_scan]. *)
  let kind, _rows = evaluate_key_lookup ~table_name:"users" ~key:1L in
  Alcotest.(check (list string))
    "key carried through" [ "users.id" ]
    (List.map Row.attribute_reference_to_string (Relation.key_references kind));
  let attribute_names =
    List.map (fun (attribute : Row.attribute) -> attribute.name) kind.row_kind
  in
  Alcotest.(check (list string))
    "attributes in declaration order"
    [ "id"; "name"; "email"; "active" ]
    attribute_names

let () =
  Alcotest.run "eval_key_lookup"
    [
      ( "key lookup",
        [
          Alcotest.test_case "returns the matching row by key" `Quick
            test_key_lookup_returns_the_matching_row;
          Alcotest.test_case "returns a different row for a different key"
            `Quick test_key_lookup_returns_a_different_row_for_a_different_key;
          Alcotest.test_case "returns no rows when the key is not present"
            `Quick test_key_lookup_returns_no_rows_for_a_missing_key;
          Alcotest.test_case "preserves the table's kind and key" `Quick
            test_key_lookup_preserves_table_kind;
        ] );
    ]
