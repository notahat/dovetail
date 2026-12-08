(** The physical [Project] operator.

    Maps each row of a sub-plan to a chosen set of attributes, evaluating the
    sub-plan through the [eval_relation] sub-plan evaluator handed in by
    {!Eval}. Out of scope: resolving the projection or detecting duplicate
    attributes — those run in [Plan.Typecheck] before this. *)

module Plan := Dovetail_plan
open Dovetail_core

val evaluate :
  eval_relation:('perm, 'a) Sub_plan_evaluator.eval_relation ->
  'perm Eval_context.t ->
  input:Plan.Physical.t ->
  items:Plan.Projection.t ->
  ([ `Set | `Bag ] Term.t -> 'a) ->
  'a
(** [evaluate ~eval_relation context ~input ~items continue] evaluates [input],
    maps each row to the attributes [items] name, and hands [continue] a
    [Term.Relation_value] with the projected kind. The projection is lazy. *)
