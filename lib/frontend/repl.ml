module Relation = Dovetail_core.Relation
module Term = Dovetail_core.Term
module Storage = Dovetail_storage
module Plan = Dovetail_plan
module Surface_ra = Dovetail_surface_ra
module Surface_sql = Dovetail_surface_sql
module Surface_ra_next = Dovetail_surface_ra_next
module Execution = Dovetail_execution

(* Which surface language the session speaks. One surface per REPL run,
   chosen at launch; there is no per-line auto-detection or mode command.
   [`Ra] is the relational-algebra surface, [`Sql] the SQL one, and
   [`Ra_next] the redesigned relational-algebra surface. *)
type surface = [ `Ra | `Sql | `Ra_next ]

(* Raised inside a transaction when [Typecheck] reports one or more
   user-facing errors. The transaction's exception path aborts cleanly and
   the outer [evaluate_and_print] catches and renders. Keeps a non-commit
   exit out of the storage API. *)
exception Typecheck_failed of Plan.Typecheck.error list

(* The prompt for each surface, so a transcript shows which language is
   live. *)
let prompt_for = function `Ra -> "> " | `Sql -> "sql> " | `Ra_next -> "next> "

(* Parse [line] with [parse], then lower the resulting AST with [lower].
   The two stages fail differently: [parse] returns an [Error] for a syntax
   error, while [lower] raises [Failure] for a validation error the grammar
   can't catch (e.g. a relation literal whose row arity doesn't match its
   declared type). Both are user-reachable, so the failed stage is tagged so
   the caller can label the two kinds distinctly. *)
let parse_then_lower parse lower line =
  match parse line with
  | Error message -> Error (`Parse message)
  | Ok ast -> (
      try Ok (lower ast) with Failure message -> Error (`Lower message))

(* Parse and lower [line] with the chosen surface's pair. The two surfaces
   have distinct ASTs but lower to the same {!Plan.Logical.t}, so the [Ok]
   type unifies here even though the parse/lower pair differs by surface. *)
let parse_and_lower surface line =
  match surface with
  | `Ra -> parse_then_lower Surface_ra.Parser.parse Surface_ra.Lower.lower line
  | `Sql ->
      parse_then_lower Surface_sql.Parser.parse Surface_sql.Lower.lower line
  | `Ra_next ->
      parse_then_lower Surface_ra_next.Parser.parse Surface_ra_next.Lower.lower
        line

(* Translate [logical_plan] inside [transaction] and, when the matching
   [show_*] flag is true, dump the logical and/or chosen physical plan to
   [output] around the translate call. Both plans share one helper so the
   ordering (logical before physical, matching pipeline direction) lives in
   one place. *)
let translate_in environment transaction ~output ~show_logical ~show_physical
    logical_plan =
  if show_logical then Plan.Logical.format output logical_plan;
  let catalog_snapshot =
    Storage.Catalog.snapshot_kind environment transaction
  in
  let logical_plan =
    match Plan.Typecheck.typecheck ~catalog:catalog_snapshot logical_plan with
    | Ok plan -> plan
    | Error errors -> raise (Typecheck_failed errors)
  in
  let catalog table_name =
    Storage.Catalog.get environment transaction ~table_name
  in
  let physical_plan = Plan.Translate.translate ~catalog logical_plan in
  if show_physical then Plan.Physical.format output physical_plan;
  physical_plan

(* Render an evaluated [term] to [output] in the surface's result style. The
   SQL surface shows a result relation as a psql-style table, and the
   redesigned RA surface prints results as its own literals. The RA surface
   (and any non-relation SQL term) keeps the canonical {!Term.format} form,
   which round-trips as RA input. No trailing newline -- the caller adds the
   cut. *)
let format_term ~surface output term =
  match (surface, term) with
  | `Sql, Term.Relation_value relation -> Sql_table.format output relation
  | `Ra_next, _ -> Surface_ra_next.Printer.format output term
  | _ -> Term.format output term

(* Translate [logical_plan] inside [transaction], evaluate the resulting
   physical plan, and pretty-print the relation to [output]. Insert plans
   produce a one-row [(insert_count : int64)] relation; query plans produce
   their result relation; rendering is delegated to [format_term], which picks
   the surface's result style. *)
let print_result environment transaction ~output ~show_logical ~show_physical
    ~surface logical_plan =
  let physical_plan =
    translate_in environment transaction ~output ~show_logical ~show_physical
      logical_plan
  in
  Execution.Eval.eval environment transaction physical_plan (fun term ->
      Format.fprintf output "%a@\n" (format_term ~surface) term)

(* Run a single parsed query against [environment] and pretty-print the
   result to [output]. The plan's required access picks the transaction
   kind (read when nothing writes, write when an [Insert] appears anywhere
   in the tree); translation happens inside the chosen transaction so the
   catalog lookup shares scope with evaluation. Two helpers rather than
   one because [with_read_transaction] and [with_write_transaction] carry
   different permission tags -- unifying them would need a rank-2 type
   trick the gain doesn't justify. *)
let evaluate_and_print environment ~output ~show_logical ~show_physical ~surface
    logical_plan =
  try
    match Plan.Logical.required_access logical_plan with
    | `Read ->
        Storage.Engine.with_read_transaction environment (fun transaction ->
            print_result environment transaction ~output ~show_logical
              ~show_physical ~surface logical_plan)
    | `Write ->
        Storage.Engine.with_write_transaction environment (fun transaction ->
            print_result environment transaction ~output ~show_logical
              ~show_physical ~surface logical_plan)
  with
  | Failure message -> Format.fprintf output "error: %s@." message
  | Typecheck_failed errors ->
      List.iter
        (fun error ->
          Format.fprintf output "error: %s@." (Plan.Typecheck.render error))
        errors

(* Process one input line: parse and lower with [surface]'s pair, then
   evaluate and print. Parse, lowering, and eval errors all land in [output]
   as a [parse error: ...] or [error: ...] line; nothing is raised, so the
   read loop survives any single bad line. *)
let process_line environment ~output ~show_logical ~show_physical ~surface line
    =
  match parse_and_lower surface line with
  | Error (`Parse message) -> Format.fprintf output "parse error: %s@." message
  | Error (`Lower message) -> Format.fprintf output "error: %s@." message
  | Ok logical_plan ->
      evaluate_and_print environment ~output ~show_logical ~show_physical
        ~surface logical_plan

let run ?(show_logical = false) ?(show_physical = false) ?(surface = `Ra)
    environment ~read_line ~output =
  let prompt = prompt_for surface in
  let rec loop () =
    (* Flush before reading so the previous result is visible before the
       reader draws the prompt. *)
    Format.pp_print_flush output ();
    match read_line ~prompt with
    | None -> ()
    | Some line ->
        if String.length (String.trim line) > 0 then begin
          process_line environment ~output ~show_logical ~show_physical ~surface
            line;
          (* A blank line sets each response apart from the next prompt. *)
          Format.pp_print_newline output ()
        end;
        loop ()
  in
  loop ()
