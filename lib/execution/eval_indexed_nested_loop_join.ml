module Storage = Dovetail_storage
module Plan = Dovetail_plan
open Dovetail_core
open Continuation_syntax

(* The zero-based position of [outer_key_column] in an outer row.
   [Plan.Translate] emits this join only when the column resolves in the
   outer row kind, and [Plan.Typecheck] has made it comparable with the
   inner's [Int64] primary key, so both are invariants here. *)
let resolve_int64_outer_key_position outer_row_kind outer_key_column =
  match Row.find_field outer_row_kind outer_key_column with
  | Ok (position, { kind = Int64 | Optional Int64; _ }) -> position
  | Ok (_, { kind = String | Bool | Optional _; _ }) | Error _ -> assert false

(* Renaming the inner by [inner_qualifier] changes only its kind, not its
   rows. *)
let evaluate ~eval_relation ~eval_subquery (context : _ Eval_context.t) ~outer
    ~inner_table_name ~inner_qualifier ~inner_predicate ~outer_key_column
    ~inner_position continue =
  let inner_stored_table = Table_access.find_table context inner_table_name in
  let table_row_kind = (Storage.Table.kind inner_stored_table).row_kind in
  let inner_row_kind =
    match inner_qualifier with
    | None -> table_row_kind
    | Some qualifier ->
        Eval_requalify.requalify_row_kind ~qualifier table_row_kind
  in
  let satisfies_inner_predicate =
    match inner_predicate with
    | None -> Fun.const true
    | Some predicate ->
        Eval_expression.resolve ~eval_subquery ~enclosing:context.enclosing
          inner_row_kind predicate
  in
  let* (outer_relation : [ `Set | `Bag ] Relation.t) =
    eval_relation context outer
  in
  let outer_key_position =
    resolve_int64_outer_key_position outer_relation.kind.row_kind
      outer_key_column
  in
  let combined_kind =
    match inner_position with
    | `Left ->
        Relation.concatenated_kind inner_row_kind outer_relation.kind.row_kind
    | `Right ->
        Relation.concatenated_kind outer_relation.kind.row_kind inner_row_kind
  in
  let combine_rows ~inner_row ~outer_row =
    match inner_position with
    | `Left -> Array.append inner_row outer_row
    | `Right -> Array.append outer_row inner_row
  in
  let probe_outer_row outer_row =
    match outer_row.(outer_key_position) with
    | Scalar.Int64 key -> (
        match Table_access.lookup_row context inner_stored_table key with
        | Some inner_row when satisfies_inner_predicate inner_row ->
            Some (combine_rows ~inner_row ~outer_row)
        | Some _ | None -> None)
    (* A key is never missing, so a missing value matches no inner row. *)
    | Scalar.None -> None
    | Scalar.String _ | Scalar.Bool _ ->
        (* The column's static kind is [Int64] or [Int64?]. *)
        assert false
  in
  let combined_value = Seq.filter_map probe_outer_row outer_relation.value in
  continue
    (Term.Relation_value { kind = combined_kind; value = combined_value })
