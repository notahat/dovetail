(** End-to-end tests of tables that generate their keys: declaring one, and
    inserting with and without the key. *)

open Test_helpers
module Frontend = Dovetail_frontend

let terry = "f0000000-7a3b-7c1d-9e2f-4a5b6c7d8e9f"

(* What each of [queries] prints, run in one session against [authors] and
   [books], which both generate their [uuid] keys. *)
let run_queries queries =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  let run query =
    with_captured_formatter @@ fun output ->
    Frontend.Repl.run environment
      ~read_line:(read_line_from_list ~output [ query ])
      ~output
  in
  List.iter
    (fun query -> ignore (run query : string))
    [
      "[{id: uuid, name: string}] key {id} | create authors, generate: id";
      "create([{id: uuid, author_id: uuid, title: string}] key {id}, books, \
       generate: id)";
    ];
  List.map run queries

(* Check that the last of [queries] prints [result], with its UUIDs numbered in
   the order they first appear. *)
let check_last queries ~result =
  let outputs = run_queries queries in
  Alcotest.(check string)
    (String.concat "; " queries)
    (Printf.sprintf "> %s\n\n> " result)
    (number_uuids (List.nth outputs (List.length outputs - 1)))

let insert_two = "{name}[(\"Ursula\"), (\"Terry\")] | insert into: authors"

let test_generates_a_key_for_each_row () =
  check_last [ insert_two ]
    ~result:
      "{id, name}[\n\
      \  (<uuid 1>, \"Ursula\"),\n\
      \  (<uuid 2>, \"Terry\")\n\
       ] key {id}"

let test_generates_version_7_uuids_in_order () =
  match run_queries [ insert_two; insert_two ] with
  | [ first; second ] ->
      let keys = find_uuids first @ find_uuids second in
      Alcotest.(check (list int))
        "versions" [ 7; 7; 7; 7 ]
        (List.map Uuidm.version keys);
      Alcotest.(check bool)
        "each is greater than the last" true
        (List.sort_uniq Uuidm.compare keys = keys)
  | _ -> Alcotest.fail "expected two outputs"

let test_returns_the_keys_it_stored () =
  match run_queries [ insert_two; "authors" ] with
  | [ inserted; stored ] ->
      Alcotest.(check string) "same rows, same keys" inserted stored
  | _ -> Alcotest.fail "expected two outputs"

let test_generates_a_key_for_a_row () =
  check_last
    [ "{name: \"Ursula\"} | insert into: authors" ]
    ~result:"{id, name}[\n  (<uuid 1>, \"Ursula\")\n] key {id}"

let test_uses_a_key_that_is_given () =
  Alcotest.(check (list string))
    "Terry's own key"
    [
      Printf.sprintf "> {id, name}[\n  (%s, \"Terry\")\n] key {id}\n\n> " terry;
    ]
    (run_queries
       [
         Printf.sprintf "{id: %s, name: \"Terry\"} | insert into: authors" terry;
       ])

let test_rejects_none_for_the_key () =
  check_last
    [ "{id: none, name: \"Terry\"} | insert into: authors" ]
    ~result:
      "error: insert: into \"authors\": attribute \"id\" expects uuid, got \
       `none`"

let test_reports_only_the_attributes_it_cannot_generate () =
  check_last
    [ "{nickname: \"Pterry\"} | insert into: authors" ]
    ~result:
      "error: insert: into \"authors\": missing attribute(s): \"name\"; \
       unknown attribute(s): \"nickname\""

(* An author and their books go in with one query, which never names a key. *)
let test_a_generated_key_can_be_used_by_the_next_insert () =
  check_last
    [
      "{name: \"Octavia\"} | insert into: authors | project id as author_id | \
       cross {title}[(\"Kindred\"), (\"Dawn\")] | insert into: books";
      "books | join authors, on: author_id = authors.id | project title, name";
    ]
    ~result:
      "{title, name}[\n\
      \  (\"Kindred\", \"Octavia\"),\n\
      \  (\"Dawn\",    \"Octavia\")\n\
       ]"

let test_type_does_not_show_the_setting () =
  check_last [ "authors | type" ] ~result:"[{id: uuid, name: string}] key {id}"

let test_a_table_generates_nothing_unless_asked () =
  check_last
    [ "authors | create people"; "{name: \"Terry\"} | insert into: people" ]
    ~result:"error: insert: into \"people\": missing attribute(s): \"id\""

let test_an_attribute_that_is_not_the_key_can_be_generated () =
  check_last
    [
      "[{id: int64, token: uuid}] key {id} | create sessions, generate: token";
      "{id: 1} | insert into: sessions";
    ]
    ~result:"{id, token}[\n  (1, <uuid 1>)\n] key {id}"

let test_a_table_created_with_rows_can_generate_keys () =
  check_last
    [
      Printf.sprintf
        "{id, name}[(%s, \"Terry\")] key {id} | create people, generate: id"
        terry;
      "{name: \"Ursula\"} | insert into: people";
    ]
    ~result:"{id, name}[\n  (<uuid 1>, \"Ursula\")\n] key {id}"

let test_rejects_generating_an_unknown_attribute () =
  check_last
    [ "[{id: uuid}] key {id} | create people, generate: nickname" ]
    ~result:
      "error: create: \"people\": unknown attribute \"nickname\" to generate"

let test_rejects_generating_another_type () =
  check_last
    [ "[{id: uuid, name: string}] key {id} | create people, generate: name" ]
    ~result:
      "error: create: \"people\": can't generate \"name\": it's string, and \
       only a uuid can be generated";
  check_last
    [ "[{id: uuid, code: uuid?}] key {id} | create people, generate: code" ]
    ~result:
      "error: create: \"people\": can't generate \"code\": it's uuid?, and \
       only a uuid can be generated"

let () =
  Alcotest.run "generated_keys"
    [
      ( "insert",
        [
          Alcotest.test_case "generates a key for each row" `Quick
            test_generates_a_key_for_each_row;
          Alcotest.test_case "generates version 7 UUIDs in order" `Quick
            test_generates_version_7_uuids_in_order;
          Alcotest.test_case "returns the keys it stored" `Quick
            test_returns_the_keys_it_stored;
          Alcotest.test_case "generates a key for a row" `Quick
            test_generates_a_key_for_a_row;
          Alcotest.test_case "uses a key that is given" `Quick
            test_uses_a_key_that_is_given;
          Alcotest.test_case "rejects none for the key" `Quick
            test_rejects_none_for_the_key;
          Alcotest.test_case "reports only the attributes it can't generate"
            `Quick test_reports_only_the_attributes_it_cannot_generate;
          Alcotest.test_case "gives its keys to the next insert" `Quick
            test_a_generated_key_can_be_used_by_the_next_insert;
        ] );
      ( "create",
        [
          Alcotest.test_case "leaves the setting out of the type" `Quick
            test_type_does_not_show_the_setting;
          Alcotest.test_case "generates nothing unless asked" `Quick
            test_a_table_generates_nothing_unless_asked;
          Alcotest.test_case "can generate an attribute that isn't the key"
            `Quick test_an_attribute_that_is_not_the_key_can_be_generated;
          Alcotest.test_case "can start with rows" `Quick
            test_a_table_created_with_rows_can_generate_keys;
          Alcotest.test_case "rejects generating an unknown attribute" `Quick
            test_rejects_generating_an_unknown_attribute;
          Alcotest.test_case "rejects generating another type" `Quick
            test_rejects_generating_another_type;
        ] );
    ]
