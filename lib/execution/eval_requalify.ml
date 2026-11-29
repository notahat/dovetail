module Storage = Dovetail_storage
module Plan = Dovetail_plan
module Row = Dovetail_core.Row
module Relation = Dovetail_core.Relation
module Term = Dovetail_core.Term

(* [input_row_kind] with every qualifier replaced by [qualifier], by
   [Row.requalify_kind]'s rule. *)
let requalify_row_kind ~qualifier input_row_kind =
  match Row.requalify_kind ~qualifier input_row_kind with
  | Ok requalified_row_kind -> requalified_row_kind
  | Error _ ->
      (* Typecheck rejects a [Requalify] whose input repeats a bare name. *)
      assert false

(* Run [input] and hand [continue] the same value under the requalified
   kind. A relation input passes its row sequence through unchanged with a
   new kind; a row input rebuilds the [Row.t] with the new kind. Other arms
   are internal invariant violations -- [Requalify] only sits over a
   relational or row-yielding sub-plan today. *)
let evaluate ~eval environment transaction ~input ~qualifier continue =
  eval environment transaction input (function
    | Term.Relation_value relation ->
        let row_kind = requalify_row_kind ~qualifier relation.kind.row_kind in
        let kind : Relation.kind =
          { row_kind; refinements = relation.kind.refinements }
        in
        continue
          (Term.Relation_value
             ({ kind; value = relation.value } : [ `Set | `Bag ] Relation.t))
    | Term.Row_value row ->
        let kind = requalify_row_kind ~qualifier row.kind in
        continue (Term.Row_value ({ kind; value = row.value } : Row.t))
    | Term.Relation_kind _ | Term.Scalar_value _ | Term.Scalar_kind _
    | Term.Row_kind _ | Term.Catalog_value _ | Term.Catalog_kind _ ->
        (* Typecheck has rejected a [Requalify] over an input that is not
           a relation or a row. *)
        assert false)
