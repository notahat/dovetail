open Dovetail_core
module Storage = Dovetail_storage
module Plan = Dovetail_plan
module Surface_ra = Dovetail_surface_ra
module Surface_sql = Dovetail_surface_sql
module Execution = Dovetail_execution
module Frontend = Dovetail_frontend
module Fixture = Fixture

(* Recursively remove [path]. Uses [lstat] so symlinks are unlinked rather than
   followed. Raises through any underlying [Unix] error. *)
let rec remove_recursive path =
  match (Unix.lstat path).st_kind with
  | S_DIR ->
      Sys.readdir path
      |> Array.iter (fun entry -> remove_recursive (Filename.concat path entry));
      Unix.rmdir path
  | _ -> Unix.unlink path

let with_temp_directory body =
  let base = Filename.get_temp_dir_name () in
  let unique_name =
    Printf.sprintf "dovetail-test-%d-%d" (Unix.getpid ()) (Random.bits ())
  in
  let directory = Filename.concat base unique_name in
  Unix.mkdir directory 0o755;
  Fun.protect
    ~finally:(fun () -> remove_recursive directory)
    (fun () -> body directory)

let with_environment path body =
  let environment = Storage.Engine.open_environment path in
  Fun.protect
    ~finally:(fun () -> Storage.Engine.close_environment environment)
    (fun () -> body environment)

let with_empty_read_transaction body =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Storage.Engine.with_read_transaction environment (fun transaction ->
      body environment transaction)

let with_fixture_environment body =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Fixture.populate_if_empty environment;
  body environment

let with_demo_seeded_environment body =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Frontend.Demo_data.run environment;
  body environment

let plain_declaration kind : Table_declaration.t =
  { kind; generated_attribute = None; indexed_attributes = [] }

let schema_of_kinds kinds : Schema.t =
  {
    tables =
      List.map
        (fun (table_name, kind) -> (table_name, plain_declaration kind))
        kinds;
  }

let uuid_length = 36

let rec find_uuids ?(from = 0) text =
  if from + uuid_length > String.length text then []
  else
    match Uuidm.of_string ~pos:from text with
    | Some uuid -> uuid :: find_uuids ~from:(from + uuid_length) text
    | None -> find_uuids ~from:(from + 1) text

let number_uuids text =
  let distinct_uuids =
    List.fold_left
      (fun distinct uuid ->
        if List.mem uuid distinct then distinct else distinct @ [ uuid ])
      [] (find_uuids text)
  in
  let buffer = Buffer.create (String.length text) in
  let rec copy position =
    if position < String.length text then
      match Uuidm.of_string ~pos:position text with
      | Some uuid ->
          let index =
            Option.get (List.find_index (( = ) uuid) distinct_uuids)
          in
          Buffer.add_string buffer (Printf.sprintf "<uuid %d>" (index + 1));
          copy (position + uuid_length)
      | None ->
          Buffer.add_char buffer text.[position];
          copy (position + 1)
  in
  copy 0;
  Buffer.contents buffer

let with_captured_formatter write_to_formatter =
  let buffer = Buffer.create 512 in
  let formatter = Format.formatter_of_buffer buffer in
  write_to_formatter formatter;
  Format.pp_print_flush formatter ();
  Buffer.contents buffer

let read_line_from_list ~output lines =
  let remaining = ref lines in
  fun ~prompt ->
    (* Flushing resets the formatter's attribute, so the prompt doesn't indent
       the boxes in the next result. *)
    Format.fprintf output "%s@?" prompt;
    match !remaining with
    | [] -> Frontend.Repl.End_of_input
    | head :: rest ->
        remaining := rest;
        Frontend.Repl.Line head

let expected_users_rows = Fixture.users_rows
let expected_orders_rows = Fixture.orders_rows

(* Format a row's values using [Scalar.format], comma-separated and wrapped in
   brackets, so the boundaries between values are visible and the kinds are
   distinguishable at a glance. *)
let format_row formatter row =
  Format.fprintf formatter "[";
  Array.iteri
    (fun index value ->
      if index > 0 then Format.fprintf formatter ", ";
      Scalar.format formatter value)
    row;
  Format.fprintf formatter "]"

(* Format a list of rows one per line, in input order. Alcotest's diff
   machinery does a line-oriented comparison of the rendered strings, so
   per-row newlines mean a mismatch shows up as a single-row delta rather than
   the whole list. *)
