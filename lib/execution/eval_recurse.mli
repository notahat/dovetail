(** Callback types for threading the evaluator's recursion into the per-operator
    modules.

    An operator that must evaluate a sub-plan can't call {!Eval.eval_read}
    directly: {!Eval} depends on the operator modules, so the reverse dependency
    would be a compile-time module cycle. Instead {!Eval} hands the operator one
    of these recursors as a parameter. This module holds only the types, so it
    depends on neither {!Eval} nor the operator modules.

    An operator passes {!eval} or {!eval_relation} the context it was given, so
    that its sub-plans run with the same state as it does. *)

module Plan := Dovetail_plan
open Dovetail_core

type ('perm, 'a) eval =
  'perm Eval_context.t ->
  Plan.Physical.t ->
  ([ `Set | `Bag ] Term.t -> 'a) ->
  'a
  constraint 'perm = [< `Read | `Write > `Read ]
(** The full-term recursor: evaluates a sub-plan and hands the consumer the
    resulting [Term.t]. Operators whose input need not be a relation take this
    form: [Requalify], [Insert] and [Create_table]. *)

type ('perm, 'a) eval_relation =
  'perm Eval_context.t ->
  Plan.Physical.t ->
  ([ `Set | `Bag ] Relation.t -> 'a) ->
  'a
  constraint 'perm = [< `Read | `Write > `Read ]
(** The relation-form recursor: evaluates a relational sub-plan and hands the
    consumer its [Relation.t] directly. Most operators take this form. *)

type eval_subquery = {
  eval_subquery :
    'a.
    enclosing:Row.t list ->
    Plan.Physical.t ->
    ([ `Set | `Bag ] Relation.t -> 'a) ->
    'a;
}
(** The subquery recursor, for an operator whose expressions hold subqueries.
    [eval_subquery ~enclosing subquery continue] evaluates [subquery] in the
    context of the plan holding it, but with [enclosing] as the rows around it,
    innermost first, and hands [continue] the result. It takes only the rows, so
    {!Eval_expression} needs no context and can be tested without one. Unlike
    the other recursors it is polymorphic in [continue]'s result, so one
    operator can run subqueries for a [bool] verdict while its own continuation
    returns something else; a record is how OCaml carries a polymorphic function
    as a value. *)
