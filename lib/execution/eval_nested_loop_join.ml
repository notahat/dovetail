open Dovetail_core
open Continuation_syntax

(* Sequence the left scope and then the right scope via [let*]; the body
   below runs inside both. The right side is materialised via [List.of_seq]
   because the outer loop over left rows re-iterates it, and a one-shot
   streaming seq can't be replayed. The predicate, if there is one, is
   resolved against the combined row kind and evaluated per (left, right)
   pair before the combined row is emitted. *)
let evaluate ~eval_relation ~eval_subquery (context : _ Eval_context.t) ~left
    ~right ~predicate continue =
  let* (left_relation : [ `Set | `Bag ] Relation.t) =
    eval_relation context left
  in
  let* (right_relation : [ `Set | `Bag ] Relation.t) =
    eval_relation context right
  in
  let right_rows = List.of_seq right_relation.value in
  let combined_kind =
    Relation.concatenated_kind left_relation.kind.row_kind
      right_relation.kind.row_kind
  in
  let evaluate_predicate =
    match predicate with
    | None -> Fun.const true
    | Some predicate ->
        Eval_expression.build_predicate ~eval_subquery
          ~enclosing:context.enclosing combined_kind.row_kind predicate
  in
  let combined_value =
    Seq.flat_map
      (fun left_row ->
        List.to_seq right_rows
        |> Seq.filter_map (fun right_row ->
            Work_counts.record_row_pair context.work_counts;
            let combined = Array.append left_row right_row in
            if evaluate_predicate combined then Some combined else None))
      left_relation.value
  in
  continue
    (Term.Relation_value { kind = combined_kind; value = combined_value })
