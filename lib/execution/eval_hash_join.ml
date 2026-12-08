open Dovetail_core
open Continuation_syntax

(* The zero-based position of [join_reference] in [row_kind]. [Plan.Translate]
   emits a hash join only when each join attribute is one of its own side's, so
   the attribute is always found. *)
let resolve_join_position row_kind join_reference =
  match Row.find_attribute row_kind join_reference with
  | Ok (position, _attribute) -> position
  | Error _ -> assert false

(* A table from each join value to the rows holding it, in [rows]' order.
   [Hashtbl.find_all] returns the rows bound to a join value newest first, so the
   rows are added last to first. *)
let build_rows_by_join_value ~join_position rows =
  let rows_by_join_value = Hashtbl.create 16 in
  List.iter
    (fun (row : Row.value) ->
      Hashtbl.add rows_by_join_value row.(join_position) row)
    (List.rev rows);
  rows_by_join_value

let evaluate ~eval_relation (context : _ Eval_context.t) ~left ~right
    ~left_join_reference ~right_join_reference continue =
  let* (left_relation : [ `Set | `Bag ] Relation.t) =
    eval_relation context left
  in
  let* (right_relation : [ `Set | `Bag ] Relation.t) =
    eval_relation context right
  in
  let left_join_position =
    resolve_join_position left_relation.kind.row_kind left_join_reference
  in
  let right_rows_by_join_value =
    build_rows_by_join_value
      ~join_position:
        (resolve_join_position right_relation.kind.row_kind right_join_reference)
      (List.of_seq right_relation.value)
  in
  let combined_kind =
    Relation.concatenated_kind left_relation.kind.row_kind
      right_relation.kind.row_kind
  in
  let pair_with_matches (left_row : Row.value) =
    Hashtbl.find_all right_rows_by_join_value left_row.(left_join_position)
    |> List.to_seq
    |> Seq.map (fun right_row ->
        Work_counts.record_row_pair context.work_counts;
        Array.append left_row right_row)
  in
  let combined_value = Seq.flat_map pair_with_matches left_relation.value in
  continue
    (Term.Relation_value { kind = combined_kind; value = combined_value })
