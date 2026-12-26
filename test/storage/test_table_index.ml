(** Tests for the indexes that [Table] keeps. *)

open Dovetail_storage
open Test_helpers
open Dovetail_core

(* People with a phone number, which may be missing. *)
let people_kind : Relation.kind =
  {
    row_kind =
      [
        { name = "name"; kind = String; qualifier = Some "people" };
        { name = "phone"; kind = Optional String; qualifier = Some "people" };
        { name = "age"; kind = Int64; qualifier = Some "people" };
      ];
    refinements = [ Key [ { qualifier = Some "people"; name = "name" } ] ];
  }

let person name phone age : Row.value = [| String name; phone; Int64 age |]
let ada = person "ada" (String "555") 36L
let bob = person "bob" None 36L
let cyd = person "cyd" (String "") 20L
let dee = person "dee" (String "555") 41L

let with_write_transaction body =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Engine.with_write_transaction environment (body environment)

let find_people environment transaction =
  Option.get (Table.find environment transaction ~table_name:"people")

let create_people environment transaction =
  ignore
    (Table.create environment transaction ~table_name:"people"
       (plain_declaration people_kind))

let insert environment transaction rows =
  let table = find_people environment transaction in
  List.iter
    (fun row ->
      Alcotest.(check bool)
        "inserted" true
        (Table.insert table transaction row = Ok ()))
    rows

let create_index environment transaction attribute_name =
  Table.create_index environment transaction ~table_name:"people"
    ~attribute_name

(* The rows found through the index on [attribute_name] by looking for [value],
   passed to [continue]. *)
let with_found_rows environment transaction attribute_name value continue =
  Table.with_rows_in_range
    (find_people environment transaction)
    transaction
    { attribute_names = [ attribute_name ]; is_for_key = false }
    { equalities = [ (attribute_name, value) ]; limits = None }
    continue

let check_found environment transaction attribute_name value expected =
  Alcotest.check row_list_testable
    (Printf.sprintf "rows whose %s is %s" attribute_name
       (Scalar.to_string value))
    expected
    (with_found_rows environment transaction attribute_name value List.of_seq)

let test_finds_rows_stored_before_the_index () =
  with_write_transaction @@ fun environment transaction ->
  create_people environment transaction;
  insert environment transaction [ dee; bob; ada; cyd ];
  create_index environment transaction "phone";
  check_found environment transaction "phone" (String "555") [ ada; dee ];
  check_found environment transaction "phone" (String "") [ cyd ];
  check_found environment transaction "phone" None [ bob ];
  check_found environment transaction "phone" (String "123") []

let test_finds_rows_inserted_after_the_index () =
  with_write_transaction @@ fun environment transaction ->
  create_people environment transaction;
  insert environment transaction [ dee ];
  create_index environment transaction "phone";
  insert environment transaction [ bob; ada; cyd ];
  check_found environment transaction "phone" (String "555") [ ada; dee ];
  check_found environment transaction "phone" None [ bob ]

let test_keeps_several_indexes () =
  with_write_transaction @@ fun environment transaction ->
  create_people environment transaction;
  create_index environment transaction "phone";
  create_index environment transaction "age";
  create_index environment transaction "name";
  insert environment transaction [ ada; bob; cyd; dee ];
  check_found environment transaction "phone" (String "555") [ ada; dee ];
  check_found environment transaction "age" (Int64 36L) [ ada; bob ];
  check_found environment transaction "name" (String "cyd") [ cyd ]

let test_finds_long_values_and_keys () =
  let long_text = String.make 5_000 'a' in
  let long_name = String.make 508 'n' in
  let rows =
    [
      person (long_name ^ "1") (String (long_text ^ "1")) 1L;
      person (long_name ^ "2") (String (long_text ^ "2")) 1L;
      person (long_name ^ "3") (String (long_text ^ "1")) 1L;
    ]
  in
  with_write_transaction @@ fun environment transaction ->
  create_people environment transaction;
  create_index environment transaction "phone";
  insert environment transaction rows;
  check_found environment transaction "phone"
    (String (long_text ^ "2"))
    [ List.nth rows 1 ];
  Alcotest.check row_list_testable "both rows, in any order"
    [ List.nth rows 0; List.nth rows 2 ]
    (with_found_rows environment transaction "phone"
       (String (long_text ^ "1"))
       (fun found -> List.sort compare (List.of_seq found)))

