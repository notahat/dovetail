(** Tests for [Repl]. *)

open Dovetail_frontend
open Test_helpers

(** Run the REPL against a populated environment with [lines] as input,
    capturing all formatter output as a string. [show_logical] and
    [show_physical] default to [false], matching the binary's defaults, and
    [surface] defaults to the REPL's own default. *)
let run_with_input ?(show_logical = false) ?(show_physical = false) ?surface
    lines =
  with_fixture_environment @@ fun environment ->
  with_captured_formatter @@ fun formatter ->
  Repl.run ~show_logical ~show_physical ?surface environment
    ~read_line:(read_line_from_list ~output:formatter lines)
    ~output:formatter

let check_contains label output expected =
  if not (contains_substring output expected) then
    Alcotest.failf "%s: expected output to contain %S\n--- output ---\n%s" label
      expected output

let test_eof_alone_exits_after_one_prompt () =
  let output = run_with_input [] in
  Alcotest.(check string) "single prompt" "> " output

let test_passes_the_surface_prompt_to_read_line () =
  let prompts = ref [] in
  let read_line ~prompt =
    prompts := prompt :: !prompts;
    Repl.End_of_input
  in
  with_fixture_environment (fun environment ->
      Repl.run ~surface:`Sql environment ~read_line ~output:Format.str_formatter);
  Alcotest.(check (list string)) "prompts received" [ "sql> " ] !prompts

let test_blank_line_separates_each_response_from_the_next_prompt () =
  let output = run_with_input [ "users | restrict id = 1"; "nonexistent" ] in
  check_contains "after a result" output "] key {id}\n\n> ";
  Alcotest.(check bool)
    "after an error" true
    (String.ends_with ~suffix:"\n\n> " output)

let test_blank_lines_are_skipped_without_error () =
  let output = run_with_input [ ""; "   "; "users" ] in
  Alcotest.(check bool)
    "no parse error from blank input" false
    (contains_substring output "parse error");
  check_contains "blank lines tolerated" output "Alice"

let test_show_physical_defaults_off_omits_plan () =
  let output = run_with_input [ "users" ] in
  Alcotest.(check bool)
    "no Full_scan in default output" false
    (contains_substring output "Full_scan")

let test_show_logical_defaults_off_omits_plan () =
  let output = run_with_input [ "users" ] in
  Alcotest.(check bool)
    "no Scan( in default output" false
    (contains_substring output "Scan(")

let test_show_logical_prints_plan_before_results () =
  let output =
    run_with_input ~show_logical:true [ "users | restrict active" ]
  in
  check_contains "logical header line" output "Restrict(active)";
  check_contains "logical input line" output "Scan(users)";
  let plan_position = String.index output 'R' (* opening "Restrict" *) in
  let row_position =
    let rec search position =
      if position >= String.length output - 5 then String.length output
      else if String.sub output position 5 = "Alice" then position
      else search (position + 1)
    in
    search 0
  in
  Alcotest.(check bool)
    "logical plan precedes the result rows" true
    (plan_position < row_position)

let test_both_show_flags_print_logical_then_physical () =
  (* [restrict active] keeps Restrict/Filter separate (no Key_lookup fold),
     so the logical and physical plans render distinguishable header lines.
     Asserting Restrict appears before Filter pins down the ordering: the
     REPL prints logical (pipeline-direction first) before physical. *)
  let output =
    run_with_input ~show_logical:true ~show_physical:true
      [ "users | restrict active" ]
  in
  check_contains "logical header present" output "Restrict(active)";
  check_contains "physical header present" output "Filter(active)";
  let logical_position =
    let rec search position =
      if position >= String.length output - 8 then String.length output
      else if String.sub output position 8 = "Restrict" then position
      else search (position + 1)
    in
    search 0
  in
  let physical_position =
    let rec search position =
      if position >= String.length output - 6 then String.length output
      else if String.sub output position 6 = "Filter" then position
      else search (position + 1)
    in
    search 0
  in
  Alcotest.(check bool)
    "logical plan precedes physical plan" true
    (logical_position < physical_position)

let test_show_physical_prints_plan_before_results () =
  (* [restrict active] stays as Filter(Full_scan) -- a predicate that
     doesn't fold to Key_lookup, so the printed plan has two lines and
     this test can check both the header and the indented input. *)
  let output =
    run_with_input ~show_physical:true [ "users | restrict active" ]
  in
  check_contains "plan header line" output "Filter(active)";
  check_contains "plan input line" output "Full_scan(users)";
  (* The plan prints before the result table; assert ordering by checking
     that "Full_scan" appears before the first row's name in the captured
     output. *)
  let plan_position = String.index output 'F' (* opening "Full_scan" *) in
  let row_position =
    let rec search position =
      if position >= String.length output - 5 then String.length output
      else if String.sub output position 5 = "Alice" then position
      else search (position + 1)
    in
    search 0
  in
  Alcotest.(check bool)
    "plan precedes the result rows" true
    (plan_position < row_position)

let test_simplifies_the_plan_before_translating_it () =
  let output =
    run_with_input ~show_physical:true
      [ "users | restrict active | restrict id = 1" ]
  in
  check_contains "merged restricts use a key lookup" output
    "Filter(active)\n  Key_lookup(users, key=1)\n"

let test_show_physical_prints_work_counts_after_results () =
  let output =
    run_with_input ~show_physical:true [ "users | restrict active" ]
  in
  check_contains "counts follow the result" output
    "] key {id}\n\n\
     == Work counts ==\n\
     rows scanned: 5, key lookups: 0, row pairs: 0\n\n\
     > "

let test_show_flags_put_each_part_under_a_section_title () =
  let check_output label ~show_logical ~show_physical expected =
    Alcotest.(check string)
      label expected
      (run_with_input ~show_logical ~show_physical [ "1" ])
  in
  let logical_plan = "== Logical plan ==\nExpression(1)\n\n" in
  let physical_plan = "== Physical plan ==\nExpression(1)\n\n" in
  let result = "== Result ==\n1\n\n" in
  let work_counts =
    "== Work counts ==\nrows scanned: 0, key lookups: 0, row pairs: 0\n\n"
  in
  check_output "both flags" ~show_logical:true ~show_physical:true
    ("> " ^ logical_plan ^ physical_plan ^ result ^ work_counts ^ "> ");
  check_output "only show-logical" ~show_logical:true ~show_physical:false
    ("> " ^ logical_plan ^ result ^ "> ");
  check_output "only show-physical" ~show_logical:false ~show_physical:true
    ("> " ^ physical_plan ^ result ^ work_counts ^ "> ");
  check_output "neither flag" ~show_logical:false ~show_physical:false
    "> 1\n\n> "

let test_only_section_titles_are_styled () =
  let output =
    with_fixture_environment @@ fun environment ->
    with_captured_formatter @@ fun formatter ->
    Section_title.enable_styling formatter;
    Repl.run ~show_logical:true environment
      ~read_line:(read_line_from_list ~output:formatter [ "1" ])
      ~output:formatter
  in
  Alcotest.(check string)
    "styled section titles, plain plan and result"
    "> \027[1;36m== Logical plan ==\027[0m\n\
     Expression(1)\n\n\
     \027[1;36m== Result ==\027[0m\n\
     1\n\n\
     > "
    output

let test_blank_line_separates_the_logical_plan_from_an_error () =
  Alcotest.(check string)
    "no result section title"
    "> == Logical plan ==\n\
     Restrict(nope)\n\
    \  Scan(users)\n\n\
     error: restrict: unknown attribute \"nope\"\n\n\
     > "
    (run_with_input ~show_logical:true [ "users | restrict nope" ])

let test_show_physical_defaults_off_omits_work_counts () =
  let output = run_with_input [ "users" ] in
  Alcotest.(check bool)
    "no counts in default output" false
    (contains_substring output "rows scanned")

(* Insert matches attributes by bare name, so a join whose sides both have an
   [id] is ambiguous. The error names the repeated name. *)
let test_insert_from_join_with_a_repeated_name_is_rejected () =
  let output =
    run_with_input
      [
        "users | join orders, on: users.id = orders.user_id | insert into: \
         orders";
      ]
  in
  check_contains "rejects the repeated name" output
    "error: insert: into \"orders\": two attributes named \"id\"; project or \
     rename one"

(* A row literal is not a relation, so [restrict] rejects it with an error
   rather than crashing the REPL. *)
let test_restrict_over_row_literal_reports_error_and_continues () =
  let output = run_with_input [ "{id: 1} | restrict id = 1"; "users" ] in
  check_contains "rejects the row input" output
    "error: restrict: expected a relation, got a row; wrap it in `[ ]` to make \
     a one-row relation";
  check_contains "loop continues after the error" output "Alice"

(* A join lowers to a cross product, so a row piped into [join] is reported
   by the cross product, under [join]'s name, rather than crashing the REPL. *)
let test_join_over_row_literal_reports_error_and_continues () =
  let output =
    run_with_input [ "{id: 1} | join orders, on: orders.user_id = id"; "users" ]
  in
  check_contains "rejects the row input" output
    "error: join: expected a relation, got a row; wrap it in `[ ]` to make a \
     one-row relation";
  check_contains "loop continues after the error" output "Alice"

(* A row literal is not a relation, so [create] rejects it as a seed, naming
   the user-facing operator rather than an internal one. *)
let test_create_table_from_row_literal_reports_error_and_continues () =
  let output = run_with_input [ "{id: 1} | create widgets"; "users" ] in
  check_contains "rejects the row input" output
    "error: create: \"widgets\": expected a relation, got a row; wrap it in `[ \
     ]` to make a one-row relation";
  check_contains "loop continues after the error" output "Alice"

(* The full join | project | insert into chain: the sink matches the
   projected attributes to the target's by bare name, so their qualifiers don't
   get in the way. The test creates an empty target table inside the same
   REPL session, runs the chain, and checks that the printed result
   has the join's last matched pair. *)
let test_join_then_project_inserts_by_bare_name () =
  let output =
    run_with_input
      [
        "[{id: int64, user_id: int64}] key {id} | create joined";
        "users | join orders, on: users.id = orders.user_id | project \
         orders.id, orders.user_id | insert into: joined";
      ]
  in
  check_contains "the result has the last matched pair" output "(6, 5)\n]"

(* The unknown-table error path: dropping an unseeded table raises in
   [Eval], the REPL catches it via its generic error guard, prints the
   failure with the [drop: ...: unknown table] prefix, and
   continues so the follow-up query still executes. *)
let test_drop_nonexistent_table_reports_error_and_continues () =
  let output = run_with_input [ "drop nonexistent"; "tables" ] in
  check_contains "unknown-table error" output
    "drop: \"nonexistent\": unknown table";
  check_contains "loop continues after drop error" output "(\"users\")";
  check_contains "loop continues after drop error" output "(\"orders\")"

(* A relation literal whose row supplies the wrong number of values fails
   during lowering, not parsing. The REPL catches that validation failure,
   reports it as [error: ...], and keeps looping, so the follow-up query
   still runs -- a recoverable error, not a fatal one. *)
let test_relation_literal_arity_mismatch_reports_error_and_continues () =
  let output = run_with_input [ "{id: int64, name: string}[(1)]"; "users" ] in
  check_contains "arity error reported with the error prefix" output
    "error: relation literal: expected 2 values per row, got 1";
  check_contains "loop continues after the lowering error" output "Alice"

(* The SQL surface runs end-to-end in-process: a [~surface:`Sql] session
   parses [SELECT * FROM users] with the SQL parser, lowers it to the same
   logical Scan the RA surface produces, and prints the fixture rows. This
   is the first place SQL runs through the full pipeline. *)
