open Dovetail_core
open Continuation_syntax

(* The zero-based position of [join_reference] in [row_kind]. [Plan.Join_choice]
   builds a hash join only when each join attribute is one of its own side's, so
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
    ~left_join_reference ~right_join_reference ~build_side continue =
  let* (left_relation : [ `Set | `Bag ] Relation.t) =
    eval_relation context left
  in
  let* (right_relation : [ `Set | `Bag ] Relation.t) =
    eval_relation context right
  in
  let combined_kind =
    Relation.concatenated_kind left_relation.kind.row_kind
      right_relation.kind.row_kind
  in
  let left_side =
    ( left_relation.value,
      resolve_join_position left_relation.kind.row_kind left_join_reference )
  in
  let right_side =
    ( right_relation.value,
      resolve_join_position right_relation.kind.row_kind right_join_reference )
  in
  let (built_rows, built_position), (streamed_rows, streamed_position) =
    match build_side with
    | `Left -> (left_side, right_side)
    | `Right -> (right_side, left_side)
  in
  let combine ~built_row ~streamed_row =
    match build_side with
    | `Left -> Array.append built_row streamed_row
    | `Right -> Array.append streamed_row built_row
  in
  let built_rows_by_join_value =
    build_rows_by_join_value ~join_position:built_position
      (List.of_seq built_rows)
  in
  let pair_with_matches (streamed_row : Row.value) =
    Hashtbl.find_all built_rows_by_join_value streamed_row.(streamed_position)
    |> List.to_seq
    |> Seq.map (fun built_row ->
        Work_counts.record_row_pair context.work_counts;
        combine ~built_row ~streamed_row)
  in
  let combined_value = Seq.flat_map pair_with_matches streamed_rows in
  continue
    (Term.Relation_value { kind = combined_kind; value = combined_value })
