(** The physical [Filter] operator.

    Wraps a sub-plan's row sequence in a predicate guard, passing the kind and
    multiplicity tag through unchanged. The sub-plan is evaluated through the
    [eval_relation] recursor handed in by {!Eval}, rather than calling back into
    {!Eval} directly, which would make the modules mutually dependent. Out of
    scope: resolving or type-checking the predicate — that is [Plan.Typecheck]'s
    job, done before this runs. *)

module Storage = Dovetail_storage
module Plan = Dovetail_plan
module Expression = Dovetail_core.Expression
module Term = Dovetail_core.Term
module Row = Dovetail_core.Row

val evaluate :
  eval_relation:('perm, 'a) Eval_recurse.eval_relation ->
  eval_subquery:Eval_recurse.eval_subquery ->
  enclosing:Row.t list ->
  Storage.Engine.environment ->
  'perm Storage.Engine.transaction ->
  input:Plan.Physical.t ->
  predicate:Plan.Physical.t Expression.t ->
  ([ `Set | `Bag ] Term.t -> 'a) ->
  'a
(** [evaluate ~eval_relation ~eval_subquery ~enclosing environment transaction
     ~input ~predicate continue] evaluates [input] via [eval_relation], filters
    its rows by [predicate], and hands [continue] a [Term.Relation_value] with
    the same kind as the input. The filter is lazy: the predicate runs as rows
    are pulled. [enclosing] holds the rows around this filter when it is inside
    a subquery, and [eval_subquery] runs the predicate's own subqueries. *)
