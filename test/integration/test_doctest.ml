(** Unit tests for [Doctest], the markdown REPL-session extractor and verifier.
*)

open Test_helpers

(** Extract sessions from [markdown] and assert exactly [n] came out. *)
let extract_expecting_count ~count markdown =
  let sessions = Doctest.extract_sessions markdown in
  Alcotest.(check int) "session count" count (List.length sessions);
  sessions

(** Assert a query's source and expected output match the supplied values. *)
let check_query ~source ~expected_output (query : Doctest.query) =
  Alcotest.(check string) "query source" source query.source;
  Alcotest.(check string)
    "expected output" expected_output query.expected_output

let test_block_starting_with_prompt_is_recognised () =
  let markdown =
    {|Some prose.

```
> users
expected line one
expected line two
```

Trailing prose.
|}
  in
  match extract_expecting_count ~count:1 markdown with
  | [ session ] -> (
      Alcotest.(check int) "queries in session" 1 (List.length session.queries);
      match session.queries with
      | [ query ] ->
          check_query ~source:"users"
            ~expected_output:"expected line one\nexpected line two\n" query
      | _ -> Alcotest.fail "expected exactly one query")
  | _ -> Alcotest.fail "expected exactly one session"

let test_block_not_starting_with_prompt_is_ignored () =
  let markdown =
    {|Intro.

```ocaml
let answer = 42
```

```
not a prompt line
> too late to count
```

Outro.
|}
  in
  let _ = extract_expecting_count ~count:0 markdown in
  ()

let test_session_with_multiple_queries_splits () =
  let markdown = {|```
> users
row one
row two
> orders
order one
```
|} in
  match extract_expecting_count ~count:1 markdown with
  | [ session ] -> (
      Alcotest.(check int) "queries in session" 2 (List.length session.queries);
      match session.queries with
      | [ first; second ] ->
          check_query ~source:"users" ~expected_output:"row one\nrow two\n"
            first;
          check_query ~source:"orders" ~expected_output:"order one\n" second
      | _ -> Alcotest.fail "expected exactly two queries")
  | _ -> Alcotest.fail "expected exactly one session"

let test_document_with_no_sessions_returns_empty () =
  let markdown = {|Plain prose.

Another paragraph, no fences.
|} in
  let _ = extract_expecting_count ~count:0 markdown in
  ()

let test_sql_prompt_block_is_recognised_as_sql_session () =
  let markdown =
    {|```
sql> SELECT name FROM users WHERE id = 1;
 name
-------
 Alice
(1 row)
```
|}
  in
  match extract_expecting_count ~count:1 markdown with
  | [ session ] -> (
      (match session.surface with
      | `Sql -> ()
      | `Ra -> Alcotest.fail "expected the session to carry the SQL surface");
      match session.queries with
      | [ query ] ->
          check_query ~source:"SELECT name FROM users WHERE id = 1;"
            ~expected_output:" name\n-------\n Alice\n(1 row)\n" query
      | _ -> Alcotest.fail "expected exactly one query")
  | _ -> Alcotest.fail "expected exactly one session"

let test_each_block_carries_its_own_surface () =
  let markdown =
    {|```
> users
some rows
```

```
sql> SELECT * FROM users;
some table
```
|}
  in
  match extract_expecting_count ~count:2 markdown with
  | [ first; second ] -> (
      (match first.surface with
      | `Ra -> ()
      | `Sql -> Alcotest.fail "expected the first session on the RA surface");
      match second.surface with
      | `Sql -> ()
      | `Ra -> Alcotest.fail "expected the second session on the SQL surface")
  | _ -> Alcotest.fail "expected exactly two sessions"

let test_trailing_ellipsis_accepts_extra_actual_rows () =
  (* `users` prints a relation literal with five rows. The doc here
     shows the preamble and only the first two rows followed by `...`,
     which should be treated as "anything that follows in actual output
     is accepted without further checking." *)
  let markdown =
    {|```
> users
{id, name, email, active}[
  (1, "Alice", "alice@example.com", true),
  (2, "Bob",   "bob@example.com",   false),
...
```
|}
  in
  let sessions = Doctest.extract_sessions markdown in
  with_fixture_environment @@ fun environment ->
  match Doctest.verify_sessions environment sessions with
  | Ok () -> ()
  | Error error ->
      Alcotest.failf
        "expected truncation marker to accept trailing actual rows\n\
         --- actual ---\n\
         %s"
        error.actual_output

let test_ellipsis_only_recognised_on_its_own_line () =
  (* `...` appearing inside a row (here, as a substring of a name)
     must not be interpreted as the truncation marker. *)
  let markdown =
    {|```
> users
{id, name, email, active}[
  (1, "Alice ...", "alice@example.com", true),
```
|}
  in
  let sessions = Doctest.extract_sessions markdown in
  with_fixture_environment @@ fun environment ->
  match Doctest.verify_sessions environment sessions with
  | Ok () ->
      Alcotest.fail
        "expected mismatch: '...' embedded in a row is not a truncation marker"
  | Error _ -> ()

let test_sql_session_verifies_through_the_sql_surface () =
  (* The expected output is the SQL surface's psql-style table, captured
     from the binary. The renderer emits trailing spaces, which editors
     tend to strip from source files, so the block is built from quoted
     strings rather than written as one literal. On the RA surface the
     query line would be a parse error, so a pass proves the session ran
     on the surface its prompt names. *)
  let markdown =
    String.concat "\n"
      [
        "```";
        "sql> SELECT name FROM users WHERE id = 1;";
        " name  ";
        "-------";
        " Alice ";
        "(1 row)";
        "```";
        "";
      ]
  in
  let sessions = Doctest.extract_sessions markdown in
  with_fixture_environment @@ fun environment ->
  match Doctest.verify_sessions environment sessions with
  | Ok () -> ()
  | Error error ->
      Alcotest.failf
        "expected the SQL session to verify through the SQL surface\n\
         --- actual ---\n\
         %s"
        error.actual_output

let test_ra_session_verifies_through_the_ra_surface () =
  let markdown = {|```
> [{id: 1}] | restrict id = 1
{id}[
  (1)
]
```
|} in
  let sessions = Doctest.extract_sessions markdown in
  with_fixture_environment @@ fun environment ->
  match Doctest.verify_sessions environment sessions with
  | Ok () -> ()
  | Error error ->
      Alcotest.failf
        "expected the > session to verify through the RA surface\n\
         --- actual ---\n\
         %s"
        error.actual_output

let test_continuation_lines_join_the_query () =
  let markdown =
    {|```
> users |
.. restrict id = 1 |
.. project name
{name}[
  ("Alice")
]
```
|}
  in
  match extract_expecting_count ~count:1 markdown with
  | [ { queries = [ query ]; _ } ] ->
      check_query ~source:"users |\nrestrict id = 1 |\nproject name"
        ~expected_output:"{name}[\n  (\"Alice\")\n]\n" query
  | _ -> Alcotest.fail "expected exactly one query"

let test_multi_line_query_verifies () =
  let markdown =
    {|```
> users |
.. restrict id = 1 |
.. project name
{name}[
  ("Alice")
]
> orders | restrict id = 1 | project amount
{amount}[
  (5)
]
```
|}
  in
  let sessions = Doctest.extract_sessions markdown in
  with_fixture_environment @@ fun environment ->
  match Doctest.verify_sessions environment sessions with
  | Ok () -> ()
  | Error error ->
      Alcotest.failf
        "expected the multi-line query to verify\n--- actual ---\n%s"
        error.actual_output

let test_mismatch_reports_query_and_actual_output () =
  let markdown = {|```
> users
this is deliberately wrong
```
|} in
  let sessions = Doctest.extract_sessions markdown in
  with_fixture_environment @@ fun environment ->
  match Doctest.verify_sessions environment sessions with
  | Ok () ->
      Alcotest.fail "expected a doctest mismatch, but verification succeeded"
  | Error error ->
      Alcotest.(check string)
        "mismatch carries the original query" "users" error.query.source;
      if not (contains_substring error.actual_output "Alice") then
        Alcotest.failf
          "expected actual output to contain a fixture marker (Alice)\n\
           --- actual ---\n\
           %s"
          error.actual_output

(* Whether a documented insert of two people into a table that generates their
   keys verifies, when the doc shows [first_uuid] and [second_uuid]. *)

(** Assert [markdown]'s inline queries are [expected], as
    [(starts_at_line, source)] pairs. *)
let does_generated_insert_verify ~first_uuid ~second_uuid =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  let markdown =
    Printf.sprintf
      {|
```
> [{id: uuid, name: string}] key {id} | create people, generate: id
{created}[
  ("people")
]
> {name}[("Ursula"), ("Terry")] | insert into: people
{id, name}[
  (%s, "Ursula"),
  (%s, "Terry")
] key {id}
```
|}
      first_uuid second_uuid
  in
  Doctest.verify_sessions environment (Doctest.extract_sessions markdown)
  |> Result.is_ok

let test_different_uuids_verify () =
  Alcotest.(check bool)
    "two other UUIDs" true
    (does_generated_insert_verify
       ~first_uuid:"0198c2f1-7a3b-7c1d-9e2f-4a5b6c7d8e9f"
       ~second_uuid:"0198c2f1-7a3b-7c1e-8d4e-5f6a7b8c9d0e")

let test_uuid_repeated_only_in_the_doc_fails () =
  Alcotest.(check bool)
    "the same UUID twice" false
    (does_generated_insert_verify
       ~first_uuid:"0198c2f1-7a3b-7c1d-9e2f-4a5b6c7d8e9f"
       ~second_uuid:"0198c2f1-7a3b-7c1d-9e2f-4a5b6c7d8e9f")

let check_inline_queries ~expected markdown =
  Alcotest.(check (list (pair int string)))
    "inline queries" expected
    (List.map
       (fun (inline_query : Doctest.inline_query) ->
         (inline_query.starts_at_line, inline_query.source))
       (Doctest.extract_inline_queries markdown))

let test_inline_pipeline_in_prose_is_extracted () =
  check_inline_queries
    ~expected:[ (3, "users | type") ]
    "Intro.\n\nA query such as `users | type` gives a type.\n"

let test_inline_code_without_a_pipeline_is_ignored () =
  check_inline_queries ~expected:[]
    "Use `project`, or `Int64|String|Bool` in code.\n"

let test_inline_pipeline_wrapping_across_lines_is_joined () =
  check_inline_queries
    ~expected:[ (1, "users | where id = 1") ]
    "Try `users |\nwhere id = 1` now.\n"

let test_inline_code_in_a_fenced_block_is_ignored () =
  check_inline_queries ~expected:[]
    "```\nthe `users | type` here is in a block\n```\n"

let test_inline_fragment_with_an_ellipsis_is_skipped () =
  check_inline_queries ~expected:[]
    "Write `(users as u) | ...` or `x | …` for the rest.\n"

let test_span_opened_by_two_backticks_ends_at_the_next_two () =
  check_inline_queries
    ~expected:[ (1, "a | `b`") ]
    "A span ``a | `b` `` holds a backtick.\n"

let test_inline_code_never_spans_a_paragraph_break () =
  check_inline_queries ~expected:[]
    "An odd ` backtick.\n\nThen | a pipe ` later.\n"

let check_inline_query_result ~expected source =
  Alcotest.(check (result unit string))
    "check" expected
    (Doctest.check_inline_query { starts_at_line = 1; source })

let test_inline_query_that_parses_and_lowers_passes () =
  check_inline_query_result ~expected:(Ok ()) "users | where id = 1"

let test_inline_query_that_fails_to_parse_is_reported () =
  check_inline_query_result ~expected:(Error "parse error: unexpected `:`")
    "users | where: id = 1"

let test_inline_query_that_fails_to_lower_is_reported () =
  check_inline_query_result
    ~expected:(Error "cross: expected a relation, got a scalar")
    "users | cross(1)"

(** Write an empty file at [path]. *)
let write_empty_file path = Out_channel.with_open_text path ignore

let test_markdown_files_in_nested_folders_are_found () =
  with_temp_directory @@ fun directory ->
  let nested = Filename.concat directory "nested" in
  Sys.mkdir nested 0o755;
  write_empty_file (Filename.concat directory "top.md");
  write_empty_file (Filename.concat nested "inner.md");
  write_empty_file (Filename.concat nested "notes.txt");
  Alcotest.(check (list string))
    "markdown files"
    [ Filename.concat nested "inner.md"; Filename.concat directory "top.md" ]
    (Doctest.markdown_files_under directory)

let () =
  Alcotest.run "doctest"
    [
      ( "extractor",
        [
          Alcotest.test_case "a fenced block starting with > is a session"
            `Quick test_block_starting_with_prompt_is_recognised;
          Alcotest.test_case "a fenced block not starting with > is ignored"
            `Quick test_block_not_starting_with_prompt_is_ignored;
          Alcotest.test_case
            "a session with multiple > lines splits into multiple queries"
            `Quick test_session_with_multiple_queries_splits;
          Alcotest.test_case
            "a document with no sessions extracts an empty list" `Quick
            test_document_with_no_sessions_returns_empty;
          Alcotest.test_case
            "a fenced block starting with sql> is a session on the SQL surface"
            `Quick test_sql_prompt_block_is_recognised_as_sql_session;
          Alcotest.test_case "each block carries its own surface" `Quick
            test_each_block_carries_its_own_surface;
          Alcotest.test_case "lines starting with .. join the query" `Quick
            test_continuation_lines_join_the_query;
        ] );
      ( "inline queries",
        [
          Alcotest.test_case "an inline pipeline in prose is extracted" `Quick
            test_inline_pipeline_in_prose_is_extracted;
          Alcotest.test_case "inline code without a pipeline is ignored" `Quick
            test_inline_code_without_a_pipeline_is_ignored;
          Alcotest.test_case
            "an inline pipeline wrapping across lines is joined" `Quick
            test_inline_pipeline_wrapping_across_lines_is_joined;
          Alcotest.test_case "inline code in a fenced block is ignored" `Quick
            test_inline_code_in_a_fenced_block_is_ignored;
          Alcotest.test_case "an inline fragment with an ellipsis is skipped"
            `Quick test_inline_fragment_with_an_ellipsis_is_skipped;
          Alcotest.test_case
            "a span opened by two backticks ends at the next two" `Quick
            test_span_opened_by_two_backticks_ends_at_the_next_two;
          Alcotest.test_case "inline code never spans a paragraph break" `Quick
            test_inline_code_never_spans_a_paragraph_break;
          Alcotest.test_case "an inline query that parses and lowers passes"
            `Quick test_inline_query_that_parses_and_lowers_passes;
          Alcotest.test_case "an inline query that fails to parse is reported"
            `Quick test_inline_query_that_fails_to_parse_is_reported;
          Alcotest.test_case "an inline query that fails to lower is reported"
            `Quick test_inline_query_that_fails_to_lower_is_reported;
        ] );
      ( "finding files",
        [
          Alcotest.test_case "markdown files in nested folders are found" `Quick
            test_markdown_files_in_nested_folders_are_found;
        ] );
      ( "verifier",
        [
          Alcotest.test_case
            "a mismatch is reported with its query and the actual output" `Quick
            test_mismatch_reports_query_and_actual_output;
          Alcotest.test_case "different UUIDs verify" `Quick
            test_different_uuids_verify;
          Alcotest.test_case "a UUID repeated only in the doc fails" `Quick
            test_uuid_repeated_only_in_the_doc_fails;
          Alcotest.test_case "a trailing ... line accepts extra actual rows"
            `Quick test_trailing_ellipsis_accepts_extra_actual_rows;
          Alcotest.test_case "... is only recognised on its own line" `Quick
            test_ellipsis_only_recognised_on_its_own_line;
          Alcotest.test_case "an sql> session verifies through the SQL surface"
            `Quick test_sql_session_verifies_through_the_sql_surface;
          Alcotest.test_case "a > session verifies through the RA surface"
            `Quick test_ra_session_verifies_through_the_ra_surface;
          Alcotest.test_case "a query spanning lines verifies" `Quick
            test_multi_line_query_verifies;
        ] );
    ]
