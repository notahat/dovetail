open Dovetail_core

(* Run [input] and hand [continue] the same value under the requalified
   kind. A relation input passes its row sequence through unchanged with a
   new kind; a row input rebuilds the [Row.t] with the new kind. Other arms
   are internal invariant violations -- [Requalify] only sits over a
   relational or row-yielding sub-plan today. *)
let evaluate ~eval context ~input ~qualifier continue =
  eval context input (function
    | Term.Relation_value relation ->
        let kind = Requalified_kind.of_relation_kind ~qualifier relation.kind in
        continue (Term.Relation_value { kind; value = relation.value })
    | Term.Row_value row ->
        let kind = Requalified_kind.of_row_kind ~qualifier row.kind in
        continue (Term.Row_value ({ kind; value = row.value } : Row.t))
    | Term.Relation_kind _ | Term.Scalar_value _ | Term.Scalar_kind _
    | Term.Row_kind _ ->
        (* Typecheck has rejected a [Requalify] over an input that is not
           a relation or a row. *)
        assert false)
