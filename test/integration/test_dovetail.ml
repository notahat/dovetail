(** Integration test for the [dovetail] binary.

    Spawns the binary as a subprocess with a scripted stdin, an isolated LMDB
    environment in a temp directory, and verifies the expected pretty-printed
    rows appear in stdout. This is the only test that exercises argv parsing,
    the storage environment lifecycle, and the stdin/stdout adapters together.
*)

open Test_helpers

(** Path to the built dovetail binary, relative to the test runner's working
    directory under [_build/default/test/integration/]. *)
let binary_path = "../../bin/main.exe"

(** Write [stdin_text] to [stdin_chan] and close it. The binary can exit without
    reading its input, as it does on a database it rejects, so failing to write
    isn't an error: how the binary exited is what a test checks. Turns off
    [SIGPIPE] for the test program, since that would kill it when the write
    fails. *)
let send_input stdin_chan stdin_text =
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  try
    output_string stdin_chan stdin_text;
    close_out stdin_chan
  with Sys_error _ -> close_out_noerr stdin_chan

(** Run [binary_path] with [environment_path] as its argument, sending
    [stdin_text] as standard input. The [--demo-data] flag is passed so the
    example tables are seeded before the REPL takes over -- this test fixes the
    binary's read path against known rows. Returns how the binary exited, with
    its captured stdout and stderr. *)
let run_binary_to_exit ?(extra_flags = []) ~environment_path ~stdin_text () =
  let environment_variables = Unix.environment () in
  let argv =
    Array.of_list
      ((binary_path :: "--demo-data" :: extra_flags) @ [ environment_path ])
  in
  let stdout_chan, stdin_chan, stderr_chan =
    Unix.open_process_args_full binary_path argv environment_variables
  in
  send_input stdin_chan stdin_text;
  let stdout_text = In_channel.input_all stdout_chan in
  let stderr_text = In_channel.input_all stderr_chan in
  let status = Unix.close_process_full (stdout_chan, stdin_chan, stderr_chan) in
  (status, stdout_text, stderr_text)

(** Run the binary as {!run_binary_to_exit} does, and return its stdout. Asserts
    the binary exited cleanly (code 0); on non-zero, signal, or stop, fails the
    test with stderr included so the failure mode is visible. *)
let run_binary ?extra_flags ~environment_path ~stdin_text () =
  let status, stdout_text, stderr_text =
    run_binary_to_exit ?extra_flags ~environment_path ~stdin_text ()
  in
  (match status with
  | Unix.WEXITED 0 -> ()
  | Unix.WEXITED code ->
      Alcotest.failf "binary exited with code %d\n--- stderr ---\n%s" code
        stderr_text
  | Unix.WSIGNALED signal ->
      Alcotest.failf "binary killed by signal %d\n--- stderr ---\n%s" signal
        stderr_text
  | Unix.WSTOPPED signal ->
      Alcotest.failf "binary stopped by signal %d\n--- stderr ---\n%s" signal
        stderr_text);
  stdout_text

let test_users_query_prints_fixture_rows () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text = run_binary ~environment_path ~stdin_text:"users\n" () in
  List.iter
    (fun name ->
      if not (contains_substring stdout_text name) then
        Alcotest.failf "expected stdout to contain %S\n--- stdout ---\n%s" name
          stdout_text)
    [ "Alice"; "Bob"; "Carol"; "Dave"; "Eve" ]

let test_users_join_orders_prints_matched_pairs () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~environment_path
      ~stdin_text:"users | join orders, on: users.id = orders.user_id\n" ()
  in
  (* Dave (user 4) has no orders, so he must not appear; the other four
     buyers must each show up in the output. *)
  if contains_substring stdout_text "Dave" then
    Alcotest.failf
      "expected stdout to omit \"Dave\" (no matching orders)\n\
       --- stdout ---\n\
       %s"
      stdout_text;
  List.iter
    (fun name ->
      if not (contains_substring stdout_text name) then
        Alcotest.failf "expected stdout to contain %S\n--- stdout ---\n%s" name
          stdout_text)
    [ "Alice"; "Bob"; "Carol"; "Eve" ]

(* Helper used by the [create] / [drop] tests: assert that every expected
   substring appears in the captured stdout. *)
let expect_stdout_contains stdout_text expected_substrings =
  List.iter
    (fun expected ->
      if not (contains_substring stdout_text expected) then
        Alcotest.failf "expected stdout to contain %S\n--- stdout ---\n%s"
          expected stdout_text)
    expected_substrings

(* Assert every substring in [absent_substrings] is missing from [stdout_text],
   failing with the captured output when one slips through. *)
let expect_stdout_omits stdout_text absent_substrings =
  List.iter
    (fun absent ->
      if contains_substring stdout_text absent then
        Alcotest.failf "expected stdout to omit %S\n--- stdout ---\n%s" absent
          stdout_text)
    absent_substrings

(* A bare table name has no operator to name, so an unknown one reports
   [scan:]. *)
let test_an_unknown_table_reports_scan () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text = run_binary ~environment_path ~stdin_text:"nosuch\n" () in
  expect_stdout_contains stdout_text [ "error: scan: unknown table \"nosuch\"" ]

