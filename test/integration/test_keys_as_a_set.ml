(** End-to-end tests of writing a key as a set, as in
    [[{id: int64, name: string}] key {id}]. *)

open Test_helpers
module Frontend = Dovetail_frontend

(* What each of [queries] prints, run in order against one new database. *)
let run_queries queries =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  List.map
    (fun query ->
      with_captured_formatter @@ fun output ->
      Frontend.Repl.run environment
        ~read_line:(read_line_from_list ~output [ query ])
        ~output)
    queries

(* Check that the last of [queries] prints [result]. *)
let check_last queries ~result =
  let outputs = run_queries queries in
  Alcotest.(check string)
    (String.concat "; " queries)
    (Printf.sprintf "> %s\n\n> " result)
    (List.nth outputs (List.length outputs - 1))

(* Check that [query] is the same relation, or relation type, as
   [expected_query], by comparing what the two print. *)
let check_same query ~expected_query =
  Alcotest.(check (list string))
    query
    (run_queries [ expected_query ])
    (run_queries [ query ])

let test_a_type_with_a_key_creates_a_table () =
  check_last
    [
      "[{id: int64, name: string}] key {id} | create authors";
      "{id, name}[(1, \"Ursula\"), (1, \"Terry\")] | insert into: authors";
    ]
    ~result:"error: insert: into \"authors\": row with id = 1 already exists"

let test_named_rows_with_a_key_create_a_table () =
  check_last
    [
      "[{id: 1, name: \"Ursula\"}] key {id} | create authors";
      "{id: 1, name: \"Terry\"} | insert into: authors";
    ]
    ~result:"error: insert: into \"authors\": row with id = 1 already exists"

let test_the_rows_of_a_literal_follow_its_key () =
  check_last
    [ "[{id: 1}, {id: 1}] key {id}" ]
    ~result:"error: relation literal: more than one row has id = 1"

let test_a_key_can_have_several_attributes () =
  check_last
    [ "{book_id, member_id}[(1, 1), (1, 2), (1, 1)] key {book_id, member_id}" ]
    ~result:
      "error: relation literal: more than one row has book_id = 1, member_id = \
       1"

let test_a_key_can_come_before_as () =
  check_same "([{id: 1}] key {id} as people) | type"
    ~expected_query:"{id: int64}[(1)] key {id} | type"

let test_an_attribute_can_still_be_called_key () =
  check_same "{key}[(1)] key {key} | restrict key = 1"
    ~expected_query:"{key: int64}[(1)] key {key}"

let test_a_key_must_name_the_relations_attributes () =
  check_last
    [ "[{id: int64}] key {nickname}" ]
    ~result:"error: relation type: unknown key attribute \"nickname\"";
  check_last
    [ "{id}[(1)] key {id, nickname}" ]
    ~result:"error: relation literal: unknown key attribute \"nickname\"";
  check_last
    [ "[{id: 1}] key {nickname}" ]
    ~result:"error: relation literal: unknown key attribute \"nickname\""

let test_a_key_names_each_attribute_once () =
  check_last
    [ "[{id: int64}] key {id, id}" ]
    ~result:"error: relation type: key attribute \"id\" appears twice";
  check_last
    [ "{id}[(1)] key {id, id}" ]
    ~result:"error: relation literal: key attribute \"id\" appears twice"

let () =
  Alcotest.run "keys_as_a_set"
    [
      ( "keys",
        [
          Alcotest.test_case "a type with a key creates a table" `Quick
            test_a_type_with_a_key_creates_a_table;
          Alcotest.test_case "named rows with a key create a table" `Quick
            test_named_rows_with_a_key_create_a_table;
          Alcotest.test_case "the rows of a literal follow its key" `Quick
            test_the_rows_of_a_literal_follow_its_key;
          Alcotest.test_case "a key can have several attributes" `Quick
            test_a_key_can_have_several_attributes;
          Alcotest.test_case "a key can come before as" `Quick
            test_a_key_can_come_before_as;
          Alcotest.test_case "an attribute can still be called key" `Quick
            test_an_attribute_can_still_be_called_key;
          Alcotest.test_case "a key must name the relation's attributes" `Quick
            test_a_key_must_name_the_relations_attributes;
          Alcotest.test_case "a key names each attribute once" `Quick
            test_a_key_names_each_attribute_once;
        ] );
    ]