let format_row_list formatter rows =
  List.iter (fun row -> Format.fprintf formatter "%a@\n" format_row row) rows

let row_list_testable : Row.value list Alcotest.testable =
  Alcotest.testable format_row_list ( = )

let physical_testable : Plan.Physical.t Alcotest.testable =
  Alcotest.testable Plan.Physical.format ( = )

let format_term formatter term = Surface_ra.Printer.format formatter term

let row_testable : Row.t Alcotest.testable =
  Alcotest.testable
    (fun formatter row -> format_term formatter (Term.Row_value row))
    ( = )

let row_kind_testable : Row.kind Alcotest.testable =
  Alcotest.testable
    (fun formatter row_kind -> format_term formatter (Term.Row_kind row_kind))
    ( = )

let relation_kind_testable : Relation.kind Alcotest.testable =
  Alcotest.testable
    (fun formatter kind -> format_term formatter (Term.Relation_kind kind))
    ( = )

let row_attribute_reference name : Row.attribute_reference =
  { qualifier = None; name }

let qualified_row_attribute_reference ~qualifier ~name : Row.attribute_reference
    =
  { qualifier = Some qualifier; name }

let expression_attribute_reference name : _ Expression.t =
  Attribute_reference (row_attribute_reference name)

let expression_qualified_attribute_reference ~qualifier ~name : _ Expression.t =
  Attribute_reference (qualified_row_attribute_reference ~qualifier ~name)

let expression_literal value : _ Expression.t = Literal value

let expression_compare ~left ~operator ~right : _ Expression.t =
  Compare { left; operator; right }

let expression_and ~left ~right : _ Expression.t = And (left, right)
let expression_or ~left ~right : _ Expression.t = Or (left, right)
let expression_not operand : _ Expression.t = Not operand

let physical_subquery plan : Plan.Physical.subquery =
  { plan; runs = Once_per_row }

let key_index attribute_names : Index.t = { attribute_names; is_for_key = true }

let index_on attribute_name : Index.t =
  { attribute_names = [ attribute_name ]; is_for_key = false }

let lookup_join ?inner_qualifier ?inner_predicate ~inner_table_name ~key
    ~inner_position outer : Plan.Physical.t =
  Lookup_join
    {
      outer;
      inner_table_name;
      inner_qualifier;
      inner_predicate;
      lookup = { index = key_index (List.map fst key); equalities = key };
      inner_position;
    }

let expect_relation callback : [ `Set | `Bag ] Term.t -> 'a = function
  | Term.Relation_value relation -> callback relation
  | Term.Relation_kind _ | Term.Scalar_value _ | Term.Scalar_kind _
  | Term.Row_value _ | Term.Row_kind _ ->
      Alcotest.fail "expected a relation value but got a different term arm"

let find_no_table _table_name = None
let find_equal_row_count _table_name = Some 100

let find_table_with_kind find_table_kind table_name =
  find_table_kind table_name
  |> Option.map (fun kind : Plan.Table_summary.t ->
      { declaration = plain_declaration kind; row_count = lazy 100 })

let find_stored_row_count environment transaction table_name =
  Storage.Table.find_row_count environment transaction ~table_name

let find_stored_table environment transaction table_name =
  Storage.Table.find environment transaction ~table_name
  |> Option.map (fun table : Plan.Table_summary.t ->
      {
        declaration = Storage.Table.declaration table;
        row_count =
          lazy
            (Option.get
               (find_stored_row_count environment transaction table_name));
      })

(* Parse and lower [query] with the RA surface, failing the running
   test on a parse error. *)
let lower_query query =
  match Surface_ra.Parser.parse query with
  | Ok ast -> Surface_ra.Lower.lower ast
  | Error { message; _ } -> Alcotest.failf "parse failed: %s" message

(* Prepare [logical] against the stored catalog, as the REPL does. Raises
   [Failure] carrying the rendered errors, joined by newlines, when typecheck
   rejects the plan. *)
let prepare_or_fail environment transaction logical =
  let schema = Storage.Table.catalog_schema environment transaction in
  match
    Plan.Prepare.prepare ~schema
      ~find_row_count:(find_stored_row_count environment transaction)
      logical
  with
  | Ok physical -> physical
  | Error errors ->
      failwith (String.concat "\n" (List.map Plan.Typecheck.render errors))

