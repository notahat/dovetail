open Dovetail_core

(* The kind in [result], which is what requalifying a kind gave. *)
let requalified_kind result =
  match result with
  | Ok kind -> kind
  | Error _ ->
      (* Typecheck rejects a [Requalify] whose input, and a [Create_table]
         whose columns, repeat a bare name. *)
      assert false

let requalify_row_kind ~qualifier input_row_kind =
  requalified_kind (Row.requalify_kind ~qualifier input_row_kind)

let requalify_relation_kind ~qualifier input_kind =
  requalified_kind (Relation.requalify_kind ~qualifier input_kind)

(* Run [input] and hand [continue] the same value under the requalified
   kind. A relation input passes its row sequence through unchanged with a
   new kind; a row input rebuilds the [Row.t] with the new kind. Other arms
   are internal invariant violations -- [Requalify] only sits over a
   relational or row-yielding sub-plan today. *)
let evaluate ~eval context ~input ~qualifier continue =
  eval context input (function
    | Term.Relation_value relation ->
        let kind = requalify_relation_kind ~qualifier relation.kind in
        continue
          (Term.Relation_value
             ({ kind; value = relation.value } : [ `Set | `Bag ] Relation.t))
    | Term.Row_value row ->
        let kind = requalify_row_kind ~qualifier row.kind in
        continue (Term.Row_value ({ kind; value = row.value } : Row.t))
    | Term.Relation_kind _ | Term.Scalar_value _ | Term.Scalar_kind _
    | Term.Row_kind _ ->
        (* Typecheck has rejected a [Requalify] over an input that is not
           a relation or a row. *)
        assert false)
