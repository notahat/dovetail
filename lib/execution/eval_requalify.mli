(** The physical [Requalify] operator.

    Replaces the table qualifier of every attribute of its input, whether that
    input is a relation or a single row. It evaluates its input through the
    [eval] sub-plan evaluator handed in by {!Eval} — the full-term form, since
    it must handle both the relation and row arms. Out of scope: deciding when
    qualifiers are needed; this operator only applies the one it is given. *)

open Dovetail_core
module Plan := Dovetail_plan

val evaluate :
  eval:('perm, 'a) Sub_plan_evaluator.eval ->
  'perm Eval_context.t ->
  input:Plan.Physical.t ->
  qualifier:string ->
  ([ `Set | `Bag ] Term.t -> 'a) ->
  'a
(** [evaluate ~eval context ~input ~qualifier continue] evaluates [input] and
    hands [continue] the same value with every qualifier replaced by
    [qualifier]: a relation passes its row sequence through unchanged with a new
    kind; a row rebuilds the [Row.t]. Has the same precondition as
    {!Requalified_kind.of_row_kind}. *)