let test_sql_select_star_prints_all_five_rows () =
  let output = run_with_input ~surface:`Sql [ "SELECT * FROM users" ] in
  List.iter
    (fun name -> check_contains "sql select" output name)
    [ "Alice"; "Bob"; "Carol"; "Dave"; "Eve" ];
  check_contains "sql select" output "alice@example.com"

(* The SQL surface renders results as a psql-style table rather than an RA
   relation literal: bare-name headers, a dashed rule, and a trailing row
   count, with cell values shown bare (no [email = "..."] binding form). *)
let test_sql_select_star_renders_psql_table () =
  let output = run_with_input ~surface:`Sql [ "SELECT * FROM users" ] in
  check_contains "bare-name header" output "email";
  check_contains "dashed rule" output "---";
  check_contains "row-count footer" output "(5 rows)";
  Alcotest.(check bool)
    "not an RA relation literal" false
    (contains_substring output "}[");
  Alcotest.(check bool)
    "cells are bare, not name = value bindings" false
    (contains_substring output "email = ")

(* The SQL session prompts with [sql> ] so transcripts show which surface
   is live; the RA session keeps [> ]. *)
let test_sql_session_uses_the_sql_prompt () =
  let output = run_with_input ~surface:`Sql [] in
  Alcotest.(check string) "sql prompt" "sql> " output

let test_ra_session_keeps_the_default_prompt () =
  let output = run_with_input ~surface:`Ra [] in
  Alcotest.(check string) "ra prompt" "> " output

(* A SQL parse failure lands in the same [parse error:] channel the RA
   surface uses, and the loop continues so the next line still runs. *)
let test_sql_parse_error_continues_loop () =
  let output =
    run_with_input ~surface:`Sql
      [ "SELECT FROM users;"; "SELECT * FROM users;" ]
  in
  check_contains "sql parse error" output "parse error";
  check_contains "loop continues after sql parse error" output "Alice"

let test_sql_parse_error_points_at_the_failing_column () =
  let output = run_with_input ~surface:`Sql [ "SELECT * users;" ] in
  check_contains "pointer" output
    "parse error: expected `FROM`\n  SELECT * users;\n           ^\n"

(* A SQL query against a missing table reaches eval and reports the same
   [error:] the RA surface would, then the loop continues. *)
