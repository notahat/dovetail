open Dovetail_core
module Storage = Dovetail_storage
module Plan = Dovetail_plan
module Surface_sql = Dovetail_surface_sql
module Surface_ra = Dovetail_surface_ra
module Execution = Dovetail_execution

(* Which surface language the session speaks. One surface per REPL run,
   chosen at launch; there is no per-line auto-detection or mode command.
   [`Ra] is the relational-algebra surface and [`Sql] the SQL one. *)
type surface = [ `Ra | `Sql ]
type input = Line of string | Interrupted | End_of_input

(* The settings one REPL run holds fixed for every query: the database, where
   responses go, which plans to show, and which surface parses the input.
   Built once in [run]. *)
type session = {
  environment : Storage.Engine.environment;
  output : Format.formatter;
  show_logical : bool;
  show_physical : bool;
  surface : surface;
}

(* Raised inside a transaction when [Typecheck] reports one or more
   user-facing errors. The transaction's exception path aborts cleanly and
   the outer [evaluate_and_print] catches and renders. Keeps a non-commit
   exit out of the storage API. *)
exception Typecheck_failed of Plan.Typecheck.error list

(* The prompt for each surface, so a transcript shows which language is
   live. *)
let prompt_for = function `Ra -> "> " | `Sql -> "sql> "

(* Parse [line] with [parse], then lower the resulting AST with [lower].
   The two stages fail differently: [parse] returns an [Error] for a syntax
   error, with the offset where it failed when the surface's parser knows
   it, while [lower] raises [Failure] for a validation error the grammar
   can't catch (e.g. a relation literal whose row arity doesn't match its
   declared type). Both are user-reachable, so the failed stage is tagged so
   the caller can label the two kinds distinctly. *)
let parse_then_lower parse lower line =
  match parse line with
  | Error (message, offset) -> Error (`Parse (message, offset))
  | Ok ast -> (
      try Ok (lower ast) with Failure message -> Error (`Lower message))

(* Parse and lower [line] with the chosen surface's pair. The two surfaces
   have distinct ASTs but lower to the same {!Plan.Logical.t}, so the [Ok]
   type unifies here even though the parse/lower pair differs by surface.
   Only the RA parser reports where an error is. *)
let parse_and_lower surface line =
  match surface with
  | `Ra ->
      let parse line =
        Result.map_error
          (fun ({ message; offset } : Surface_ra.Parser.error) ->
            (message, Some offset))
          (Surface_ra.Parser.parse line)
      in
      parse_then_lower parse Surface_ra.Lower.lower line
  | `Sql ->
      let parse line =
        Result.map_error
          (fun message -> (message, None))
          (Surface_sql.Parser.parse line)
      in
      parse_then_lower parse Surface_sql.Lower.lower line

