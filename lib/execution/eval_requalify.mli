(** The physical [Requalify] operator.

    Replaces the table qualifier of every attribute of its input, whether that
    input is a relation or a single row. It evaluates its input through the
    [eval] sub-plan evaluator handed in by {!Eval} — the full-term form, since
    it must handle both the relation and row arms. Out of scope: deciding when
    qualifiers are needed; this operator only applies the one it is given. *)

module Plan := Dovetail_plan
open Dovetail_core

val requalify_row_kind : qualifier:string -> Row.kind -> Row.kind
(** [requalify_row_kind ~qualifier row_kind] replaces the qualifier of every
    attribute of [row_kind] with [qualifier]. {!Eval_type_op} and
    {!Eval_indexed_nested_loop_join} use it to work out a requalified kind
    without evaluating anything.

    Pre: no two attributes of [row_kind] share a bare name. {!Plan.Typecheck}
    checks this; a violation fails with [assert false]. *)

val requalify_relation_kind : qualifier:string -> Relation.kind -> Relation.kind
(** [requalify_relation_kind ~qualifier kind] replaces every qualifier in
    [kind], in its attributes and its key alike, with [qualifier].
    {!Eval_create_table} uses it to qualify a new table's attributes by the
    table's name. Has the same precondition as {!requalify_row_kind}. *)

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
    {!requalify_row_kind}. *)
