(** The physical [Hash_join] operator.

    Joins two relations on one join attribute from each side. The right side is
    read once into a hash table keyed on its join attribute's values, then the
    left side streams through, and each left row is paired only with the right
    rows whose join value equals its own. A nested loop would pair it with every
    right row. Both sub-plans are evaluated through the [eval_relation] sub-plan
    evaluator handed in by {!Eval}.

    Out of scope: any condition other than the join equality, which
    {!Plan.Translate} leaves in a [Filter] above the join. *)

open Dovetail_core
module Plan := Dovetail_plan

val evaluate :
  eval_relation:('perm, 'a) Sub_plan_evaluator.eval_relation ->
  'perm Eval_context.t ->
  left:Plan.Physical.t ->
  right:Plan.Physical.t ->
  left_join_reference:Row.attribute_reference ->
  right_join_reference:Row.attribute_reference ->
  ([ `Set | `Bag ] Term.t -> 'a) ->
  'a
(** [evaluate ~eval_relation context ~left ~right ~left_join_reference
     ~right_join_reference continue] emits each [left] row combined with every
    [right] row whose value at [right_join_reference] equals the left row's
    value at [left_join_reference]. Rows come out in the nested loop's order:
    left rows in [left]'s order, and each one's matches in [right]'s order.
    Attributes are ordered left then right, with qualifiers preserved.

    [right] is read in full before the first row is emitted, and [left] is
    streamed. Each pair with equal join values is added to the context's row
    pairs; pairs with different join values are never considered, so they aren't
    counted.

    Join values match as [=] does in a predicate, so [none] matches [none], as
    {!Scalar.value} describes.

    Pre: [left_join_reference] names exactly one attribute of [left]'s rows, and
    [right_join_reference] one of [right]'s, as {!Plan.Translate} ensures when
    it builds the join. A reference that doesn't fails with [assert false]. *)