(* Parse and lower [query] with the SQL surface, failing the running test on a
   parse error. *)
let lower_sql_query query =
  match Surface_sql.Parser.parse query with
  | Ok ast -> Surface_sql.Lower.lower ast
  | Error { message; _ } -> Alcotest.failf "parse failed: %s" message

(* Add [count] users with no orders, and ids from 101. *)
let add_users environment count =
  Storage.Engine.with_write_transaction environment (fun transaction ->
      let users =
        Option.get
          (Storage.Table.find environment transaction ~table_name:"users")
      in
      List.iter
        (fun position ->
          let row : Row.value =
            [|
              Int64 (Int64.of_int (101 + position));
              String "Extra";
              String "extra@example.com";
              Bool false;
            |]
          in
          Result.get_ok (Storage.Table.insert users transaction row))
        (List.init count Fun.id))

(* Run the lowered plan [logical] through the rest of the read pipeline against
   the standard fixture, handing [continue] the term it evaluates to. The work
   done is added to [work_counts], if given. The fixture has [extra_user_count]
   more users than usual. *)
let with_logical_term ?work_counts ?(extra_user_count = 0) logical continue =
  with_fixture_environment @@ fun environment ->
  add_users environment extra_user_count;
  Storage.Engine.with_read_transaction environment (fun transaction ->
      let physical = prepare_or_fail environment transaction logical in
      Execution.Eval.eval_read ?work_counts environment transaction physical
        continue)

(* Run the RA [query] through the whole read pipeline, as
   [with_logical_term] does. *)
let with_query_term ?work_counts query continue =
  with_logical_term ?work_counts (lower_query query) continue

let with_query_result query check_rows =
  with_query_term query
    (expect_relation (fun relation -> check_rows (List.of_seq relation.value)))

(* Run [logical], read all its rows, and return the work that took. *)
let count_logical_work ?extra_user_count logical =
  let work_counts = Execution.Work_counts.create () in
  with_logical_term ~work_counts ?extra_user_count logical
    (expect_relation (fun relation -> Seq.iter ignore relation.value));
  work_counts

let count_query_work ?extra_user_count query =
  count_logical_work ?extra_user_count (lower_query query)

let count_sql_query_work ?extra_user_count query =
  count_logical_work ?extra_user_count (lower_sql_query query)

(* Run [query] and hand [check] what [extract] finds in the term it yields,
   failing the test, naming [expected], when [extract] finds nothing. *)
let with_query_arm query ~expected extract check =
  with_query_term query (fun term ->
      match extract term with
      | Some arm -> check arm
      | None ->
          Alcotest.failf "expected %S to yield %s but got a different term arm"
            query expected)

let with_query_kind query check_kind =
  with_query_arm query ~expected:"a relation kind"
    (function Term.Relation_kind kind -> Some kind | _ -> None)
    check_kind

let with_query_scalar_value query check_value =
  with_query_arm query ~expected:"a scalar value"
    (function Term.Scalar_value value -> Some value | _ -> None)
    check_value

let with_query_scalar_kind query check_kind =
  with_query_arm query ~expected:"a scalar kind"
    (function Term.Scalar_kind kind -> Some kind | _ -> None)
    check_kind

let with_query_row_value query check_row =
  with_query_arm query ~expected:"a row value"
    (function Term.Row_value row -> Some row | _ -> None)
    check_row

let with_query_row_kind query check_kind =
  with_query_arm query ~expected:"a row kind"
    (function Term.Row_kind kind -> Some kind | _ -> None)
    check_kind

let with_query_failure ~label ~expected query =
  Alcotest.check_raises label expected (fun () -> with_query_term query ignore)

let evaluate_against_fixture plan =
  with_fixture_environment @@ fun environment ->
  Storage.Engine.with_read_transaction environment (fun transaction ->
      Execution.Eval.eval_read environment transaction plan
        (expect_relation (fun relation ->
             (relation.kind, List.of_seq relation.value))))

(* A hand-rolled scan avoids pulling in [Str] for one-off checks. *)
let contains_substring haystack needle =
  let needle_length = String.length needle in
  let limit = String.length haystack - needle_length in
  let rec scan position =
    if position > limit then false
    else if String.sub haystack position needle_length = needle then true
    else scan (position + 1)
  in
  scan 0

let projection_entries references =
  List.map
    (fun item -> Plan.Projection.Item item)
    (Plan.Projection.of_references references)