let test_sql_eval_error_continues_loop () =
  let output =
    run_with_input ~surface:`Sql
      [ "SELECT * FROM nonexistent;"; "SELECT * FROM users;" ]
  in
  check_contains "sql eval error" output "error:";
  check_contains "loop continues after sql eval error" output "Alice"

let test_table_name_prints_all_five_rows () =
  let output = run_with_input [ "users" ] in
  List.iter
    (fun name -> check_contains "users query" output name)
    [ "Alice"; "Bob"; "Carol"; "Dave"; "Eve" ]

let test_prints_a_relation_as_a_literal () =
  let output = run_with_input [ "users" ] in
  check_contains "relation literal" output
    "{id, name, email, active}[\n  (1, \"Alice\", \"alice@example.com\", true),"

let test_prints_an_empty_relation_with_types () =
  let output = run_with_input [ "users | restrict id > 99" ] in
  check_contains "empty relation" output
    "{id: int64, name: string, email: string, active: bool}[] key {id}"

let test_parse_error_continues_loop () =
  let output = run_with_input [ "1users"; "users" ] in
  check_contains "parse error" output "parse error";
  check_contains "loop continues afterparse error" output "Alice"

let test_reports_typecheck_errors_that_used_to_crash () =
  let output =
    run_with_input
      [
        "users | project nosuch | restrict id = 1";
        "users | project id, name as id | restrict users.id = 1";
        "users | cross({x: 1})";
        "users";
      ]
  in
  check_contains "unknown projected attribute" output
    "error: project: unknown attribute \"nosuch\"";
  check_contains "duplicate projected attribute" output
    "error: project: attribute \"users.id\" appears twice";
  check_contains "row on the right of cross" output
    "error: cross: expected a relation, got a row; wrap it in `[ ]` to make a \
     one-row relation";
  check_contains "loop continues" output "Alice"

let test_parse_error_shows_the_message_after_the_prefix () =
  let output = run_with_input [ "cross(users, and)" ] in
  check_contains "parse error message" output
    "parse error: `and` is a reserved word"

let test_let_is_reserved () =
  let check_is_reserved query =
    check_contains query (run_with_input [ query ])
      "parse error: `let` is a reserved word"
  in
  check_is_reserved "let recent = 1";
  check_is_reserved "{let: 1}";
  check_is_reserved "[{id: int64}] key {id} | create(let)"

let test_parse_error_points_at_the_failing_column () =
  let output = run_with_input [ "users | project (id" ] in
  check_contains "pointer" output
    "parse error: expected `)`\n  users | project (id\n                     ^\n"

(* Run the RA REPL with [inputs] as what successive reads return, then
   [End_of_input], capturing the transcript. *)
let run_with_reads inputs =
  with_fixture_environment @@ fun environment ->
  with_captured_formatter @@ fun formatter ->
  let remaining = ref inputs in
  let read_line ~prompt : Repl.input =
    Format.fprintf formatter "%s@?" prompt;
    match !remaining with
    | [] -> End_of_input
    | input :: rest ->
        remaining := rest;
        input
  in
  Repl.run environment ~read_line ~output:formatter

let test_continues_a_query_after_a_trailing_pipe () =
  let output = run_with_input [ "users |"; "restrict id = 1" ] in
  check_contains "continued query" output
    "> .. {id, name, email, active}[\n  (1, \"Alice\""

let test_continues_a_query_while_a_bracket_is_open () =
  let output = run_with_input [ "cross(users,"; ""; "orders)" ] in
  check_contains "continued call" output "> .. .. {users.id, ";
  Alcotest.(check bool)
    "no parse error" false
    (contains_substring output "parse error")

let test_an_interrupt_drops_the_partial_query () =
  let output =
    run_with_reads [ Line "users |"; Interrupted; Line "orders | type" ]
  in
  Alcotest.(check string)
    "transcript"
    "> .. > [{id: int64, user_id: int64, description: string, amount: int64}] \
     key {id}\n\n\
     > "
    output

let test_end_of_input_mid_query_reports_a_parse_error () =
  let output = run_with_input [ "users |" ] in
  Alcotest.(check string)
    "transcript" "> .. parse error: expected a name\n  users |\n         ^\n\n"
    output

let test_a_parse_error_points_into_a_later_line () =
  let output = run_with_input [ "users |"; "project (id" ] in
  check_contains "pointer" output
    "parse error: expected `)`\n  project (id\n             ^\n"

(* The queries [Repl.run] records when given [inputs] as successive reads. *)
let record_queries inputs =
  let recorded = ref [] in
  with_fixture_environment (fun environment ->
      let remaining = ref inputs in
      let read_line ~prompt:_ : Repl.input =
        match !remaining with
        | [] -> End_of_input
        | input :: rest ->
            remaining := rest;
            input
      in
      Repl.run environment ~read_line
        ~record_query:(fun query -> recorded := query :: !recorded)
        ~output:(Format.make_formatter (fun _ _ _ -> ()) ignore));
  List.rev !recorded

let test_records_each_query_once () =
  Alcotest.(check (list string))
    "recorded"
    [ "users"; "users |\nproject name" ]
    (record_queries [ Line "users"; Line "users |"; Line "project name" ])

let test_records_a_query_that_fails () =
  Alcotest.(check (list string))
    "recorded" [ "users | bogus" ]
    (record_queries [ Line "users | bogus" ])

let test_doesnt_record_blank_lines_or_abandoned_queries () =
  Alcotest.(check (list string))
    "recorded" []
    (record_queries [ Line "  "; Interrupted; Line "users |"; Interrupted ])

let test_continues_a_sql_statement_until_a_semicolon () =
  let output =
    run_with_input ~surface:`Sql
      [
        "SELECT name"; "FROM users"; "WHERE id = 1;"; "SELECT email FROM users;";
      ]
  in
  check_contains "continued statement" output "sql> .. .. ";
  check_contains "first statement's result" output "Alice";
  check_contains "second statement's result" output "bob@example.com"