let test_leaves_out_a_row_that_was_refused () =
  with_write_transaction @@ fun environment transaction ->
  create_people environment transaction;
  create_index environment transaction "age";
  insert environment transaction [ ada ];
  Alcotest.(check bool)
    "refused" true
    (Table.insert
       (find_people environment transaction)
       transaction (person "ada" None 99L)
    = Error `Duplicate_key);
  check_found environment transaction "age" (Int64 99L) []

let test_records_the_index_in_the_declaration () =
  with_write_transaction @@ fun environment transaction ->
  create_people environment transaction;
  create_index environment transaction "phone";
  create_index environment transaction "age";
  Alcotest.(check (list string))
    "indexed attributes" [ "phone"; "age" ]
    (Table.declaration (find_people environment transaction)).indexed_attributes

let test_dropping_a_table_drops_its_indexes () =
  with_write_transaction @@ fun environment transaction ->
  create_people environment transaction;
  insert environment transaction [ ada ];
  create_index environment transaction "phone";
  Table.drop environment transaction ~table_name:"people";
  create_people environment transaction;
  Alcotest.(check (list string))
    "no indexes" []
    (Table.declaration (find_people environment transaction)).indexed_attributes;
  create_index environment transaction "phone";
  insert environment transaction [ dee ];
  check_found environment transaction "phone" (String "555") [ dee ]

let test_rejects_an_index_it_cannot_make () =
  with_write_transaction @@ fun environment transaction ->
  let check_rejected message ~table_name ~attribute_name =
    Alcotest.check_raises message (Invalid_argument message) (fun () ->
        Table.create_index environment transaction ~table_name ~attribute_name)
  in
  create_people environment transaction;
  create_index environment transaction "phone";
  check_rejected "Table.create_index: unknown table \"ghosts\""
    ~table_name:"ghosts" ~attribute_name:"phone";
  check_rejected "Table.create_index: unknown attribute \"fax\""
    ~table_name:"people" ~attribute_name:"fax";
  check_rejected "Table.create_index: \"phone\" already has an index"
    ~table_name:"people" ~attribute_name:"phone"

let test_rejects_a_search_with_no_index () =
  with_write_transaction @@ fun environment transaction ->
  create_people environment transaction;
  Alcotest.check_raises "no index"
    (Invalid_argument
       "Table.with_rows_in_range: the index on phone doesn't exist") (fun () ->
      check_found environment transaction "phone" None [])

let test_rejects_a_search_for_limits () =
  with_write_transaction @@ fun environment transaction ->
  create_people environment transaction;
  create_index environment transaction "age";
  Alcotest.check_raises "limits"
    (Invalid_argument
       "Table.with_rows_in_range: the index on age can only find one value")
    (fun () ->
      Table.with_rows_in_range
        (find_people environment transaction)
        transaction
        { attribute_names = [ "age" ]; is_for_key = false }
        {
          equalities = [];
          limits =
            Some
              {
                attribute_name = "age";
                lower = Some { value = Int64 30L; is_included = true };
                upper = None;
              };
        }
        ignore)

let () =
  Alcotest.run "table_index"
    [
      ( "with_rows_in_range",
        [
          Alcotest.test_case "finds rows stored before the index" `Quick
            test_finds_rows_stored_before_the_index;
          Alcotest.test_case "finds rows inserted after the index" `Quick
            test_finds_rows_inserted_after_the_index;
          Alcotest.test_case "finds long values and keys" `Quick
            test_finds_long_values_and_keys;
          Alcotest.test_case "leaves out a row that was refused" `Quick
            test_leaves_out_a_row_that_was_refused;
          Alcotest.test_case "rejects a search with no index" `Quick
            test_rejects_a_search_with_no_index;
          Alcotest.test_case "rejects a search for limits" `Quick
            test_rejects_a_search_for_limits;
        ] );
      ( "create_index",
        [
          Alcotest.test_case "keeps several indexes" `Quick
            test_keeps_several_indexes;
          Alcotest.test_case "records the index in the declaration" `Quick
            test_records_the_index_in_the_declaration;
          Alcotest.test_case "rejects an index it cannot make" `Quick
            test_rejects_an_index_it_cannot_make;
        ] );
      ( "drop",
        [
          Alcotest.test_case "drops the table's indexes" `Quick
            test_dropping_a_table_drops_its_indexes;
        ] );
    ]
