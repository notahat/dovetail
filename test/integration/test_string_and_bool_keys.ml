(** End-to-end tests of tables keyed by a [string] or a [bool]: storing them,
    looking rows up by key, and joining on the key, from both surfaces. *)

open Test_helpers
module Frontend = Dovetail_frontend

(* What [query] prints on [surface], with its physical plan if
   [show_physical]. It runs against [countries], keyed by a string, [cities],
   whose [country] is missing for one city, and [answers], keyed by a bool. New
   Zealand is inserted first, though its key sorts last. *)
let run_query ?(show_physical = false) ?(surface = `Ra) query =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  let run ~show_physical ~surface ~output lines =
    Frontend.Repl.run ~show_physical ~surface environment
      ~read_line:(read_line_from_list ~output lines)
      ~output
  in
  let (_ : string) =
    with_captured_formatter @@ fun output ->
    run ~show_physical:false ~surface:`Ra ~output
      [
        "[{code: string, name: string}] key {code} | create countries";
        "{code, name}[(\"nz\", \"New Zealand\"), (\"\", \"Nowhere\"), (\"au\", \
         \"Australia\"), (\"no\", \"Norway\")] | insert into: countries";
        "[{id: int64, country: string?, city: string}] key {id} | create cities";
        "{id, country: string?, city}[(1, \"nz\", \"Dunedin\"), (2, none, \
         \"Atlantis\")] | insert into: cities";
        "{answer, word}[(true, \"yes\"), (false, \"no\")] key {answer} | \
         create answers";
      ]
  in
  with_captured_formatter @@ fun output ->
  run ~show_physical ~surface ~output [ query ]

let check_query query ~result =
  Alcotest.(check string)
    query
    (Printf.sprintf "> %s\n\n> " result)
    (run_query query)

let check_contains ?surface ?show_physical query ~expected =
  let output = run_query ?surface ?show_physical query in
  if not (contains_substring output expected) then
    Alcotest.failf "%s: expected output to contain %S\n--- output ---\n%s" query
      expected output

let check_plan ?surface query ~operator =
  check_contains ?surface ~show_physical:true query ~expected:operator

let test_scans_in_key_order () =
  check_query "countries"
    ~result:
      "{code, name}[\n\
      \  (\"\",   \"Nowhere\"),\n\
      \  (\"au\", \"Australia\"),\n\
      \  (\"no\", \"Norway\"),\n\
      \  (\"nz\", \"New Zealand\")\n\
       ] key {code}";
  check_query "answers"
    ~result:
      "{answer, word}[\n  (false, \"no\"),\n  (true,  \"yes\")\n] key {answer}"

let test_rejects_a_repeated_key () =
  check_query "{code: \"nz\", name: \"Other\"} | insert into: countries"
    ~result:
      "error: insert: into \"countries\": row with code = \"nz\" already exists";
  check_query
    {|{code, name}[("a\"b", "One"), ("a\"b", "Two")] | insert into: countries|}
    ~result:
      {|error: insert: into "countries": row with code = "a\"b" already exists|}

let test_rejects_a_key_too_long_to_store () =
  check_query
    (Printf.sprintf "{code: \"%s\", name: \"Long\"} | insert into: countries"
       (String.make 510 'x'))
    ~result:
      "error: insert: into \"countries\": key \"code\" is too long; a key can \
       take up at most 511 bytes when stored"

let test_looks_a_row_up () =
  let query = "countries | restrict code = \"nz\" | project name" in
  check_plan query ~operator:"Key_lookup(countries, code=\"nz\")";
  check_query query ~result:"{name}[\n  (\"New Zealand\")\n]";
  let query = "answers | restrict answer = false | project word" in
  check_plan query ~operator:"Key_lookup(answers, answer=false)";
  check_query query ~result:"{word}[\n  (\"no\")\n]"

let test_looks_up_the_empty_string () =
  check_query "countries | restrict code = \"\" | project name"
    ~result:"{name}[\n  (\"Nowhere\")\n]"

let test_finds_nothing_for_an_unknown_key () =
  List.iter
    (fun code ->
      check_query
        (Printf.sprintf "countries | restrict code = \"%s\" | project name" code)
        ~result:"{name: string}[]")
    [ "fr"; "n"; String.make 600 'x' ]

let test_joins_on_the_key () =
  let query =
    "cities | join countries, on: country = countries.code | project city, name"
  in
  check_plan query ~operator:"Key_lookup_join(inner=countries";
  check_query query ~result:"{city, name}[\n  (\"Dunedin\", \"New Zealand\")\n]";
  let query =
    "{id, choice}[(1, false)] | join answers, on: choice = answers.answer | \
     project id, word"
  in
  check_plan query ~operator:"Key_lookup_join(inner=answers";
  check_query query ~result:"{id, word}[\n  (1, \"no\")\n]"

let test_joins_on_a_bare_key () =
  List.iter
    (fun query ->
      check_plan query ~operator:"Key_lookup_join(inner=countries";
      check_query query
        ~result:"{city, name}[\n  (\"Dunedin\", \"New Zealand\")\n]")
    [
      "cities | join countries, on: country = code | project city, name";
      "countries | join cities, on: country = code | project city, name";
      "cities | join (countries as c), on: code = country | project city, name";
    ];
  let query =
    "SELECT answer, name FROM answers JOIN countries ON word = code;"
  in
  check_plan ~surface:`Sql query ~operator:"Key_lookup_join(inner=countries";
  check_contains ~surface:`Sql query ~expected:" false  | Norway"

(* A join can take a bare name to mean the one side that has it, because
   typecheck rejects a bare name that both sides have, or that only an enclosing
   row has. *)
let test_rejects_a_bare_name_that_is_not_from_one_side () =
  check_query "(cities as a) | join (cities as b), on: a.country = city"
    ~result:"error: join: ambiguous: \"a.city\" or \"b.city\"";
  check_query
    "cities | restrict exists (countries | join answers, on: code = country)"
    ~result:
      "error: join: unknown attribute \"country\"; qualify it to refer to an \
       enclosing row"

let test_sql_uses_the_key () =
  let lookup = "SELECT name FROM countries WHERE code = 'nz';" in
  check_plan ~surface:`Sql lookup ~operator:"Key_lookup(countries, code=\"nz\")";
  check_contains ~surface:`Sql lookup ~expected:"New Zealand";
  let join =
    "SELECT b.name FROM countries AS a JOIN countries AS b ON a.code = b.code \
     WHERE a.name = 'Australia';"
  in
  check_plan ~surface:`Sql join ~operator:"Key_lookup_join(inner=countries";
  check_contains ~surface:`Sql join ~expected:" Australia \n(1 row)"

let test_rejects_an_optional_key () =
  check_query "[{code: string?}] key {code} | create places"
    ~result:
      "error: create: \"places\": key \"code\" is string?; a stored key can't \
       be optional"

let () =
  Alcotest.run "string_and_bool_keys"
    [
      ( "string and bool keys",
        [
          Alcotest.test_case "scans in key order" `Quick test_scans_in_key_order;
          Alcotest.test_case "rejects a repeated key" `Quick
            test_rejects_a_repeated_key;
          Alcotest.test_case "rejects a key too long to store" `Quick
            test_rejects_a_key_too_long_to_store;
          Alcotest.test_case "looks a row up by its key" `Quick
            test_looks_a_row_up;
          Alcotest.test_case "looks up the empty string" `Quick
            test_looks_up_the_empty_string;
          Alcotest.test_case "finds nothing for an unknown key" `Quick
            test_finds_nothing_for_an_unknown_key;
          Alcotest.test_case "joins on the key" `Quick test_joins_on_the_key;
          Alcotest.test_case "joins on a bare key" `Quick
            test_joins_on_a_bare_key;
          Alcotest.test_case "rejects a bare name that isn't from one side"
            `Quick test_rejects_a_bare_name_that_is_not_from_one_side;
          Alcotest.test_case "SQL uses the key" `Quick test_sql_uses_the_key;
          Alcotest.test_case "rejects an optional key" `Quick
            test_rejects_an_optional_key;
        ] );
    ]
