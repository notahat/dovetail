(** The physical [Nested_loop_join] and [Cross_product] operators.

    Pairs every left row with every right row. A [Nested_loop_join] keeps only
    the pairs satisfying its predicate, which is fused into the inner loop; a
    [Cross_product] is the same loop with no predicate, keeping every pair. Both
    sub-plans are evaluated through the [eval_relation] sub-plan evaluator
    handed in by {!Eval}. Out of scope: joins that find a row's matches without
    trying every pair — those are [Key_lookup_join] and [Hash_join]. *)

open Dovetail_core
module Plan := Dovetail_plan

val evaluate :
  eval_relation:('perm, 'a) Sub_plan_evaluator.eval_relation ->
  eval_subquery:Sub_plan_evaluator.eval_subquery ->
  'perm Eval_context.t ->
  left:Plan.Physical.t ->
  right:Plan.Physical.t ->
  predicate:Plan.Physical.expression option ->
  ([ `Set | `Bag ] Term.t -> 'a) ->
  'a
(** [evaluate ~eval_relation ~eval_subquery context ~left ~right ~predicate
     continue] materialises [right] once, then for each [left]×[right] pair
    emits the combined row when [predicate] holds, or always when [predicate] is
    [None]. Every pair considered is added to the context's work counts.
    Attributes are ordered left then right; the predicate is resolved against
    the combined kind. Enclosing rows and [eval_subquery] are used as in
    {!Eval_filter.evaluate}. *)
