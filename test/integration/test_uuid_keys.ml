(** End-to-end tests of tables keyed by a [uuid]: storing them, looking rows up
    by key, and joining on the key. *)

open Test_helpers
module Frontend = Dovetail_frontend

let ursula = "0198c2f1-7a3b-7c1d-9e2f-4a5b6c7d8e9f"
let terry = "f0000000-7a3b-7c1d-9e2f-4a5b6c7d8e9f"
let unknown = "aaaaaaaa-7a3b-7c1d-9e2f-4a5b6c7d8e9f"

(* What [query] prints, with its physical plan if [show_physical]. It runs
   against [authors], keyed by a [uuid], and [books], whose [author_id] is
   missing for one book. Terry is inserted first, though his key sorts last. *)
let run_query ?(show_physical = false) query =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  let run ?show_physical ~output lines =
    Frontend.Repl.run ?show_physical environment
      ~read_line:(read_line_from_list ~output lines)
      ~output
  in
  let (_ : string) =
    with_captured_formatter @@ fun output ->
    run ~output
      [
        "[{id: uuid, name: string}] key {id} | create authors";
        Printf.sprintf
          "{id, name}[(%s, \"Terry\"), (%s, \"Ursula\")] | insert into: authors"
          terry ursula;
        "[{id: int64, author_id: uuid?, title: string}] key {id} | create books";
        Printf.sprintf
          "{id, author_id: uuid?, title}[(1, %s, \"Mort\"), (2, none, \
           \"Beowulf\")] | insert into: books"
          terry;
      ]
  in
  with_captured_formatter @@ fun output -> run ~show_physical ~output [ query ]

let check_query query ~result =
  Alcotest.(check string)
    query
    (Printf.sprintf "> %s\n\n> " result)
    (run_query query)

(* Check that [query]'s physical plan has a line holding [operator]. *)
let check_plan query ~operator =
  let output = run_query ~show_physical:true query in
  if not (contains_substring output operator) then
    Alcotest.failf "%s: expected the plan to contain %S\n--- output ---\n%s"
      query operator output

let test_scans_in_key_order () =
  check_query "authors"
    ~result:
      (Printf.sprintf
         "{id, name}[\n  (%s, \"Ursula\"),\n  (%s, \"Terry\")\n] key {id}"
         ursula terry)

let test_rejects_a_repeated_key () =
  check_query
    (Printf.sprintf "{id: %s, name: \"Other\"} | insert into: authors" terry)
    ~result:
      (Printf.sprintf
         "error: insert: into \"authors\": row with key %s already exists" terry)

let test_looks_a_row_up () =
  List.iter
    (fun query ->
      check_plan query
        ~operator:(Printf.sprintf "Key_lookup(authors, key=%s)" terry);
      check_query query ~result:"{name}[\n  (\"Terry\")\n]")
    [
      Printf.sprintf "authors | restrict id = %s | project name" terry;
      Printf.sprintf "authors | restrict %s = authors.id | project name" terry;
      Printf.sprintf "(authors as a) | restrict a.id = %s | project name" terry;
    ]

let test_finds_nothing_for_an_unknown_key () =
  check_query
    (Printf.sprintf "authors | restrict id = %s | project name" unknown)
    ~result:"{name: string}[]"

let test_joins_on_the_key () =
  List.iter
    (fun query ->
      check_plan query ~operator:"Key_lookup_join(inner=authors";
      check_query query ~result:"{title, name}[\n  (\"Mort\", \"Terry\")\n]")
    [
      "books | join authors, on: author_id = authors.id | project title, name";
      "authors | join books, on: authors.id = author_id | project title, name";
      "books | join (authors as a), on: author_id = a.id | project title, name";
      "books | join (authors | restrict name = \"Terry\"), on: author_id = \
       authors.id | project title, name";
    ]

let test_rejects_an_unsupported_key () =
  check_query "[{id: string}] key {id} | create people"
    ~result:
      "error: create: \"people\": key \"id\" is string; only an int64 or uuid \
       key is supported";
  check_query "[{id: uuid?}] key {id} | create people"
    ~result:
      "error: create: \"people\": key \"id\" is uuid?; a stored key can't be \
       optional"

let () =
  Alcotest.run "uuid_keys"
    [
      ( "uuid keys",
        [
          Alcotest.test_case "scans in key order" `Quick test_scans_in_key_order;
          Alcotest.test_case "rejects a repeated key" `Quick
            test_rejects_a_repeated_key;
          Alcotest.test_case "looks a row up by its key" `Quick
            test_looks_a_row_up;
          Alcotest.test_case "finds nothing for an unknown key" `Quick
            test_finds_nothing_for_an_unknown_key;
          Alcotest.test_case "joins on the key" `Quick test_joins_on_the_key;
          Alcotest.test_case "rejects an unsupported key" `Quick
            test_rejects_an_unsupported_key;
        ] );
    ]
