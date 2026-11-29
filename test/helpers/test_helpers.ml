open Dovetail_core
module Storage = Dovetail_storage
module Plan = Dovetail_plan
module Surface_ra = Dovetail_surface_ra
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

let with_temp_dir f =
  let base = Filename.get_temp_dir_name () in
  let unique_name =
    Printf.sprintf "dovetail-test-%d-%d" (Unix.getpid ()) (Random.bits ())
  in
  let directory = Filename.concat base unique_name in
  Unix.mkdir directory 0o755;
  Fun.protect
    ~finally:(fun () -> remove_recursive directory)
    (fun () -> f directory)

let with_environment path f =
  let environment = Storage.Engine.open_environment path in
  Fun.protect
    ~finally:(fun () -> Storage.Engine.close_environment environment)
    (fun () -> f environment)

let with_fixture_environment f =
  with_temp_dir @@ fun directory ->
  with_environment directory @@ fun environment ->
  Fixture.populate_if_empty environment;
  f environment

let with_demo_seeded_environment f =
  with_temp_dir @@ fun directory ->
  with_environment directory @@ fun environment ->
  Frontend.Demo_data.run environment;
  f environment

let with_captured_formatter write_to_formatter =
  let buffer = Buffer.create 512 in
  let formatter = Format.formatter_of_buffer buffer in
  write_to_formatter formatter;
  Format.pp_print_flush formatter ();
  Buffer.contents buffer

let read_line_from_list ~output lines =
  let remaining = ref lines in
  fun ~prompt ->
    (* Flushing resets the formatter's column, so the prompt doesn't indent
       the boxes in the next result. *)
    Format.fprintf output "%s@?" prompt;
    match !remaining with
    | [] -> None
    | head :: rest ->
        remaining := rest;
        Some head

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

let column_reference name : Surface_ra.Ast.column_reference =
  { qualifier = None; name }

let qualified_column_reference ~qualifier ~name :
    Surface_ra.Ast.column_reference =
  { qualifier = Some qualifier; name }

let row_column_reference name : Row.column_reference =
  { qualifier = None; name }

let qualified_row_column_reference ~qualifier ~name : Row.column_reference =
  { qualifier = Some qualifier; name }

let expression_column name : _ Expression.t = Column (row_column_reference name)

let expression_qualified_column ~qualifier ~name : _ Expression.t =
  Column (qualified_row_column_reference ~qualifier ~name)

let expression_literal value : _ Expression.t = Literal value

let expression_compare ~left ~op ~right : _ Expression.t =
  Compare { left; op; right }

let expression_and ~left ~right : _ Expression.t = And (left, right)
let expression_or ~left ~right : _ Expression.t = Or (left, right)
let expression_not operand : _ Expression.t = Not operand

let ast_expression_column name : Surface_ra.Ast.expression =
  Column (column_reference name)

let ast_expression_qualified_column ~qualifier ~name : Surface_ra.Ast.expression
    =
  Column (qualified_column_reference ~qualifier ~name)

let ast_expression_literal value : Surface_ra.Ast.expression = Literal value

let ast_expression_compare ~left ~op ~right : Surface_ra.Ast.expression =
  Compare { left; op; right }

let ast_expression_and ~left ~right : Surface_ra.Ast.expression =
  And (left, right)

let ast_expression_or ~left ~right : Surface_ra.Ast.expression = Or (left, right)
let ast_expression_not operand : Surface_ra.Ast.expression = Not operand

let expect_relation callback : [ `Set | `Bag ] Term.t -> 'a = function
  | Term.Relation_value relation -> callback relation
  | Term.Relation_kind _ | Term.Scalar_value _ | Term.Scalar_kind _
  | Term.Row_value _ | Term.Row_kind _ | Term.Catalog_value _
  | Term.Catalog_kind _ ->
      Alcotest.fail "expected a relation value but got a different term arm"

let noop_catalog : string -> Relation.kind option = fun _table_name -> None

let make_catalog environment transaction table_name =
  Storage.Table.find environment transaction ~table_name
  |> Option.map Storage.Table.kind

let with_query_result query check_rows =
  with_fixture_environment @@ fun environment ->
  Storage.Engine.with_read_transaction environment (fun transaction ->
      let ast =
        match Surface_ra.Parser.parse query with
        | Ok plan -> plan
        | Error message -> Alcotest.failf "parse failed: %s" message
      in
      let logical = Surface_ra.Lower.lower ast in
      let catalog = make_catalog environment transaction in
      let physical = Plan.Translate.translate ~catalog logical in
      Execution.Eval.eval_read environment transaction physical
        (expect_relation (fun relation ->
             check_rows (List.of_seq relation.value))))

let with_query_kind query check_kind =
  with_fixture_environment @@ fun environment ->
  Storage.Engine.with_read_transaction environment (fun transaction ->
      let ast =
        match Surface_ra.Parser.parse query with
        | Ok plan -> plan
        | Error message -> Alcotest.failf "parse failed: %s" message
      in
      let logical = Surface_ra.Lower.lower ast in
      let catalog = make_catalog environment transaction in
      let physical = Plan.Translate.translate ~catalog logical in
      Execution.Eval.eval_read environment transaction physical (function
        | Term.Relation_kind kind -> check_kind kind
        | Term.Relation_value _ | Term.Scalar_value _ | Term.Scalar_kind _
        | Term.Row_value _ | Term.Row_kind _ | Term.Catalog_value _
        | Term.Catalog_kind _ ->
            Alcotest.failf
              "expected %S to yield a relation kind but got a different term \
               arm"
              query))