(* Print [plan] to [output] under [heading]. [format_plan] ends the plan's last
   line, so the line break after it leaves a blank line before whatever comes
   next, even if that's an error. *)
let print_plan output ~heading format_plan plan =
  Heading.print output heading;
  Format.fprintf output "%a@\n" format_plan plan

(* Typecheck, simplify and translate [logical_plan] inside [transaction] and,
   when the session's matching [show_*] flag is true, dump the logical plan as
   lowered and/or the chosen physical plan to its output. Both plans share one
   helper so the ordering (logical before physical, matching pipeline
   direction) lives in one place. A SQL plan goes through SQL's own checks
   first, which raise [Failure], so an optional column in [WHERE] gets SQL's
   message rather than typecheck's advice to use [??], which SQL can't
   write. *)
let translate_in session transaction logical_plan =
  let { environment; output; show_logical; show_physical; surface } = session in
  if show_logical then
    print_plan output ~heading:"Logical plan" Plan.Logical.format logical_plan;
  let catalog_snapshot = Storage.Table.catalog_kind environment transaction in
  if surface = `Sql then
    Surface_sql.Where_check.check ~catalog:catalog_snapshot logical_plan;
  let logical_plan =
    match Plan.Typecheck.typecheck ~catalog:catalog_snapshot logical_plan with
    | Ok plan -> plan
    | Error errors -> raise (Typecheck_failed errors)
  in
  let catalog table_name =
    Storage.Table.find_kind environment transaction ~table_name
  in
  let physical_plan =
    Plan.Translate.translate ~catalog
      (Plan.Simplify.simplify ~catalog:catalog_snapshot logical_plan)
  in
  if show_physical then
    print_plan output ~heading:"Physical plan" Plan.Physical.format
      physical_plan;
  physical_plan

(* Render an evaluated [term] to [output] in the surface's result style. The
   SQL surface shows a result relation as a psql-style table. Everything else
   prints as an RA literal, which round-trips as RA input. No trailing
   newline -- the caller adds the cut. *)
let format_term ~surface output term =
  match (surface, term) with
  | `Sql, Term.Relation_value relation -> Sql_table.format output relation
  | _ -> Surface_ra.Printer.format output term

(* Translate [logical_plan] inside [transaction], run the resulting
   physical plan with [evaluate] ([Eval.eval_read] or [Eval.eval_write]),
   and pretty-print the result to the session's output. Insert plans
   produce a one-row [(insert_count : int64)] relation; query plans produce
   their result relation; rendering is delegated to [format_term], which
   picks the surface's result style. When either [show_*] flag is true, the
   result gets a heading to set it apart from the plans. When
   [show_physical] is true, the work counts follow the result. Printing the
   result is what reads its rows, so the counts aren't complete any
   earlier. *)
let print_result session transaction ~evaluate logical_plan =
  let { environment; output; show_logical; show_physical; surface } = session in
  let physical_plan = translate_in session transaction logical_plan in
  let work_counts = Execution.Work_counts.create () in
  (* [~work_counts] would make [evaluate]'s argument a required one, which
     doesn't match the evaluators' optional one. *)
  evaluate ?work_counts:(Some work_counts) environment transaction physical_plan
    (fun term ->
      if show_logical || show_physical then Heading.print output "Result";
      Format.fprintf output "%a@\n" (format_term ~surface) term);
  if show_physical then (
    Format.fprintf output "@\n";
    Heading.print output "Work counts";
    Format.fprintf output "%a@\n" Execution.Work_counts.format work_counts)

(* Run a single parsed query against the session's database and pretty-print
   the result to its output. The plan's required access picks the transaction
   kind and the evaluator that goes with it (read when nothing writes, write
   when an [Insert], [Create_table] or [Drop_table] appears anywhere in the
   tree); translation happens inside the chosen transaction so the catalog
   lookup shares scope with evaluation. *)
let evaluate_and_print session logical_plan =
  let { environment; output; _ } = session in
  try
    match Plan.Logical.required_access logical_plan with
    | `Read ->
        Storage.Engine.with_read_transaction environment (fun transaction ->
            print_result session transaction ~evaluate:Execution.Eval.eval_read
              logical_plan)
    | `Write ->
        Storage.Engine.with_write_transaction environment (fun transaction ->
            print_result session transaction ~evaluate:Execution.Eval.eval_write
              logical_plan)
  with
  | Failure message -> Format.fprintf output "error: %s@." message
  | Typecheck_failed errors ->
      List.iter
        (fun error ->
          Format.fprintf output "error: %s@." (Plan.Typecheck.render error))
        errors

(* Process one query, which may span lines: parse and lower with the
   session's surface, then evaluate and print. Parse, lowering, and eval
   errors all land in the session's output as a [parse error: ...] or
   [error: ...] line, and a parse error with an offset is followed by the
   line it's on, pointing at it. Nothing is raised, so the read loop
   survives any single bad query. *)
let process_query session query =
  let { output; surface; _ } = session in
  match parse_and_lower surface query with
  | Error (`Parse (message, offset)) ->
      Format.fprintf output "parse error: %s@\n" message;
      Option.iter
        (fun offset -> Error_pointer.format output ~input:query ~offset)
        offset;
      Format.pp_print_flush output ()
  | Error (`Lower message) -> Format.fprintf output "error: %s@." message
  | Ok logical_plan -> evaluate_and_print session logical_plan

(* The prompt for each line after the first of a query that spans lines. *)
let continuation_prompt = ".. "

(* How reading the rest of a query ended: with the whole query, abandoned
   by Ctrl-C, or with input ending before the query was finished. *)
type query_read = Complete of string | Abandoned | Cut_short of string

(* Whether [query], the lines read so far, needs another line under the
   rules of [surface]. *)
let is_unfinished ~surface query =
  match surface with
  | `Ra -> Multi_line.is_unfinished_ra query
  | `Sql -> Multi_line.is_unfinished_sql query

(* Reads lines onto [query], the lines read so far, until it is finished. *)
let rec read_rest_of_query ~read_line ~surface query =
  if not (is_unfinished ~surface query) then Complete query
  else
    match read_line ~prompt:continuation_prompt with
    | Line line -> read_rest_of_query ~read_line ~surface (query ^ "\n" ^ line)
    | Interrupted -> Abandoned
    | End_of_input -> Cut_short query

let run ?(show_logical = false) ?(show_physical = false) ?(surface = `Ra)
    ?(record_query = ignore) environment ~read_line ~output =
  let session = { environment; output; show_logical; show_physical; surface } in
  let prompt = prompt_for surface in
  let process query =
    record_query query;
    process_query session query;
    (* A blank line sets each response apart from the next prompt. *)
    Format.pp_print_newline output ()
  in
  let rec loop () =
    (* Flush before reading so the previous result is visible before the
       reader draws the prompt. *)
    Format.pp_print_flush output ();
    match read_line ~prompt with
    | End_of_input -> ()
    | Interrupted -> loop ()
    | Line line when String.trim line = "" -> loop ()
    | Line line -> (
        match read_rest_of_query ~read_line ~surface line with
        | Complete query ->
            process query;
            loop ()
        | Abandoned -> loop ()
        | Cut_short query -> process query)
  in
  loop ()
