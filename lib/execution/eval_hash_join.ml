open Dovetail_core
open Continuation_syntax

(* The zero-based position of [key_column] in [row_kind]. [Plan.Translate]
   emits a hash join only when each key column is one of its own side's, so
   the column is always found. *)
let resolve_key_position row_kind key_column =
  match Row.find_field row_kind key_column with
  | Ok (position, _field) -> position
  | Error _ -> assert false

(* A table from each key value to the rows holding it, in [rows]' order.
   [Hashtbl.find_all] returns the rows bound to a key newest first, so the
   rows are added last to first. *)
let build_rows_by_key ~key_position rows =
  let rows_by_key = Hashtbl.create 16 in
  List.iter
    (fun (row : Row.value) -> Hashtbl.add rows_by_key row.(key_position) row)
    (List.rev rows);
  rows_by_key

let evaluate ~eval_relation (context : _ Eval_context.t) ~left ~right
    ~left_key_column ~right_key_column continue =
  let* (left_relation : [ `Set | `Bag ] Relation.t) =
    eval_relation context left
  in
  let* (right_relation : [ `Set | `Bag ] Relation.t) =
    eval_relation context right
  in
  let left_key_position =
    resolve_key_position left_relation.kind.row_kind left_key_column
  in
  let right_rows_by_key =
    build_rows_by_key
      ~key_position:
        (resolve_key_position right_relation.kind.row_kind right_key_column)
      (List.of_seq right_relation.value)
  in
  let combined_kind : Relation.kind =
    {
      row_kind = left_relation.kind.row_kind @ right_relation.kind.row_kind;
      refinements = [];
    }
  in
  let pair_with_matches (left_row : Row.value) =
    Hashtbl.find_all right_rows_by_key left_row.(left_key_position)
    |> List.to_seq
    |> Seq.map (fun right_row ->
        Work_counts.record_row_pair context.work_counts;
        Array.append left_row right_row)
  in
  let combined_value = Seq.flat_map pair_with_matches left_relation.value in
  continue
    (Term.Relation_value
       ({ kind = combined_kind; value = combined_value }
         : [ `Set | `Bag ] Relation.t))
