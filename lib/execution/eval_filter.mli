(** The physical [Filter] operator.

    Wraps a sub-plan's row sequence in a predicate guard, passing the kind and
    multiplicity tag through unchanged. The sub-plan is evaluated through the
    [eval_relation] sub-plan evaluator handed in by {!Eval}, rather than calling
    back into {!Eval} directly, which would make the modules mutually dependent.
    Out of scope: resolving or type-checking the predicate — that is
    [Plan.Typecheck]'s job, done before this runs. *)

module Plan := Dovetail_plan
open Dovetail_core

val evaluate :
  eval_relation:('perm, 'a) Sub_plan_evaluator.eval_relation ->
  eval_subquery:Sub_plan_evaluator.eval_subquery ->
  'perm Eval_context.t ->
  input:Plan.Physical.t ->
  predicate:Plan.Physical.expression ->
  ([ `Set | `Bag ] Term.t -> 'a) ->
  'a
(** [evaluate ~eval_relation ~eval_subquery context ~input ~predicate continue]
    evaluates [input] via [eval_relation], filters its rows by [predicate], and
    hands [continue] a [Term.Relation_value] with the same kind as the input.
    The filter is lazy: the predicate runs as rows are pulled. Its names can
    refer to the context's enclosing rows, and [eval_subquery] runs its own
    subqueries. *)
