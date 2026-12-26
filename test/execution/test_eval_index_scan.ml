(** End-to-end tests for [Eval] on [Physical.Index_scan]. *)

open Dovetail_execution
open Test_helpers
open Dovetail_core
module Plan = Dovetail_plan
module Storage = Dovetail_storage

let people_kind : Relation.kind =
  {
    row_kind =
      [
        { name = "name"; kind = String; qualifier = Some "people" };
        { name = "phone"; kind = Optional String; qualifier = Some "people" };
      ];
    refinements = [ Key [ { qualifier = Some "people"; name = "name" } ] ];
  }

let ada : Row.value = [| String "ada"; String "555" |]
let bob : Row.value = [| String "bob"; None |]
let cyd : Row.value = [| String "cyd"; String "123" |]
let dee : Row.value = [| String "dee"; String "555" |]

(* Runs an index scan for the people in [range] of [index], and applies [check]
   to its result and work counts. *)
let with_index_scan index range check =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Storage.Engine.with_write_transaction environment @@ fun transaction ->
  let table =
    Storage.Table.create environment transaction ~table_name:"people"
      (plain_declaration people_kind)
  in
  List.iter
    (fun row ->
      Alcotest.(check bool)
        "inserted" true
        (Storage.Table.insert table transaction row = Ok ()))
    [ ada; bob; cyd; dee ];
  Storage.Table.create_index environment transaction ~table_name:"people"
    ~attribute_name:"phone";
  let work_counts = Work_counts.create () in
  Eval.eval_read ~work_counts environment transaction
    (Index_scan { table_name = "people"; index; range })
    (expect_relation (fun relation -> check relation work_counts))

(* {!with_index_scan} for the people whose phone is [value]. *)
let with_phone_scan value =
  with_index_scan
    { attribute_names = [ "phone" ]; is_for_key = false }
    { equalities = [ ("phone", value) ]; limits = None }

let check_rows value expected =
  with_phone_scan value (fun relation _work_counts ->
      Alcotest.check row_list_testable (Scalar.to_string value) expected
        (List.of_seq relation.value))

let test_gives_the_rows_with_the_value () =
  check_rows (String "555") [ ada; dee ];
  check_rows None [ bob ];
  check_rows (String "999") []

let test_gives_the_kind_of_the_table () =
  with_phone_scan (String "555") (fun relation _work_counts ->
      Alcotest.(check bool) "same kind" true (relation.kind = people_kind))

let test_counts_a_lookup_for_each_row_read () =
  with_phone_scan (String "555") (fun relation work_counts ->
      Alcotest.(check int) "before reading" 0 work_counts.key_lookups;
      ignore (List.of_seq relation.value);
      Alcotest.(check int) "key lookups" 2 work_counts.key_lookups;
      Alcotest.(check int) "rows scanned" 0 work_counts.rows_scanned)

let test_counts_a_row_scanned_if_the_index_holds_the_rows () =
  with_index_scan
    { attribute_names = [ "name" ]; is_for_key = true }
    {
      equalities = [];
      limits =
        Some
          {
            attribute_name = "name";
            lower = Some { value = String "bob"; is_included = false };
            upper = None;
          };
    }
    (fun relation work_counts ->
      Alcotest.check row_list_testable "rows" [ cyd; dee ]
        (List.of_seq relation.value);
      Alcotest.(check int) "key lookups" 0 work_counts.key_lookups;
      Alcotest.(check int) "rows scanned" 2 work_counts.rows_scanned)

let () =
  Alcotest.run "eval_index_scan"
    [
      ( "index_scan",
        [
          Alcotest.test_case "gives the rows with the value" `Quick
            test_gives_the_rows_with_the_value;
          Alcotest.test_case "gives the kind of the table" `Quick
            test_gives_the_kind_of_the_table;
          Alcotest.test_case "counts a lookup for each row read" `Quick
            test_counts_a_lookup_for_each_row_read;
          Alcotest.test_case "counts a row scanned if the index holds the rows"
            `Quick test_counts_a_row_scanned_if_the_index_holds_the_rows;
        ] );
    ]