let test_end_of_input_runs_an_unfinished_sql_statement () =
  let output = run_with_input ~surface:`Sql [ "SELECT name FROM users" ] in
  check_contains "result" output "Alice"

let test_cross_call_prints_combined_rows () =
  let output = run_with_input [ "cross(users, orders)" ] in
  check_contains "cross heading" output
    "{users.id, name, email, active, orders.id, user_id, description, amount}[";
  check_contains "cross row" output
    "(1, \"Alice\", \"alice@example.com\", true,  1, 1, \"Coffee\",   5)"

let test_self_cross_product_reports_error () =
  let output = run_with_input [ "cross(users, users)" ] in
  check_contains "self cross product" output
    "error: cross: both sides have \"users.id\", \"users.name\", \
     \"users.email\", \"users.active\"; use `as` to give one side another \
     qualifier"

let test_self_join_with_as_pairs_rows () =
  let output =
    run_with_input
      [
        "join(users, users as other, on: users.id = other.id) | project \
         users.name, other.email";
      ]
  in
  check_contains "self join row" output "(\"Alice\", \"alice@example.com\")"

let test_exists_keeps_rows_with_a_match () =
  let output =
    run_with_input
      [ "users | restrict exists(orders | restrict user_id = users.id)" ]
  in
  check_contains "keeps Alice" output "Alice";
  check_contains "keeps Eve" output "Eve";
  Alcotest.(check bool) "drops Dave" false (contains_substring output "Dave")

let test_not_exists_keeps_rows_without_a_match () =
  let output =
    run_with_input
      [ "users | restrict not exists(orders | restrict user_id = users.id)" ]
  in
  check_contains "keeps Dave" output "Dave";
  Alcotest.(check bool) "drops Alice" false (contains_substring output "Alice")

let test_exists_asks_to_qualify_an_enclosing_attribute () =
  let output =
    run_with_input
      [ "users | restrict exists(orders | restrict email = \"x\")" ]
  in
  check_contains "qualify hint" output
    "error: restrict: unknown attribute \"email\"; qualify it to refer to an \
     enclosing row"

let test_exists_rejects_a_subquery_that_writes () =
  let output = run_with_input [ "users | restrict exists(drop(orders))" ] in
  check_contains "write in a subquery" output
    "error: exists: a subquery can't insert, create or drop"

let test_in_keeps_rows_whose_value_is_in_the_subquery () =
  let output =
    run_with_input
      [ "users | restrict id in (orders | project user_id) | project name" ]
  in
  check_contains "keeps Alice" output "\"Alice\"";
  Alcotest.(check bool) "drops Dave" false (contains_substring output "Dave")

let test_in_reports_a_subquery_with_several_attributes () =
  let output = run_with_input [ "users | restrict id in orders" ] in
  check_contains "attribute count" output
    "error: in: expected a subquery with one attribute, got 4"

let test_only_compares_with_the_single_value_of_a_subquery () =
  let output =
    run_with_input
      [
        "users | restrict id = only(orders | restrict description = \"Tea\" | \
         project user_id) | project name";
      ]
  in
  check_contains "keeps Bob" output "\"Bob\"";
  Alcotest.(check bool) "drops Alice" false (contains_substring output "Alice")

let test_only_reports_a_subquery_with_several_rows () =
  let output =
    run_with_input
      [
        "users | restrict id = only(orders | restrict user_id = 1 | project id)";
      ]
  in
  check_contains "row count" output "only: expected one row, got 2"

let test_prints_the_value_of_a_comparison () =
  let output = run_with_input [ "1 < 2" ] in
  check_contains "the comparison holds" output "true"

let test_prints_the_value_of_only () =
  let output =
    run_with_input [ "only(users | restrict id = 2 | project name)" ]
  in
  check_contains "Bob's name" output "\"Bob\""

let test_type_of_an_expression_is_its_scalar_type () =
  let output = run_with_input [ "1 = 1 | type" ] in
  check_contains "bool" output "bool"

let test_reports_an_attribute_in_a_whole_query_expression () =
  let output = run_with_input [ "x = 1" ] in
  check_contains "nothing in scope" output
    "error: expression: unknown attribute \"x\""

let test_restrict_on_an_equality_within_one_side_of_a_cross () =
  let output =
    run_with_input
      [ "cross(users, orders) | restrict orders.id = orders.user_id" ]
  in
  check_contains "order 1 belongs to user 1" output "\"Coffee\"";
  Alcotest.(check bool) "no error" false (contains_substring output "error:")

let test_exists_joins_against_an_enclosing_row () =
  let output =
    run_with_input
      [
        "users | restrict exists(cross(orders, users as other) | restrict \
         orders.id = users.id) | project name";
      ]
  in
  check_contains "every user has an order with their id" output "\"Dave\"";
  Alcotest.(check bool) "no error" false (contains_substring output "error:")

let test_pipe_prints_combined_rows () =
  let output = run_with_input [ "users | cross(orders)" ] in
  check_contains "pipe heading" output "description, amount}[";
  check_contains "pipe row" output
    "(1, \"Alice\", \"alice@example.com\", true,  1, 1, \"Coffee\",   5)"

let test_restrict_keeps_only_matching_rows () =
  let output = run_with_input [ "users | restrict(users.id <= 2)" ] in
  check_contains "restrict keeps Alice" output "Alice";
  check_contains "restrict keeps Bob" output "Bob";
  Alcotest.(check bool)
    "restrict drops Carol" false
    (contains_substring output "Carol")

let test_restrict_compares_with_a_bool_literal () =
  let output = run_with_input [ "users | restrict(active = false)" ] in
  check_contains "keeps Bob" output "Bob";
  check_contains "keeps Eve" output "Eve";
  Alcotest.(check bool) "drops Alice" false (contains_substring output "Alice")

let test_restrict_combines_conditions () =
  let output =
    run_with_input
      [ "users | restrict((id = 1 or id = 2) and not (name = \"Bob\"))" ]
  in
  check_contains "keeps Alice" output "Alice";
  Alcotest.(check bool) "drops Bob" false (contains_substring output "Bob");
  Alcotest.(check bool) "drops Carol" false (contains_substring output "Carol")

let test_restrict_reports_a_comparison_type_mismatch () =
  let output = run_with_input [ "users | restrict(name = 1)" ] in
  check_contains "comparison type mismatch" output
    "error: restrict: can't compare `name` (string) with `1` (int64)"

let test_runs_stages_without_parentheses () =
  let output =
    run_with_input
      [
        "users | restrict id <= 2 | cross orders | restrict users.id = \
         orders.user_id";
      ]
  in
  check_contains "Alice's order" output "Coffee";
  check_contains "Bob's order" output "Tea";
  Alcotest.(check bool) "drops Carol" false (contains_substring output "Carol")

let test_project_keeps_only_the_named_attributes () =
  let output = run_with_input [ "users | project name, users.id" ] in
  check_contains "projected heading" output "{name, id}[";
  check_contains "projected row" output "(\"Alice\", 1)";
  Alcotest.(check bool)
    "drops email" false
    (contains_substring output "alice@example.com")

let test_join_keeps_matching_pairs () =
  let output =
    run_with_input
      [
        "users | join orders, on: users.id = orders.user_id | project name, \
         description";
      ]
  in
  check_contains "Alice's order" output "(\"Alice\", \"Coffee\")";
  Alcotest.(check bool)
    "drops mismatched pairs" false
    (contains_substring output "(\"Bob\", \"Coffee\")")

let test_type_prints_the_relation_type () =
  let output = run_with_input [ "users | project name | type" ] in
  check_contains "relation type" output "[{name: string}]"

let test_prints_a_row_literal_as_written () =
  let row = "{id: 1, name: \"Alice\", active: true}" in
  let output = run_with_input [ row ] in
  check_contains "row round trip" output ("> " ^ row)

let test_type_of_a_row_is_a_row_type () =
  let output = run_with_input [ "{id: 1} | type" ] in
  check_contains "row type" output "{id: int64}"

let test_prints_named_rows_as_a_positional_relation () =
  let output =
    run_with_input [ "[{id: 1, name: \"Alice\"}, {name: \"Bob\", id: 2}]" ]
  in
  check_contains "positional relation" output
    "{id, name}[\n  (1, \"Alice\"),\n  (2, \"Bob\")\n]"

let test_restricts_a_relation_literal () =
  let output =
    run_with_input [ "[{id: 1}, {id: 2}, {id: 3}] | restrict id >= 2" ]
  in
  check_contains "kept rows" output "{id}[\n  (2),\n  (3)\n]"

let test_reports_a_type_mismatch_between_rows () =
  let output = run_with_input [ "[{id: 1}, {id: \"two\"}]" ] in
  check_contains "type mismatch" output
    "error: relation literal: row 1: attribute \"id\" expects int64, got string"

let test_prints_a_positional_relation_with_its_key () =
  let output =
    run_with_input [ "{id, name}[(1, \"Alice\"), (2, \"Bob\")] key {id}" ]
  in
  check_contains "positional relation" output
    "{id, name}[\n  (1, \"Alice\"),\n  (2, \"Bob\")\n] key {id}"

(* The text of the first result in a REPL session's [output]: everything
   between the first prompt and the blank line before the next. *)
let first_result output =
  let prompt = "> " in
  let start = String.length prompt in
  let rec find_end index =
    if String.sub output index (String.length "\n\n> ") = "\n\n> " then index
    else find_end (index + 1)
  in
  String.sub output start (find_end start - start)

let test_reads_back_a_printed_relation () =
  let printed = first_result (run_with_input [ "users" ]) in
  let as_one_line =
    String.map (function '\n' -> ' ' | other -> other) printed
  in
  let reprinted = first_result (run_with_input [ as_one_line ]) in
  Alcotest.(check string) "round trip" printed reprinted

let test_reads_back_a_printed_empty_relation () =
  let printed = first_result (run_with_input [ "users | restrict id > 99" ]) in
  let reprinted = first_result (run_with_input [ printed ]) in
  Alcotest.(check string) "round trip" printed reprinted

let test_reads_back_a_printed_relation_type () =
  let printed = first_result (run_with_input [ "users | type" ]) in
  let reprinted = first_result (run_with_input [ printed ]) in
  Alcotest.(check string) "round trip" printed reprinted

let test_reads_back_a_printed_row_type () =
  let printed =
    first_result (run_with_input [ "{id: 1, name: \"Alice\"} | type" ])
  in
  let reprinted = first_result (run_with_input [ printed ]) in
  Alcotest.(check string) "round trip" printed reprinted

let test_checks_values_against_declared_types () =
  let output = run_with_input [ "{id: string}[(\"a\"), (2)]" ] in
  check_contains "declared type mismatch" output
    "error: relation literal: row 1: attribute \"id\" expects string, got int64"

let test_rejects_a_repeated_key_value () =
  let output =
    run_with_input [ "{id, name}[(1, \"a\"), (1, \"b\")] key {id}" ]
  in
  check_contains "repeated key" output
    "error: relation literal: more than one row has id = 1"

let test_reads_back_a_type_with_a_qualified_key () =
  let relation_type = "[{authors.id: int64, books.id: int64}] key {books.id}" in
  Alcotest.(check string)
    "round trip" relation_type
    (first_result (run_with_input [ relation_type ]))

let test_reads_back_a_relation_with_a_qualified_key () =
  let relation = "{a.id, b.id}[\n  (1, 2)\n] key {a.id}" in
  Alcotest.(check string)
    "round trip" relation
    (first_result (run_with_input [ "{a.id, b.id}[(1, 2)] key {a.id}" ]))

let test_checks_a_qualified_key_for_repeated_values () =
  let output =
    run_with_input
      [
        "{a.id, b.id}[(1, 2), (1, 3)] key {b.id}";
        "{a.id, b.id}[(1, 2), (3, 2)] key {b.id}";
      ]
  in
  check_contains "repeats outside the key are allowed" output
    "{a.id, b.id}[\n  (1, 2),\n  (1, 3)\n] key {b.id}";
  check_contains "repeated key" output
    "error: relation literal: more than one row has b.id = 2"

let test_project_drops_a_key_whose_name_another_attribute_shares () =
  let output =
    run_with_input [ "{a.id, b.id}[(1, 2)] key {a.id} | project b.id | type" ]
  in
  check_contains "no key" output "[{id: int64}]"

let test_project_keeps_a_qualified_key () =
  let output =
    run_with_input
      [ "{a.id, b.id}[(1, 2)] key {b.id} | project b.id, a.id | type" ]
  in
  check_contains "key kept" output "[{b.id: int64, a.id: int64}] key {b.id}"

let test_as_keeps_the_key () =
  let output = run_with_input [ "(users as u) | project id | type" ] in
  check_contains "key kept" output "[{id: int64}] key {id}"

let test_create_from_a_requalified_relation_keeps_the_key () =
  let output =
    run_with_input [ "(users as u) | create archive"; "archive | type" ]
  in
  check_contains "key kept" output
    "[{id: int64, name: string, email: string, active: bool}] key {id}"

(* The relation holding only order 9, as the REPL prints it. *)
let pretzel_result =
  "{id, user_id, description, amount}[\n  (9, 1, \"Pretzel\", 4)\n] key {id}"

(* The insert prints the row it wrote, and a later read in the same session
   sees it. *)
let test_insert_into_writes_the_rows () =
  let output =
    run_with_input
      [
        "{id, user_id, description, amount}[(9, 1, \"Pretzel\", 4)] | insert \
         into: orders";
        "orders | restrict id = 9";
      ]
  in
  check_contains "insert prints the row, and then the table has it" output
    (pretzel_result ^ "\n\n> " ^ pretzel_result)

let test_insert_into_writes_a_row () =
  let output =
    run_with_input
      [
        "{id: 9, user_id: 1, description: \"Pretzel\", amount: 4} | insert \
         into: orders";
        "orders | restrict id = 9";
      ]
  in
  check_contains "insert prints the row, and then the table has it" output
    (pretzel_result ^ "\n\n> " ^ pretzel_result)

let test_insert_has_the_tables_type () =
  let output =
    run_with_input
      [
        "users | type | create archive";
        "users | restrict id = 1 | insert into: archive | type";
      ]
  in
  check_contains "the table's type, with its key" output
    "[{id: int64, name: string, email: string, active: bool}] key {id}"

let test_insert_of_no_rows_gives_an_empty_relation () =
  let output =
    run_with_input
      [
        "[{id: int64}] key {id} | create archive";
        "users | restrict false | project id | insert into: archive";
      ]
  in
  check_contains "empty, with the table's type" output "{id: int64}[] key {id}"

let test_a_query_continues_after_an_insert () =
  let output =
    run_with_input
      [
        "{id: 9, user_id: 1, description: \"Pretzel\", amount: 4} | insert \
         into: orders | project description";
      ]
  in
  check_contains "the inserted row's description" output
    "{description}[\n  (\"Pretzel\")\n]"

let test_reading_a_table_the_query_inserts_into_reports_error () =
  let output =
    run_with_input
      [
        "{id: 9, user_id: 1, description: \"Pretzel\", amount: 4} | insert \
         into: orders | restrict exists(orders)";
        "orders | restrict id = 9";
      ]
  in
  check_contains "the read is rejected" output
    "error: insert: into \"orders\": the rest of the query can't read \
     \"orders\"";
  if contains_substring output "\"Pretzel\"" then
    Alcotest.fail "nothing is written: output contains \"Pretzel\""

let test_using_a_table_the_query_drops_reports_error () =
  let output = run_with_input [ "(drop users) | cross users"; "users" ] in
  check_contains "the read is rejected" output
    "error: drop: \"users\": the rest of the query can't use \"users\"";
  check_contains "the table is still there" output "\"Alice\""

let test_creating_a_table_twice_reports_error () =
  let output =
    run_with_input
      [
        "([{id: int64}] key {id} | create ids) | cross (([{id: int64}] key \
         {id} | create ids) as again)";
        "tables";
      ]
  in
  check_contains "the second create is rejected" output
    "error: create: \"ids\": the rest of the query can't use \"ids\"";
  check_contains "nothing is created" output
    "{name}[\n  (\"orders\"),\n  (\"users\")\n]"

let test_insert_into_an_expression_reports_error () =
  let output =
    run_with_input [ "orders | insert into: (orders | restrict id > 2)" ]
  in
  check_contains "table reference required" output
    "error: insert: expected a table name, got a relation"

let test_insert_does_not_see_its_own_writes () =
  let output =
    run_with_input
      [
        "users | type | create archive";
        "users | restrict not exists(archive) | insert into: archive";
      ]
  in
  check_contains "the last user is inserted too" output "\"Eve\""

let test_insert_with_a_correlated_subquery_does_not_see_its_own_writes () =
  let output =
    run_with_input
      [
        "users | type | create archive";
        "users | restrict not exists(archive | restrict archive.active = \
         users.active) | insert into: archive";
      ]
  in
  check_contains "the last user is inserted too" output "\"Eve\""

let test_create_does_not_see_its_own_table () =
  let output =
    run_with_input
      [
        "users | restrict exists(tables | restrict name = \"snapshot\") | \
         create snapshot";
        "snapshot";
      ]
  in
  check_contains "table created" output "{created}[\n  (\"snapshot\")\n]";
  if contains_substring output "\"Alice\"" then
    Alcotest.fail "no users copied: output contains \"Alice\""

let test_create_from_a_relation_copies_the_rows () =
  let output =
    run_with_input
      [ "{id, name}[(1, \"Alice\")] key {id} | create archive"; "archive" ]
  in
  check_contains "create result" output "{created}[\n  (\"archive\")\n]";
  check_contains "copied row" output "{id, name}[\n  (1, \"Alice\")\n] key {id}"

let test_create_from_a_table_copies_its_rows () =
  let output = run_with_input [ "users | create archive"; "archive" ] in
  check_contains "create result" output "{created}[\n  (\"archive\")\n]";
  check_contains "copied row" output "\"Alice\""

let test_create_from_a_row_type_reports_error () =
  let output = run_with_input [ "{id: int64} | create archive" ] in
  check_contains "row type rejected" output
    "error: create: \"archive\": expected a relation type, got a row type; \
     wrap it in `[ ]`"

let test_create_without_a_key_reports_error () =
  let output = run_with_input [ "{id, name}[(1, \"a\")] | create archive" ] in
  check_contains "no key" output
    "error: create: \"archive\": a table needs a key, as in `[...] key {id}`"

let test_create_with_a_string_key_reports_error () =
  let output =
    run_with_input [ "[{name: string}] key {name} | create archive"; "archive" ]
  in
  check_contains "string key" output
    "error: create: \"archive\": key \"name\" is string; only an int64 or uuid \
     key is supported";
  check_contains "nothing created" output "unknown table \"archive\""

let test_create_named_tables_reports_error () =
  let output = run_with_input [ "users | create tables" ] in
  check_contains "built-in name" output
    "error: create: \"tables\" is a built-in name"

let test_project_of_one_attribute_spelled_two_ways_reports_error () =
  let output = run_with_input [ "users | project name, users.name" ] in
  check_contains "duplicate" output
    "error: project: attribute \"users.name\" appears twice"

let test_project_renames_with_as () =
  let output = run_with_input [ "users | project id, name as full_name" ] in
  check_contains "renamed heading" output "{id, full_name}[\n  (1, \"Alice\")"

let test_renaming_the_key_attribute_renames_the_key () =
  let output =
    run_with_input [ "users | project id as user_id, name | type" ]
  in
  check_contains "renamed key" output
    "[{user_id: int64, name: string}] key {user_id}"

let test_rename_onto_another_attribute_reports_error () =
  let output = run_with_input [ "users | project id, name as id" ] in
  check_contains "duplicate" output
    "error: project: attribute \"users.id\" appears twice"

let test_project_keeps_the_key () =
  let output = run_with_input [ "users | project id, name" ] in
  check_contains "heading" output "{id, name}[";
  check_contains "key kept" output "] key {id}"

let test_create_from_a_projection_that_keeps_the_key () =
  let output =
    run_with_input [ "users | project id, name | create archive"; "archive" ]
  in
  check_contains "create result" output "{created}[\n  (\"archive\")\n]";
  check_contains "copied rows" output "{id, name}[\n  (1, \"Alice\")"

let test_create_from_a_projection_without_the_key_reports_error () =
  let output = run_with_input [ "users | project name | create archive" ] in
  check_contains "no key" output
    "error: create: \"archive\": a table needs a key, as in `[...] key {id}`"

let test_tables_lists_the_tables () =
  let output = run_with_input [ "tables" ] in
  check_contains "tables heading" output "{name}[";
  check_contains "orders listed" output "(\"orders\")";
  check_contains "users listed" output "(\"users\")"

let test_tables_composes_with_restrict () =
  let output = run_with_input [ "tables | restrict name = \"users\"" ] in
  check_contains "only users" output "{name}[\n  (\"users\")\n]"

let test_create_from_a_type_makes_an_empty_table () =
  let output =
    run_with_input
      [
        "orders | type | create archive";
        "{id: 9, user_id: 1, description: \"Pretzel\", amount: 4} | insert \
         into: archive";
        "archive";
      ]
  in
  check_contains "create result" output "{created}[\n  (\"archive\")\n]";
  if contains_substring output "\"Coffee\"" then
    Alcotest.fail "no rows copied from orders: output contains \"Coffee\"";
  check_contains "the table holds only the inserted row" output
    ("> " ^ pretzel_result ^ "\n\n> " ^ pretzel_result)

let test_drop_removes_the_table () =
  let output = run_with_input [ "drop users"; "users" ] in
  check_contains "drop result" output "{dropped}[\n  (\"users\")\n]";
  check_contains "users is gone" output "error:"

let test_drop_of_an_expression_reports_error () =
  let output = run_with_input [ "drop (users | restrict id = 1)" ] in
  check_contains "table reference required" output
    "error: drop: expected a table name, got a relation"

let test_unknown_function_reports_error_and_continues () =
  let output = run_with_input [ "frobnicate(users)"; "users" ] in
  check_contains "unknown function" output "error: frobnicate: unknown function";
  check_contains "loop continues after unknown function" output "Alice"

let test_unknown_table_reports_error_and_continues () =
  let output = run_with_input [ "nonexistent"; "users" ] in
  check_contains "unknown table" output "error:";
  check_contains "loop continues afterunknown table" output "Alice"

let () =
  Alcotest.run "repl"
    [
      ( "loop",
        [
          Alcotest.test_case "EOF alone exits after one prompt" `Quick
            test_eof_alone_exits_after_one_prompt;
          Alcotest.test_case "passes the surface's prompt to read_line" `Quick
            test_passes_the_surface_prompt_to_read_line;
          Alcotest.test_case
            "a blank line separates each response from the next prompt" `Quick
            test_blank_line_separates_each_response_from_the_next_prompt;
          Alcotest.test_case "blank and whitespace-only lines are skipped"
            `Quick test_blank_lines_are_skipped_without_error;
          Alcotest.test_case "show-physical defaults off and omits the plan"
            `Quick test_show_physical_defaults_off_omits_plan;
          Alcotest.test_case
            "show-physical prints the plan before the result rows" `Quick
            test_show_physical_prints_plan_before_results;
          Alcotest.test_case "simplifies the plan before translating it" `Quick
            test_simplifies_the_plan_before_translating_it;
          Alcotest.test_case
            "show-physical prints the work counts after the result" `Quick
            test_show_physical_prints_work_counts_after_results;
          Alcotest.test_case
            "the show flags put each part under a section title" `Quick
            test_show_flags_put_each_part_under_a_section_title;
          Alcotest.test_case "only section titles are styled" `Quick
            test_only_section_titles_are_styled;
          Alcotest.test_case
            "a blank line separates the logical plan from an error" `Quick
            test_blank_line_separates_the_logical_plan_from_an_error;
          Alcotest.test_case
            "show-physical defaults off and omits the work counts" `Quick
            test_show_physical_defaults_off_omits_work_counts;
          Alcotest.test_case "show-logical defaults off and omits the plan"
            `Quick test_show_logical_defaults_off_omits_plan;
          Alcotest.test_case
            "show-logical prints the plan before the result rows" `Quick
            test_show_logical_prints_plan_before_results;
          Alcotest.test_case "both show flags print logical before physical"
            `Quick test_both_show_flags_print_logical_then_physical;
          Alcotest.test_case
            "a relation literal with a wrong-arity row reports an error and \
             continues"
            `Quick
            test_relation_literal_arity_mismatch_reports_error_and_continues;
          Alcotest.test_case
            "insert into rejects a join with a repeated bare name" `Quick
            test_insert_from_join_with_a_repeated_name_is_rejected;
          Alcotest.test_case
            "restrict rejects a row literal and the loop continues" `Quick
            test_restrict_over_row_literal_reports_error_and_continues;
          Alcotest.test_case "join rejects a row literal and the loop continues"
            `Quick test_join_over_row_literal_reports_error_and_continues;
          Alcotest.test_case
            "create rejects a row literal and the loop continues" `Quick
            test_create_table_from_row_literal_reports_error_and_continues;
          Alcotest.test_case
            "join | project | insert into chain writes the rows by bare name"
            `Quick test_join_then_project_inserts_by_bare_name;
          Alcotest.test_case "[drop <missing>] reports the error and continues"
            `Quick test_drop_nonexistent_table_reports_error_and_continues;
          Alcotest.test_case "a SQL SELECT * session prints all five rows"
            `Quick test_sql_select_star_prints_all_five_rows;
          Alcotest.test_case "a SQL SELECT * session renders a psql-style table"
            `Quick test_sql_select_star_renders_psql_table;
          Alcotest.test_case "the SQL session uses the sql> prompt" `Quick
            test_sql_session_uses_the_sql_prompt;
          Alcotest.test_case "the RA session keeps the default prompt" `Quick
            test_ra_session_keeps_the_default_prompt;
          Alcotest.test_case "loop continues after a SQL parse error" `Quick
            test_sql_parse_error_continues_loop;
          Alcotest.test_case "a SQL parse error points at the failing column"
            `Quick test_sql_parse_error_points_at_the_failing_column;
          Alcotest.test_case "loop continues after a SQL eval error" `Quick
            test_sql_eval_error_continues_loop;
          Alcotest.test_case "atable name prints all five rows" `Quick
            test_table_name_prints_all_five_rows;
          Alcotest.test_case "prints a relation as a literal" `Quick
            test_prints_a_relation_as_a_literal;
          Alcotest.test_case "prints an empty relation with types" `Quick
            test_prints_an_empty_relation_with_types;
          Alcotest.test_case "loop continues after aparse error" `Quick
            test_parse_error_continues_loop;
          Alcotest.test_case "reports typecheck errors that used to crash"
            `Quick test_reports_typecheck_errors_that_used_to_crash;
          Alcotest.test_case "aparse error shows the message after the prefix"
            `Quick test_parse_error_shows_the_message_after_the_prefix;
          Alcotest.test_case "a parse error points at the failing column" `Quick
            test_parse_error_points_at_the_failing_column;
          Alcotest.test_case "let is reserved" `Quick test_let_is_reserved;
          Alcotest.test_case "continues a query after a trailing pipe" `Quick
            test_continues_a_query_after_a_trailing_pipe;
          Alcotest.test_case "continues a query while a bracket is open" `Quick
            test_continues_a_query_while_a_bracket_is_open;
          Alcotest.test_case "an interrupt drops the partial query" `Quick
            test_an_interrupt_drops_the_partial_query;
          Alcotest.test_case "end of input mid-query reports a parse error"
            `Quick test_end_of_input_mid_query_reports_a_parse_error;
          Alcotest.test_case "a parse error points into a later line" `Quick
            test_a_parse_error_points_into_a_later_line;
          Alcotest.test_case "continues a SQL statement until a semicolon"
            `Quick test_continues_a_sql_statement_until_a_semicolon;
          Alcotest.test_case "end of input runs an unfinished SQL statement"
            `Quick test_end_of_input_runs_an_unfinished_sql_statement;
          Alcotest.test_case "records each query once" `Quick
            test_records_each_query_once;
          Alcotest.test_case "records a query that fails" `Quick
            test_records_a_query_that_fails;
          Alcotest.test_case "doesn't record blank lines or abandoned queries"
            `Quick test_doesnt_record_blank_lines_or_abandoned_queries;
          Alcotest.test_case "aunknown table reports an error and continues"
            `Quick test_unknown_table_reports_error_and_continues;
          Alcotest.test_case "across call prints the combined rows" `Quick
            test_cross_call_prints_combined_rows;
          Alcotest.test_case "aunknown function reports an error and continues"
            `Quick test_unknown_function_reports_error_and_continues;
          Alcotest.test_case "aself cross product reports an error" `Quick
            test_self_cross_product_reports_error;
          Alcotest.test_case "self join with as pairs rows" `Quick
            test_self_join_with_as_pairs_rows;
          Alcotest.test_case "exists keeps rows with a match" `Quick
            test_exists_keeps_rows_with_a_match;
          Alcotest.test_case "not exists keeps rows without a match" `Quick
            test_not_exists_keeps_rows_without_a_match;
          Alcotest.test_case "exists asks to qualify an enclosing attribute"
            `Quick test_exists_asks_to_qualify_an_enclosing_attribute;
          Alcotest.test_case "exists rejects a subquery that writes" `Quick
            test_exists_rejects_a_subquery_that_writes;
          Alcotest.test_case "in keeps rows whose value is in the subquery"
            `Quick test_in_keeps_rows_whose_value_is_in_the_subquery;
          Alcotest.test_case "in reports a subquery with several attributes"
            `Quick test_in_reports_a_subquery_with_several_attributes;
          Alcotest.test_case
            "restrict on an equality within one side of a cross" `Quick
            test_restrict_on_an_equality_within_one_side_of_a_cross;
          Alcotest.test_case "only compares with the single value of a subquery"
            `Quick test_only_compares_with_the_single_value_of_a_subquery;
          Alcotest.test_case "only reports a subquery with several rows" `Quick
            test_only_reports_a_subquery_with_several_rows;
          Alcotest.test_case "prints the value of a comparison" `Quick
            test_prints_the_value_of_a_comparison;
          Alcotest.test_case "prints the value of only" `Quick
            test_prints_the_value_of_only;
          Alcotest.test_case "type of an expression is its scalar type" `Quick
            test_type_of_an_expression_is_its_scalar_type;
          Alcotest.test_case "reports an attribute in a whole query expression"
            `Quick test_reports_an_attribute_in_a_whole_query_expression;
          Alcotest.test_case "exists joins against an enclosing row" `Quick
            test_exists_joins_against_an_enclosing_row;
          Alcotest.test_case "apipe prints the combined rows" `Quick
            test_pipe_prints_combined_rows;
          Alcotest.test_case "restrict keeps only matching rows" `Quick
            test_restrict_keeps_only_matching_rows;
          Alcotest.test_case "restrict compares with a bool literal" `Quick
            test_restrict_compares_with_a_bool_literal;
          Alcotest.test_case "restrict combines conditions" `Quick
            test_restrict_combines_conditions;
          Alcotest.test_case "restrict reports a comparison type mismatch"
            `Quick test_restrict_reports_a_comparison_type_mismatch;
          Alcotest.test_case "runs stages without parentheses" `Quick
            test_runs_stages_without_parentheses;
          Alcotest.test_case "project keeps only the named attributes" `Quick
            test_project_keeps_only_the_named_attributes;
          Alcotest.test_case "join keeps matching pairs" `Quick
            test_join_keeps_matching_pairs;
          Alcotest.test_case "type prints the relation type" `Quick
            test_type_prints_the_relation_type;
          Alcotest.test_case "prints a row literal as written" `Quick
            test_prints_a_row_literal_as_written;
          Alcotest.test_case "type of a row is a row type" `Quick
            test_type_of_a_row_is_a_row_type;
          Alcotest.test_case "prints named rows as a positional relation" `Quick
            test_prints_named_rows_as_a_positional_relation;
          Alcotest.test_case "restricts a relation literal" `Quick
            test_restricts_a_relation_literal;
          Alcotest.test_case "reports a type mismatch between rows" `Quick
            test_reports_a_type_mismatch_between_rows;
          Alcotest.test_case "prints a positional relation with its key" `Quick
            test_prints_a_positional_relation_with_its_key;
          Alcotest.test_case "reads back a printed relation" `Quick
            test_reads_back_a_printed_relation;
          Alcotest.test_case "reads back a printed empty relation" `Quick
            test_reads_back_a_printed_empty_relation;
          Alcotest.test_case "reads back a printed relation type" `Quick
            test_reads_back_a_printed_relation_type;
          Alcotest.test_case "reads back a printed row type" `Quick
            test_reads_back_a_printed_row_type;
          Alcotest.test_case "checks values against declared types" `Quick
            test_checks_values_against_declared_types;
          Alcotest.test_case "rejects a repeated key value" `Quick
            test_rejects_a_repeated_key_value;
          Alcotest.test_case "reads back a type with a qualified key" `Quick
            test_reads_back_a_type_with_a_qualified_key;
          Alcotest.test_case "reads back a relation with a qualified key" `Quick
            test_reads_back_a_relation_with_a_qualified_key;
          Alcotest.test_case "checks a qualified key for repeated values" `Quick
            test_checks_a_qualified_key_for_repeated_values;
          Alcotest.test_case
            "project drops a key whose name another attribute shares" `Quick
            test_project_drops_a_key_whose_name_another_attribute_shares;
          Alcotest.test_case "project keeps a qualified key" `Quick
            test_project_keeps_a_qualified_key;
          Alcotest.test_case "as keeps the key" `Quick test_as_keeps_the_key;
          Alcotest.test_case "create from a requalified relation keeps the key"
            `Quick test_create_from_a_requalified_relation_keeps_the_key;
          Alcotest.test_case "insert into writes the rows" `Quick
            test_insert_into_writes_the_rows;
          Alcotest.test_case "insert into writes a row" `Quick
            test_insert_into_writes_a_row;
          Alcotest.test_case "insert has the table's type" `Quick
            test_insert_has_the_tables_type;
          Alcotest.test_case "insert of no rows gives an empty relation" `Quick
            test_insert_of_no_rows_gives_an_empty_relation;
          Alcotest.test_case "a query continues after an insert" `Quick
            test_a_query_continues_after_an_insert;
          Alcotest.test_case
            "reading a table the query inserts into reports an error" `Quick
            test_reading_a_table_the_query_inserts_into_reports_error;
          Alcotest.test_case "using a table the query drops reports an error"
            `Quick test_using_a_table_the_query_drops_reports_error;
          Alcotest.test_case "creating a table twice reports an error" `Quick
            test_creating_a_table_twice_reports_error;
          Alcotest.test_case "insert into an expression reports an error" `Quick
            test_insert_into_an_expression_reports_error;
          Alcotest.test_case "insert doesn't see its own writes" `Quick
            test_insert_does_not_see_its_own_writes;
          Alcotest.test_case
            "insert with a correlated subquery doesn't see its own writes"
            `Quick
            test_insert_with_a_correlated_subquery_does_not_see_its_own_writes;
          Alcotest.test_case "create doesn't see its own table" `Quick
            test_create_does_not_see_its_own_table;
          Alcotest.test_case "create from a relation copies the rows" `Quick
            test_create_from_a_relation_copies_the_rows;
          Alcotest.test_case "create from a type makes an empty table" `Quick
            test_create_from_a_type_makes_an_empty_table;
          Alcotest.test_case "tables lists the tables" `Quick
            test_tables_lists_the_tables;
          Alcotest.test_case "tables composes with restrict" `Quick
            test_tables_composes_with_restrict;
          Alcotest.test_case "create with a string key reports an error" `Quick
            test_create_with_a_string_key_reports_error;
          Alcotest.test_case "create named tables reports an error" `Quick
            test_create_named_tables_reports_error;
          Alcotest.test_case "project keeps the key" `Quick
            test_project_keeps_the_key;
          Alcotest.test_case "project renames with as" `Quick
            test_project_renames_with_as;
          Alcotest.test_case "renaming the key attribute renames the key" `Quick
            test_renaming_the_key_attribute_renames_the_key;
          Alcotest.test_case "rename onto another attribute reports an error"
            `Quick test_rename_onto_another_attribute_reports_error;
          Alcotest.test_case
            "project of one attribute spelled two ways reports an error" `Quick
            test_project_of_one_attribute_spelled_two_ways_reports_error;
          Alcotest.test_case "create from a projection that keeps the key"
            `Quick test_create_from_a_projection_that_keeps_the_key;
          Alcotest.test_case
            "create from a projection without the key reports an error" `Quick
            test_create_from_a_projection_without_the_key_reports_error;
          Alcotest.test_case "create from a table copies its rows" `Quick
            test_create_from_a_table_copies_its_rows;
          Alcotest.test_case "create from a row type reports an error" `Quick
            test_create_from_a_row_type_reports_error;
          Alcotest.test_case "create without a key reports an error" `Quick
            test_create_without_a_key_reports_error;
          Alcotest.test_case "drop removes the table" `Quick
            test_drop_removes_the_table;
          Alcotest.test_case "drop of an expression reports an error" `Quick
            test_drop_of_an_expression_reports_error;
        ] );
    ]