let with_query_scalar_value query check_value =
  with_fixture_environment @@ fun environment ->
  Storage.Engine.with_read_transaction environment (fun transaction ->
      let ast =
        match Surface_ra.Parser.parse query with
        | Ok plan -> plan
        | Error message -> Alcotest.failf "parse failed: %s" message
      in
      let logical = Surface_ra.Lower.lower ast in
      let catalog = make_catalog environment transaction in
      let physical = Plan.Translate.translate ~catalog logical in
      Execution.Eval.eval_read environment transaction physical (function
        | Term.Scalar_value value -> check_value value
        | Term.Scalar_kind _ | Term.Row_value _ | Term.Row_kind _
        | Term.Relation_value _ | Term.Relation_kind _ | Term.Catalog_value _
        | Term.Catalog_kind _ ->
            Alcotest.failf
              "expected %S to yield a scalar value but got a different term arm"
              query))

let with_query_scalar_kind query check_kind =
  with_fixture_environment @@ fun environment ->
  Storage.Engine.with_read_transaction environment (fun transaction ->
      let ast =
        match Surface_ra.Parser.parse query with
        | Ok plan -> plan
        | Error message -> Alcotest.failf "parse failed: %s" message
      in
      let logical = Surface_ra.Lower.lower ast in
      let catalog = make_catalog environment transaction in
      let physical = Plan.Translate.translate ~catalog logical in
      Execution.Eval.eval_read environment transaction physical (function
        | Term.Scalar_kind kind -> check_kind kind
        | Term.Scalar_value _ | Term.Row_value _ | Term.Row_kind _
        | Term.Relation_value _ | Term.Relation_kind _ | Term.Catalog_value _
        | Term.Catalog_kind _ ->
            Alcotest.failf
              "expected %S to yield a scalar kind but got a different term arm"
              query))

let with_query_row_value query check_row =
  with_fixture_environment @@ fun environment ->
  Storage.Engine.with_read_transaction environment (fun transaction ->
      let ast =
        match Surface_ra.Parser.parse query with
        | Ok plan -> plan
        | Error message -> Alcotest.failf "parse failed: %s" message
      in
      let logical = Surface_ra.Lower.lower ast in
      let catalog = make_catalog environment transaction in
      let physical = Plan.Translate.translate ~catalog logical in
      Execution.Eval.eval_read environment transaction physical (function
        | Term.Row_value row -> check_row row
        | Term.Scalar_value _ | Term.Scalar_kind _ | Term.Row_kind _
        | Term.Relation_value _ | Term.Relation_kind _ | Term.Catalog_value _
        | Term.Catalog_kind _ ->
            Alcotest.failf
              "expected %S to yield a row value but got a different term arm"
              query))

let with_query_row_kind query check_kind =
  with_fixture_environment @@ fun environment ->
  Storage.Engine.with_read_transaction environment (fun transaction ->
      let ast =
        match Surface_ra.Parser.parse query with
        | Ok plan -> plan
        | Error message -> Alcotest.failf "parse failed: %s" message
      in
      let logical = Surface_ra.Lower.lower ast in
      let catalog = make_catalog environment transaction in
      let physical = Plan.Translate.translate ~catalog logical in
      Execution.Eval.eval_read environment transaction physical (function
        | Term.Row_kind kind -> check_kind kind
        | Term.Scalar_value _ | Term.Scalar_kind _ | Term.Row_value _
        | Term.Relation_value _ | Term.Relation_kind _ | Term.Catalog_value _
        | Term.Catalog_kind _ ->
            Alcotest.failf
              "expected %S to yield a row kind but got a different term arm"
              query))

let with_query_failure ~label ~expected query =
  with_fixture_environment @@ fun environment ->
  Storage.Engine.with_read_transaction environment (fun transaction ->
      let ast =
        match Surface_ra.Parser.parse query with
        | Ok plan -> plan
        | Error message -> Alcotest.failf "parse failed: %s" message
      in
      let logical = Surface_ra.Lower.lower ast in
      let catalog_snapshot =
        Storage.Table.catalog_kind environment transaction
      in
      let catalog = make_catalog environment transaction in
      Alcotest.check_raises label expected (fun () ->
          let typechecked =
            match
              Plan.Typecheck.typecheck ~catalog:catalog_snapshot logical
            with
            | Ok plan -> plan
            | Error errors ->
                failwith
                  (String.concat "\n" (List.map Plan.Typecheck.render errors))
          in
          let physical = Plan.Translate.translate ~catalog typechecked in
          Execution.Eval.eval_read environment transaction physical
            (fun _term -> ())))

let evaluate_against_fixture plan =
  with_fixture_environment @@ fun environment ->
  Storage.Engine.with_read_transaction environment (fun transaction ->
      Execution.Eval.eval_read environment transaction plan
        (expect_relation (fun relation ->
             (relation.kind, List.of_seq relation.value))))

(* A hand-rolled scan avoids pulling in [Str] for one-off checks. *)
let contains_substring haystack needle =
  let needle_length = String.length needle in
  let haystack_length = String.length haystack in
  if needle_length = 0 then true
  else if needle_length > haystack_length then false
  else
    let limit = haystack_length - needle_length in
    let rec scan position =
      if position > limit then false
      else if String.sub haystack position needle_length = needle then true
      else scan (position + 1)
    in
    scan 0

let count_substring haystack needle =
  let needle_length = String.length needle in
  let haystack_length = String.length haystack in
  if needle_length = 0 || needle_length > haystack_length then 0
  else
    let limit = haystack_length - needle_length in
    let rec scan position count =
      if position > limit then count
      else if String.sub haystack position needle_length = needle then
        scan (position + 1) (count + 1)
      else scan (position + 1) count
    in
    scan 0 0