(* An error in a [where] names [where], not the [restrict] it stands for. *)
let test_where_names_itself_in_errors () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~environment_path ~stdin_text:"users | where nosuch = 1\n" ()
  in
  expect_stdout_contains stdout_text
    [ "error: where: unknown attribute \"nosuch\"" ]

(* An error in a [select] names [select], not the [project] it stands for. *)
let test_select_names_itself_in_errors () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~environment_path ~stdin_text:"users | select nosuch\n" ()
  in
  expect_stdout_contains stdout_text
    [ "error: select: unknown attribute \"nosuch\"" ]

(* A [join] lowers to a restrict over a cross product; an error in its
   condition names [join]. *)
let test_join_names_itself_in_condition_errors () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~environment_path
      ~stdin_text:"users | join orders, on: nosuch = 1\n" ()
  in
  expect_stdout_contains stdout_text
    [ "error: join: unknown attribute \"nosuch\"" ]

(* Joining a table with itself shares every attribute, which the cross product
   under the [join] reports, naming [join]. *)
let test_join_names_itself_in_shared_attribute_errors () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~environment_path ~stdin_text:"users | join users, on: id = 1\n"
      ()
  in
  expect_stdout_contains stdout_text [ "error: join: both sides have" ]

let test_create_table_empty_form_creates_and_reports () =
  with_temp_directory @@ fun environment_path ->
  let stdin_text =
    "[{id: int64, name: string}] key {id} | create widgets\ntables\n"
  in
  let stdout_text = run_binary ~environment_path ~stdin_text () in
  expect_stdout_contains stdout_text [ "widgets"; "created" ]

let test_create_table_seeded_form_creates_and_seeds () =
  with_temp_directory @@ fun environment_path ->
  let stdin_text =
    "{id, name}[(1, \"alice\")] key {id} | create greeters\ngreeters\n"
  in
  let stdout_text = run_binary ~environment_path ~stdin_text () in
  expect_stdout_contains stdout_text [ "greeters"; "created"; "alice" ]

let test_drop_table_leaf_drops_and_reports () =
  with_temp_directory @@ fun environment_path ->
  let stdin_text = "drop orders\ntables\n" in
  let stdout_text = run_binary ~environment_path ~stdin_text () in
  expect_stdout_contains stdout_text [ "orders"; "dropped" ]

let test_demo_users_have_an_optional_phone () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text = run_binary ~environment_path ~stdin_text:"users\n" () in
  expect_stdout_contains stdout_text
    [ "phone: string?"; "\"555-0101\""; "\"bob@example.com\",   none" ]

let test_a_default_replaces_a_missing_value () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~environment_path
      ~stdin_text:
        "users | restrict phone ?? \"\" <> \"555-0101\" | project name\n"
      ()
  in
  expect_stdout_contains stdout_text [ "(\"Bob\")"; "(\"Eve\")" ];
  expect_stdout_omits stdout_text [ "Alice" ]

let test_a_default_for_a_present_value_reports_an_error () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~environment_path ~stdin_text:"users | restrict id ?? 0 = 1\n" ()
  in
  expect_stdout_contains stdout_text
    [
      "error: restrict: `id` is int64, which is never `none`, so its default \
       is never used";
    ]

let test_ordering_an_optional_attribute_suggests_a_default () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~environment_path ~stdin_text:"users | restrict phone < \"6\"\n"
      ()
  in
  expect_stdout_contains stdout_text [ "give a default with `??` first" ]

let test_the_type_of_a_default_is_the_default's_type () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~environment_path
      ~stdin_text:
        "only(users | restrict id = 2 | project phone) ?? \"unknown\" | type\n"
      ()
  in
  expect_stdout_contains stdout_text [ "> string\n" ]

