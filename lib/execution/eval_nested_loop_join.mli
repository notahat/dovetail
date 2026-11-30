(** The physical [NestedLoopJoin] operator.

    Pairs left and right rows like a cross product, but keeps only the pairs
    satisfying a predicate, which is fused into the inner loop. Both sub-plans
    are evaluated through the [eval_relation] recursor handed in by {!Eval}. Out
    of scope: index-assisted joins — that is [IndexedNestedLoopJoin]. *)

module Storage := Dovetail_storage
module Plan := Dovetail_plan
open Dovetail_core

val evaluate :
  eval_relation:('perm, 'a) Eval_recurse.eval_relation ->
  eval_subquery:Eval_recurse.eval_subquery ->
  work_counts:Work_counts.t ->
  enclosing:Row.t list ->
  Storage.Engine.environment ->
  'perm Storage.Engine.transaction ->
  left:Plan.Physical.t ->
  right:Plan.Physical.t ->
  predicate:Plan.Physical.t Expression.t ->
  ([ `Set | `Bag ] Term.t -> 'a) ->
  'a
(** [evaluate ~eval_relation ~eval_subquery ~work_counts ~enclosing environment
     transaction ~left ~right ~predicate continue] materialises [right] once,
    then for each [left]×[right] pair emits the combined row when [predicate]
    holds. Every pair considered is added to [work_counts]. Fields are ordered
    left then right; the predicate is resolved against the combined kind.
    [enclosing] and [eval_subquery] are as for {!Eval_filter.evaluate}. *)
