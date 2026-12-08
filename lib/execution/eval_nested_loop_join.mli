(** The physical [Nested_loop_join] and [Cross_product] operators.

    Pairs every left row with every right row. A [Nested_loop_join] keeps only
    the pairs satisfying its predicate, which is fused into the inner loop; a
    [Cross_product] is the same loop with no predicate, keeping every pair. Both
    sub-plans are evaluated through the [eval_relation] recursor handed in by
    {!Eval}. Out of scope: index-assisted joins — that is
    [Indexed_nested_loop_join]. *)

module Plan := Dovetail_plan
open Dovetail_core

val evaluate :
  eval_relation:('perm, 'a) Eval_recurse.eval_relation ->
  eval_subquery:Eval_recurse.eval_subquery ->
  'perm Eval_context.t ->
  left:Plan.Physical.t ->
  right:Plan.Physical.t ->
  predicate:Plan.Physical.expression option ->
  ([ `Set | `Bag ] Term.t -> 'a) ->
  'a
(** [evaluate ~eval_relation ~eval_subquery context ~left ~right ~predicate
     continue] materialises [right] once, then for each [left]×[right] pair
    emits the combined row when [predicate] holds, or always when [predicate] is
    [None]. Every pair considered is added to the context's work counts. Fields
    are ordered left then right; the predicate is resolved against the combined
    kind. Enclosing rows and [eval_subquery] are used as in
    {!Eval_filter.evaluate}. *)