(* Creates [people], with an optional [phone], and inserts Ann with a phone
   number. The [restrict false] keeps the inserted row out of the output, so a
   test that looks for it finds it only in its own query's result. *)
let create_people =
  "[{id: int64, name: string, phone: string?}] key {id} | create people\n\
   {id: 1, name: \"Ann\", phone: \"555-1234\"} | insert into: people | \
   restrict false\n"

let test_optional_attribute_shows_its_type () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~environment_path
      ~stdin_text:(create_people ^ "people | type\n")
      ()
  in
  expect_stdout_contains stdout_text
    [ "[{id: int64, name: string, phone: string?}] key {id}" ]

let test_optional_attribute_prints_its_type_in_the_heading () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~environment_path ~stdin_text:(create_people ^ "people\n") ()
  in
  expect_stdout_contains stdout_text
    [ "{id, name, phone: string?}["; "\"555-1234\"" ]

let test_optional_attribute_compares_with_a_value () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~environment_path
      ~stdin_text:(create_people ^ "people | restrict \"555-1234\" = phone\n")
      ()
  in
  expect_stdout_contains stdout_text [ "\"Ann\"" ]

let test_ordering_an_optional_attribute_reports_an_error () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~environment_path
      ~stdin_text:(create_people ^ "people | restrict phone < \"6\"\n")
      ()
  in
  expect_stdout_contains stdout_text
    [ "restrict: ordering operator `<` is not defined for string?" ]

let test_optional_key_reports_an_error () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~environment_path
      ~stdin_text:"[{id: int64?}] key {id} | create things\n" ()
  in
  expect_stdout_contains stdout_text
    [
      "create: \"things\": key \"id\" is int64?; a stored key can't be optional";
    ]

(* [people] as {!create_people} makes it, plus Bob with no phone. *)
let create_people_with_bob =
  create_people
  ^ "{id: 2, name: \"Bob\", phone: none} | insert into: people | restrict false\n"

let test_none_prints_as_the_keyword () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~environment_path
      ~stdin_text:(create_people_with_bob ^ "people\n")
      ()
  in
  expect_stdout_contains stdout_text [ "(2, \"Bob\", none)" ]

let test_restrict_finds_a_missing_value () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~environment_path
      ~stdin_text:(create_people_with_bob ^ "people | restrict phone = none\n")
      ()
  in
  expect_stdout_contains stdout_text [ "(2, \"Bob\", none)" ];
  expect_stdout_omits stdout_text [ "\"Ann\"" ]

let test_a_missing_value_differs_from_a_value () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~environment_path
      ~stdin_text:
        (create_people_with_bob ^ "people | restrict phone <> \"555-1234\"\n")
      ()
  in
  expect_stdout_contains stdout_text [ "(2, \"Bob\", none)" ];
  expect_stdout_omits stdout_text [ "\"Ann\"" ]

let test_comparing_a_present_attribute_with_none_reports_an_error () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~environment_path
      ~stdin_text:(create_people_with_bob ^ "people | restrict id = none\n")
      ()
  in
  expect_stdout_contains stdout_text
    [
      "restrict: `id` is int64, which is never `none`, so comparing it with \
       `none` is always false";
    ]

let test_the_type_of_none_alone_reports_an_error () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~environment_path ~stdin_text:"{phone: none} | type\n" ()
  in
  expect_stdout_contains stdout_text
    [ "row literal: \"phone\" is `none`, which has no type here" ]

let test_a_literal_with_some_none_has_an_optional_type () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~environment_path
      ~stdin_text:"{id, phone}[(1, none), (2, \"555-1234\")] | type\n" ()
  in
  expect_stdout_contains stdout_text [ "[{id: int64, phone: string?}]" ]

let test_a_literal_with_some_none_inserts_into_an_optional_attribute () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~environment_path
      ~stdin_text:
        (create_people
       ^ "[{id: 2, name: \"Bob\", phone: none}, {id: 3, name: \"Cy\", phone: \
          \"555\"}] | insert into: people\n\
          people\n")
      ()
  in
  expect_stdout_contains stdout_text
    [
      "(1, \"Ann\", \"555-1234\"),\n\
      \  (2, \"Bob\", none),\n\
      \  (3, \"Cy\",  \"555\")";
    ]

let test_a_literal_with_only_none_reports_an_error () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~environment_path ~stdin_text:"{id, phone}[(1, none)]\n" ()
  in
  expect_stdout_contains stdout_text
    [
      "error: relation literal: \"phone\" needs a type in the heading, since \
       every value is none";
    ]

(* Two tables with an optional [x], each with a row where it's missing. They have
   the same number of rows, so a hash join gives its rows in the same order as a
   nested loop: the left side's. *)
let create_optional_pairs =
  "{id, x: int64?}[(1, 7), (2, none), (6, 9)] key {id} | create left_side\n\
   {id, x: int64?}[(3, none), (4, 7), (5, 8)] key {id} | create right_side\n"

let join_output environment_path query =
  run_binary ~environment_path ~stdin_text:(create_optional_pairs ^ query) ()

let test_a_join_on_optional_attributes_matches_a_plain_filter () =
  let joined =
    with_temp_directory @@ fun environment_path ->
    join_output environment_path
      "left_side | join right_side, on: left_side.x = right_side.x\n"
  in
  let filtered =
    with_temp_directory @@ fun environment_path ->
    join_output environment_path
      "left_side | cross right_side | restrict not (left_side.x <> right_side.x)\n"
  in
  expect_stdout_contains joined [ "(1, 7,    4, 7)"; "(2, none, 3, none)" ];
  Alcotest.(check string) "same output" filtered joined

(* The SQL surface, fully wired: launching with [--sql] selects it for the
   session, so [SELECT * FROM users] runs through parse / lower / translate /
   eval against the seeded fixture and prints the same rows the RA surface's
   [users] query does. *)
let test_sql_select_star_prints_fixture_rows () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~extra_flags:[ "--sql" ] ~environment_path
      ~stdin_text:"SELECT * FROM users\n" ()
  in
  expect_stdout_contains stdout_text
    [ "Alice"; "Bob"; "Carol"; "Dave"; "Eve"; "alice@example.com" ];
  (* The SQL surface renders a psql-style table: a dashed rule and a
     trailing row count, not the RA surface's relation-literal form. *)
  expect_stdout_contains stdout_text [ "---"; "(5 rows)" ];
  if contains_substring stdout_text "}[" then
    Alcotest.failf
      "expected the SQL surface to render a table, not a relation literal\n\
       --- stdout ---\n\
       %s"
      stdout_text

(* A SQL query against a missing table reports an error naming [FROM]; the
   session does not crash. *)
let test_sql_select_from_missing_table_reports_error () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~extra_flags:[ "--sql" ] ~environment_path
      ~stdin_text:"SELECT * FROM nonexistent\n" ()
  in
  expect_stdout_contains stdout_text
    [ "error: from: unknown table \"nonexistent\"" ]

(* Makes [people] with the RA surface, then runs [query] against it with the
   SQL surface. *)
let sql_on_people_with_bob environment_path query =
  ignore (run_binary ~environment_path ~stdin_text:create_people_with_bob ());
  run_binary ~extra_flags:[ "--sql" ] ~environment_path ~stdin_text:query ()

let test_sql_selects_an_optional_column () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    sql_on_people_with_bob environment_path "SELECT name, phone FROM people\n"
  in
  expect_stdout_contains stdout_text [ "555-1234"; "Bob"; "(2 rows)" ]

let test_sql_where_on_an_optional_column_reports_an_error () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    sql_on_people_with_bob environment_path
      "SELECT * FROM people WHERE phone <> '555-1234'\n"
  in
  expect_stdout_contains stdout_text
    [
      "error: where: \"phone\" is string?, which may be missing, and SQL's \
       handling of missing values isn't supported yet";
    ];
  expect_stdout_omits stdout_text [ "Bob" ]

(* The message a WHERE that uses an optional column gets, with nothing about
   [??], which SQL can't write. *)
let phone_may_be_missing =
  "error: where: \"phone\" is string?, which may be missing, and SQL's \
   handling of missing values isn't supported yet"

let test_sql_ordering_an_optional_column_gets_the_sql_error () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    sql_on_people_with_bob environment_path
      "SELECT * FROM people WHERE phone < 'x'\n"
  in
  expect_stdout_contains stdout_text [ phone_may_be_missing ];
  expect_stdout_omits stdout_text [ "??" ]

let test_sql_a_bare_optional_column_gets_the_sql_error () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    sql_on_people_with_bob environment_path "SELECT * FROM people WHERE phone\n"
  in
  expect_stdout_contains stdout_text [ phone_may_be_missing ];
  expect_stdout_omits stdout_text [ "??" ]

(* A bare boolean column as the predicate filters rows: [WHERE active] keeps
   only the active users (Alice, Carol, Dave) and drops the inactive ones,
   then renders the three survivors as a psql-style table. *)
let test_sql_where_bare_bool_filters_rows () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~extra_flags:[ "--sql" ] ~environment_path
      ~stdin_text:"SELECT * FROM users WHERE active\n" ()
  in
  expect_stdout_contains stdout_text [ "Alice"; "Carol"; "Dave"; "(3 rows)" ];
  expect_stdout_omits stdout_text [ "Bob"; "Eve" ]

(* A statement runs once a line ends with [;], so one can span lines and the
   next starts after it. *)
let test_sql_statement_spans_lines_until_a_semicolon () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~extra_flags:[ "--sql" ] ~environment_path
      ~stdin_text:
        "SELECT name\nFROM users\nWHERE id = 1;\nSELECT email FROM users;\n"
      ()
  in
  expect_stdout_contains stdout_text
    [ "Alice"; "(1 row)"; "bob@example.com"; "(5 rows)" ];
  expect_stdout_omits stdout_text [ "parse error" ]

(* A comparison predicate against a single-quoted string literal filters to the
   matching row. *)
let test_sql_where_string_comparison_filters_rows () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~extra_flags:[ "--sql" ] ~environment_path
      ~stdin_text:"SELECT * FROM users WHERE name = 'Alice'\n" ()
  in
  expect_stdout_contains stdout_text [ "Alice"; "(1 row)" ];
  expect_stdout_omits stdout_text [ "Bob"; "Carol" ]

(* A non-boolean predicate (a bare int64 column) is rejected by the same
   typecheck path the RA surface uses, printing an [error:] rather than rows. *)
let test_sql_where_non_bool_predicate_reports_error () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~extra_flags:[ "--sql" ] ~environment_path
      ~stdin_text:"SELECT * FROM users WHERE id\n" ()
  in
  expect_stdout_contains stdout_text [ "error:" ]

(* A column-list select narrows the result to the named columns: [name, id]
   keeps both, in that order, and drops [email] and [active] -- so the rows'
   email addresses no longer appear, while every user's name still does. *)
let test_sql_column_list_projects_named_columns () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~extra_flags:[ "--sql" ] ~environment_path
      ~stdin_text:"SELECT name, id FROM users\n" ()
  in
  expect_stdout_contains stdout_text
    [ "Alice"; "Bob"; "Carol"; "Dave"; "Eve"; "(5 rows)" ];
  expect_stdout_omits stdout_text [ "email"; "alice@example.com"; "active" ]

(* Projecting a column the table does not have is rejected by the same
   typecheck path the RA surface uses, naming the select list. *)
let test_sql_unknown_projected_column_reports_error () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~extra_flags:[ "--sql" ] ~environment_path
      ~stdin_text:"SELECT nonexistent FROM users\n" ()
  in
  expect_stdout_contains stdout_text
    [ "error: select: unknown attribute \"nonexistent\"" ]

(* A column the tables don't have in [WHERE] is an error naming [WHERE]. *)
let test_sql_unknown_column_in_where_reports_error () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~extra_flags:[ "--sql" ] ~environment_path
      ~stdin_text:"SELECT * FROM users WHERE nonexistent = 1\n" ()
  in
  expect_stdout_contains stdout_text
    [ "error: where: unknown attribute \"nonexistent\"" ]

(* A column alias renames the column in the result's header. *)
let test_sql_column_alias_renames_the_column () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~extra_flags:[ "--sql" ] ~environment_path
      ~stdin_text:"SELECT name AS customer, email FROM users WHERE id = 1;\n" ()
  in
  expect_stdout_contains stdout_text [ "customer"; "Alice"; "(1 row)" ];
  expect_stdout_omits stdout_text [ " name " ]

(* Renaming a column onto another column in the result is refused, naming the
   select list. *)
let test_sql_column_alias_onto_another_column_is_rejected () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~extra_flags:[ "--sql" ] ~environment_path
      ~stdin_text:"SELECT name AS id, id FROM users;\n" ()
  in
  expect_stdout_contains stdout_text
    [ "error: select: attribute \"users.id\" appears twice" ]

(* Qualified names work in the select list and in [WHERE]: user 2 is Bob. *)
let test_sql_qualified_columns_select_and_filter () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~extra_flags:[ "--sql" ] ~environment_path
      ~stdin_text:"SELECT users.name FROM users WHERE users.id = 2\n" ()
  in
  expect_stdout_contains stdout_text [ "Bob"; "(1 row)" ];
  expect_stdout_omits stdout_text [ "Alice"; "error:" ]

(* A qualifier the table doesn't have is an error, even though the bare name
   exists, so the qualifier isn't being dropped on the way through. *)
let test_sql_wrong_qualifier_reports_error () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~extra_flags:[ "--sql" ] ~environment_path
      ~stdin_text:"SELECT orders.name FROM users\n" ()
  in
  expect_stdout_contains stdout_text [ "error:"; "orders.name" ]

(* Two tables in [FROM], joined in [WHERE], pair each order with its user.
   Dave has no orders, so he doesn't appear. *)
let test_sql_two_tables_joined_in_where () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~extra_flags:[ "--sql" ] ~environment_path
      ~stdin_text:
        "SELECT name, description FROM users, orders WHERE users.id = user_id\n"
      ()
  in
  expect_stdout_contains stdout_text
    [ "Alice"; "Coffee"; "Bagel"; "Eve"; "Cookie"; "(6 rows)" ];
  expect_stdout_omits stdout_text [ "Dave"; "error:" ]

(* Both tables have an [id], so a bare [id] is ambiguous. *)
let test_sql_bare_name_in_both_tables_is_ambiguous () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~extra_flags:[ "--sql" ] ~environment_path
      ~stdin_text:"SELECT id FROM users, orders\n" ()
  in
  expect_stdout_contains stdout_text
    [ "error:"; "ambiguous: \"users.id\" or \"orders.id\"" ]

(* Aliases let a table join itself. The active users are Alice, Carol and
   Dave, so there are three pairs. *)
let test_sql_aliases_allow_a_self_join () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~extra_flags:[ "--sql" ] ~environment_path
      ~stdin_text:
        "SELECT a.name, b.name FROM users a, users b WHERE a.id < b.id AND \
         a.active AND b.active\n"
      ()
  in
  expect_stdout_contains stdout_text [ "Alice"; "Carol"; "Dave"; "(3 rows)" ];
  expect_stdout_omits stdout_text [ "Bob"; "Eve"; "error:" ]

(* Once a table has an alias, only the alias qualifies its columns. *)
let test_sql_alias_hides_the_table_name () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~extra_flags:[ "--sql" ] ~environment_path
      ~stdin_text:"SELECT users.name FROM users u\n" ()
  in
  expect_stdout_contains stdout_text [ "error:"; "users.name" ]

(* Three tables: pairs of orders placed by the same user. Alice placed orders
   1 and 2, and Carol orders 4 and 5. *)
let test_sql_three_tables_join () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~extra_flags:[ "--sql" ] ~environment_path
      ~stdin_text:
        "SELECT name, first.description, second.description FROM users, orders \
         first, orders second WHERE first.user_id = users.id AND \
         second.user_id = users.id AND first.id < second.id\n"
      ()
  in
  expect_stdout_contains stdout_text
    [ "Alice"; "Coffee"; "Bagel"; "Carol"; "Sandwich"; "Cake"; "(2 rows)" ];
  expect_stdout_omits stdout_text [ "error:" ]

(* The same table twice with no aliases is rejected, naming [FROM]: the two
   sides' columns can't be told apart. *)
let test_sql_same_table_twice_without_aliases_is_rejected () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~extra_flags:[ "--sql" ] ~environment_path
      ~stdin_text:"SELECT * FROM users, users\n" ()
  in
  expect_stdout_contains stdout_text
    [ "error: from: both sides have"; "users.id" ]

(* [JOIN ... ON] pairs each order with its user. Dave has no orders, so he
   doesn't appear. *)
let test_sql_join_on_pairs_matching_rows () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~extra_flags:[ "--sql" ] ~environment_path
      ~stdin_text:
        "SELECT name, description FROM users JOIN orders ON users.id = user_id;\n"
      ()
  in
  expect_stdout_contains stdout_text
    [ "Alice"; "Coffee"; "Eve"; "Cookie"; "(6 rows)" ];
  expect_stdout_omits stdout_text [ "Dave"; "error:" ]

(* [CROSS JOIN] pairs every user with every order. *)
let test_sql_cross_join_pairs_every_row () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~extra_flags:[ "--sql" ] ~environment_path
      ~stdin_text:"SELECT name, description FROM users CROSS JOIN orders;\n" ()
  in
  expect_stdout_contains stdout_text [ "Dave"; "Coffee"; "(30 rows)" ]

(* An unknown column in an [ON] condition is an error naming [ON]. *)
let test_sql_unknown_column_in_on_reports_on () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~extra_flags:[ "--sql" ] ~environment_path
      ~stdin_text:"SELECT * FROM users JOIN orders ON nosuch = 1;\n" ()
  in
  expect_stdout_contains stdout_text
    [ "error: on: unknown attribute \"nosuch\"" ]

(* [--help] prints the usage line and exits cleanly, without opening, and so
   creating, the database at the path it was given. *)
let test_help_prints_usage_without_creating_a_database () =
  with_temp_directory @@ fun directory ->
  let environment_path = Filename.concat directory "never-created" in
  let stdout_text =
    run_binary ~extra_flags:[ "--help" ] ~environment_path ~stdin_text:"" ()
  in
  expect_stdout_contains stdout_text [ "usage: "; "--help"; "--sql" ];
  Alcotest.(check bool)
    "no database created" false
    (Sys.file_exists environment_path)

(* A mistyped flag is a usage error, not a database path, so it exits with
   code 2 and creates no database. *)
let test_unknown_flag_exits_without_creating_a_database () =
  with_temp_directory @@ fun directory ->
  let environment_path = Filename.concat directory "never-created" in
  let status, _stdout_text, stderr_text =
    run_binary_to_exit ~extra_flags:[ "--sqll" ] ~environment_path
      ~stdin_text:"" ()
  in
  Alcotest.(check bool) "exit code 2" true (status = Unix.WEXITED 2);
  Alcotest.(check bool)
    "names the flag" true
    (contains_substring stderr_text "dovetail: unknown flag `--sqll`");
  Alcotest.(check bool)
    "no database created" false
    (Sys.file_exists environment_path)

(* [orders.*] keeps every column of [orders], in its order, with the named
   column after them. *)
let test_sql_every_column_of_a_table_keeps_its_columns () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~extra_flags:[ "--sql" ] ~environment_path
      ~stdin_text:
        "SELECT orders.*, name FROM users JOIN orders ON users.id = user_id \
         WHERE orders.id = 1;\n"
      ()
  in
  expect_stdout_contains stdout_text
    [
      "id | user_id | description | amount | name"; "Coffee"; "Alice"; "(1 row)";
    ]

(* [nosuch.*] names no table in [FROM], so it's an error naming [SELECT]. *)
let test_sql_every_column_of_an_unknown_qualifier_reports_select () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~extra_flags:[ "--sql" ] ~environment_path
      ~stdin_text:"SELECT nosuch.* FROM users;\n" ()
  in
  expect_stdout_contains stdout_text
    [ "error: select: `nosuch.*` matches no attribute" ]

(* An unknown table on the right of a [JOIN] is an error naming [JOIN]. *)
let test_sql_unknown_table_in_join_reports_join () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~extra_flags:[ "--sql" ] ~environment_path
      ~stdin_text:"SELECT * FROM users JOIN nosuch ON users.id = 1;\n" ()
  in
  expect_stdout_contains stdout_text [ "error: join: unknown table \"nosuch\"" ]

(* An [ON] condition is refused an optional column, as [WHERE] is, naming
   [ON]. *)
let test_sql_optional_column_in_on_reports_on () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    sql_on_people_with_bob environment_path
      "SELECT * FROM people JOIN people p ON people.phone = p.phone;\n"
  in
  expect_stdout_contains stdout_text
    [
      "error: on: \"people.phone\" is string?, which may be missing, and SQL's \
       handling of missing values isn't supported yet";
    ]

(* Outer joins would need SQL's [NULL], so they're a parse error rather than
   being read as an alias. *)
let test_sql_left_join_is_a_parse_error () =
  with_temp_directory @@ fun environment_path ->
  let stdout_text =
    run_binary ~extra_flags:[ "--sql" ] ~environment_path
      ~stdin_text:
        "SELECT * FROM users LEFT JOIN orders ON users.id = user_id;\n"
      ()
  in
  expect_stdout_contains stdout_text
    [ "parse error: `LEFT JOIN` isn't supported" ]

let test_reopens_an_environment_it_created () =
  with_temp_directory @@ fun environment_path ->
  let create = "{id, name}[(1, \"alice\")] key {id} | create greeters\n" in
  ignore (run_binary ~environment_path ~stdin_text:create ());
  let stdout_text = run_binary ~environment_path ~stdin_text:"greeters\n" () in
  expect_stdout_contains stdout_text [ "alice" ]

(* The fixture's tables are written without a format version, as they were
   before versions were recorded. The environment is closed before the binary
   opens it. *)
let test_rejects_an_incompatible_environment () =
  with_temp_directory @@ fun environment_path ->
  with_environment environment_path Fixture.populate_if_empty;
  let status, stdout_text, stderr_text =
    run_binary_to_exit ~environment_path ~stdin_text:"users\n" ()
  in
  Alcotest.(check bool) "exits with code 1" true (status = Unix.WEXITED 1);
  Alcotest.(check string) "runs no queries" "" stdout_text;
  Alcotest.(check string)
    "error"
    (Printf.sprintf
       "dovetail: database %S: made by an incompatible version of Dovetail; \
        delete it or use a new path\n"
       environment_path)
    stderr_text

let () =
  Alcotest.run "dovetail"
    [
      ( "format version",
        [
          Alcotest.test_case "reopens an environment it created" `Slow
            test_reopens_an_environment_it_created;
          Alcotest.test_case "rejects an incompatible environment" `Slow
            test_rejects_an_incompatible_environment;
        ] );
      ( "binary",
        [
          Alcotest.test_case "users query prints fixture rows to stdout" `Slow
            test_users_query_prints_fixture_rows;
          Alcotest.test_case
            "users join orders prints only matched (user, order) pairs" `Slow
            test_users_join_orders_prints_matched_pairs;
          Alcotest.test_case "an unknown table reports scan:" `Slow
            test_an_unknown_table_reports_scan;
          Alcotest.test_case "where names itself in errors" `Slow
            test_where_names_itself_in_errors;
          Alcotest.test_case "select names itself in errors" `Slow
            test_select_names_itself_in_errors;
          Alcotest.test_case "join names itself in condition errors" `Slow
            test_join_names_itself_in_condition_errors;
          Alcotest.test_case "join names itself in shared attribute errors"
            `Slow test_join_names_itself_in_shared_attribute_errors;
          Alcotest.test_case "[<type> | create <name>] creates the table" `Slow
            test_create_table_empty_form_creates_and_reports;
          Alcotest.test_case
            "[<relation-literal> | create <name>] creates and seeds the table"
            `Slow test_create_table_seeded_form_creates_and_seeds;
          Alcotest.test_case "[drop <name>] drops the table" `Slow
            test_drop_table_leaf_drops_and_reports;
          Alcotest.test_case "the demo users have an optional phone" `Slow
            test_demo_users_have_an_optional_phone;
          Alcotest.test_case "a default replaces a missing value" `Slow
            test_a_default_replaces_a_missing_value;
          Alcotest.test_case "a default for a present value reports an error"
            `Slow test_a_default_for_a_present_value_reports_an_error;
          Alcotest.test_case "ordering an optional attribute suggests a default"
            `Slow test_ordering_an_optional_attribute_suggests_a_default;
          Alcotest.test_case "the type of a default is the default's type" `Slow
            test_the_type_of_a_default_is_the_default's_type;
          Alcotest.test_case "an optional attribute shows its type" `Slow
            test_optional_attribute_shows_its_type;
          Alcotest.test_case
            "an optional attribute prints its type in the heading" `Slow
            test_optional_attribute_prints_its_type_in_the_heading;
          Alcotest.test_case "an optional attribute compares with a value" `Slow
            test_optional_attribute_compares_with_a_value;
          Alcotest.test_case "ordering an optional attribute reports an error"
            `Slow test_ordering_an_optional_attribute_reports_an_error;
          Alcotest.test_case "an optional key reports an error" `Slow
            test_optional_key_reports_an_error;
          Alcotest.test_case "none prints as the keyword" `Slow
            test_none_prints_as_the_keyword;
          Alcotest.test_case "restrict finds a missing value" `Slow
            test_restrict_finds_a_missing_value;
          Alcotest.test_case "a missing value differs from a value" `Slow
            test_a_missing_value_differs_from_a_value;
          Alcotest.test_case
            "comparing a present attribute with none reports an error" `Slow
            test_comparing_a_present_attribute_with_none_reports_an_error;
          Alcotest.test_case "the type of none alone reports an error" `Slow
            test_the_type_of_none_alone_reports_an_error;
          Alcotest.test_case "a literal with some none has an optional type"
            `Slow test_a_literal_with_some_none_has_an_optional_type;
          Alcotest.test_case
            "a literal with some none inserts into an optional attribute" `Slow
            test_a_literal_with_some_none_inserts_into_an_optional_attribute;
          Alcotest.test_case "a literal with only none reports an error" `Slow
            test_a_literal_with_only_none_reports_an_error;
          Alcotest.test_case
            "a join on optional attributes matches a plain filter" `Slow
            test_a_join_on_optional_attributes_matches_a_plain_filter;
          Alcotest.test_case
            "[--sql] SELECT * FROM users prints fixture rows to stdout" `Slow
            test_sql_select_star_prints_fixture_rows;
          Alcotest.test_case "[--sql] SELECT * FROM <missing> reports an error"
            `Slow test_sql_select_from_missing_table_reports_error;
          Alcotest.test_case "[--sql] SELECT shows an optional column" `Slow
            test_sql_selects_an_optional_column;
          Alcotest.test_case
            "[--sql] WHERE on an optional column reports an error" `Slow
            test_sql_where_on_an_optional_column_reports_an_error;
          Alcotest.test_case
            "[--sql] ordering an optional column gets the SQL error" `Slow
            test_sql_ordering_an_optional_column_gets_the_sql_error;
          Alcotest.test_case "[--sql] a bare optional column gets the SQL error"
            `Slow test_sql_a_bare_optional_column_gets_the_sql_error;
          Alcotest.test_case
            "[--sql] SELECT * ... WHERE <bare bool> filters rows" `Slow
            test_sql_where_bare_bool_filters_rows;
          Alcotest.test_case "[--sql] a statement spans lines until a semicolon"
            `Slow test_sql_statement_spans_lines_until_a_semicolon;
          Alcotest.test_case
            "[--sql] SELECT * ... WHERE <string comparison> filters rows" `Slow
            test_sql_where_string_comparison_filters_rows;
          Alcotest.test_case
            "[--sql] SELECT * ... WHERE <non-bool> reports a typecheck error"
            `Slow test_sql_where_non_bool_predicate_reports_error;
          Alcotest.test_case
            "[--sql] SELECT <columns> ... narrows to the named columns" `Slow
            test_sql_column_list_projects_named_columns;
          Alcotest.test_case
            "[--sql] SELECT <unknown column> reports a typecheck error" `Slow
            test_sql_unknown_projected_column_reports_error;
          Alcotest.test_case "[--sql] a column alias renames the column" `Slow
            test_sql_column_alias_renames_the_column;
          Alcotest.test_case
            "[--sql] a column alias onto another column is rejected" `Slow
            test_sql_column_alias_onto_another_column_is_rejected;
          Alcotest.test_case "[--sql] an unknown column in WHERE reports where:"
            `Slow test_sql_unknown_column_in_where_reports_error;
          Alcotest.test_case
            "[--sql] qualified columns work in SELECT and WHERE" `Slow
            test_sql_qualified_columns_select_and_filter;
          Alcotest.test_case "[--sql] a wrong qualifier reports an error" `Slow
            test_sql_wrong_qualifier_reports_error;
          Alcotest.test_case "[--sql] two tables in FROM join in WHERE" `Slow
            test_sql_two_tables_joined_in_where;
          Alcotest.test_case "[--sql] a bare name both tables have is ambiguous"
            `Slow test_sql_bare_name_in_both_tables_is_ambiguous;
          Alcotest.test_case "[--sql] aliases allow a self-join" `Slow
            test_sql_aliases_allow_a_self_join;
          Alcotest.test_case "[--sql] an alias hides the table's own name" `Slow
            test_sql_alias_hides_the_table_name;
          Alcotest.test_case "[--sql] three tables join in WHERE" `Slow
            test_sql_three_tables_join;
          Alcotest.test_case
            "[--sql] the same table twice without aliases is rejected" `Slow
            test_sql_same_table_twice_without_aliases_is_rejected;
          Alcotest.test_case "[--sql] JOIN ... ON pairs matching rows" `Slow
            test_sql_join_on_pairs_matching_rows;
          Alcotest.test_case "[--sql] CROSS JOIN pairs every row" `Slow
            test_sql_cross_join_pairs_every_row;
          Alcotest.test_case "[--sql] an unknown column in ON reports on:" `Slow
            test_sql_unknown_column_in_on_reports_on;
          Alcotest.test_case "[--sql] an unknown table in JOIN reports join:"
            `Slow test_sql_unknown_table_in_join_reports_join;
          Alcotest.test_case "an unknown flag exits without creating a database"
            `Slow test_unknown_flag_exits_without_creating_a_database;
          Alcotest.test_case "--help prints usage without creating a database"
            `Slow test_help_prints_usage_without_creating_a_database;
          Alcotest.test_case "[--sql] table.* keeps the table's columns" `Slow
            test_sql_every_column_of_a_table_keeps_its_columns;
          Alcotest.test_case "[--sql] an unknown qualifier's .* reports select:"
            `Slow test_sql_every_column_of_an_unknown_qualifier_reports_select;
          Alcotest.test_case "[--sql] an optional column in ON reports on:"
            `Slow test_sql_optional_column_in_on_reports_on;
          Alcotest.test_case "[--sql] LEFT JOIN is a parse error" `Slow
            test_sql_left_join_is_a_parse_error;
        ] );
    ]
