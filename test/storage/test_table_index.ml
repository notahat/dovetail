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

(* {1 Finding the range that needs the fewest reads} *)

let equal_to attribute_name value : Index.t * Attribute_range.t =
  ( index_on attribute_name,
    { equalities = [ (attribute_name, value) ]; limits = None } )

(* The people whose name is at least [name], through the key's index. *)
let named_from name : Index.t * Attribute_range.t =
  ( key_index [ "name" ],
    {
      equalities = [];
      limits =
        Some
          {
            attribute_name = "name";
            lower = Some { value = String name; is_included = true };
            upper = None;
          };
    } )

(* Check which of [candidates] needs the fewest reads, giving its place in the
   list. Two people have the phone number 555, two are 36, and one is 20. *)
let check_fewest_reads ?(limit = 100) description candidates expected =
  with_write_transaction @@ fun environment transaction ->
  create_people environment transaction;
  insert environment transaction [ ada; bob; cyd; dee ];
  List.iter (create_index environment transaction) [ "phone"; "age" ];
  let found =
    Table.find_index_with_fewest_reads
      (find_people environment transaction)
      transaction ~limit candidates
  in
  Alcotest.(check (option int))
    description expected
    (Option.map
       (fun candidate ->
         Option.get (List.find_index (( = ) candidate) candidates))
       found)

let phone_555 = equal_to "phone" (String "555")
let age_20 = equal_to "age" (Int64 20L)
let age_36 = equal_to "age" (Int64 36L)

let test_picks_the_index_with_fewest_matches () =
  check_fewest_reads "last" [ named_from "a"; phone_555; age_20 ] (Some 2);
  check_fewest_reads "first" [ age_20; phone_555; named_from "a" ] (Some 0)

(* Three people through the key take three reads, and two through another index
   take four. *)
let test_a_match_in_the_key's_index_takes_half_the_reads () =
  check_fewest_reads "key" [ phone_555; named_from "bob" ] (Some 1);
  check_fewest_reads "other" [ named_from "bob"; age_20 ] (Some 1)

let test_an_index_with_no_matches_wins () =
  check_fewest_reads "no matches"
    [ age_20; equal_to "age" (Int64 99L) ]
    (Some 1)

let test_the_first_wins_a_tie () =
  check_fewest_reads "two matches each" [ phone_555; age_36 ] (Some 0);
  check_fewest_reads "the other way round" [ age_36; phone_555 ] (Some 0);
  check_fewest_reads "two reads each" [ age_20; named_from "cyd" ] (Some 0)

let test_nothing_wins_past_the_limit () =
  check_fewest_reads ~limit:4 "at the limit" [ phone_555 ] (Some 0);
  check_fewest_reads ~limit:3 "past the limit" [ phone_555; age_36 ] None;
  check_fewest_reads "no candidates" ~limit:3 [] None

(* No [name] is both after "x" and before "b". *)
let test_a_range_that_can_have_no_rows_wins () =
  let impossible : Index.t * Attribute_range.t =
    ( key_index [ "name" ],
      {
        equalities = [];
        limits =
          Some
            {
              attribute_name = "name";
              lower = Some { value = String "x"; is_included = false };
              upper = Some { value = String "b"; is_included = false };
            };
      } )
  in
  check_fewest_reads ~limit:0 "impossible" [ age_20; impossible ] (Some 1)

(* A caller that only wants fewer reads than an empty table has rows gives a
   limit below zero. *)
let test_nothing_takes_fewer_than_no_reads () =
  check_fewest_reads ~limit:(-1) "no matches"
    [ equal_to "age" (Int64 99L) ]
    None

let test_rejects_an_index_the_table_does_not_have () =
  with_write_transaction @@ fun environment transaction ->
  create_people environment transaction;
  Alcotest.check_raises "no index"
    (Invalid_argument
       "Table.find_index_with_fewest_reads: the index on phone doesn't exist")
    (fun () ->
      ignore
        (Table.find_index_with_fewest_reads
           (find_people environment transaction)
           transaction ~limit:9 [ phone_555 ]))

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
      ( "find_index_with_fewest_reads",
        [
          Alcotest.test_case "picks the index with fewest matches" `Quick
            test_picks_the_index_with_fewest_matches;
          Alcotest.test_case "a match in the key's index takes half the reads"
            `Quick test_a_match_in_the_key's_index_takes_half_the_reads;
          Alcotest.test_case "an index with no matches wins" `Quick
            test_an_index_with_no_matches_wins;
          Alcotest.test_case "the first wins a tie" `Quick
            test_the_first_wins_a_tie;
          Alcotest.test_case "nothing wins past the limit" `Quick
            test_nothing_wins_past_the_limit;
          Alcotest.test_case "a range that can have no rows wins" `Quick
            test_a_range_that_can_have_no_rows_wins;
          Alcotest.test_case "nothing takes fewer than no reads" `Quick
            test_nothing_takes_fewer_than_no_reads;
          Alcotest.test_case "rejects an index the table doesn't have" `Quick
            test_rejects_an_index_the_table_does_not_have;
        ] );
    ]
