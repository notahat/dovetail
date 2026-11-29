(** The physical [Requalify] operator.

    Replaces the table qualifier of every field of its input, whether that input
    is a relation or a single row. A qualifier of [None] strips the qualifiers,
    as the old syntax's [unqualify] does. It evaluates its input through the
    [eval] recursor handed in by {!Eval} — the full-term form, since it must
    handle both the relation and row arms. Out of scope: deciding when
    qualifiers are needed; this operator only applies the one it is given. *)

module Storage = Dovetail_storage
module Plan = Dovetail_plan
module Row = Dovetail_core.Row
module Term = Dovetail_core.Term

val requalify_row_kind : qualifier:string option -> Row.kind -> Row.kind
(** [requalify_row_kind ~qualifier row_kind] replaces the qualifier of every
    field of [row_kind] with [qualifier]. Raises [Failure] with an [unqualify:]
    prefix, naming the colliding bare name and both qualified spellings, when
    two fields share a bare name. Shared with {!Eval_type_op}, which reports the
    kind of a requalified row without evaluating it. *)

val evaluate :
  eval:('perm, 'a) Eval_recurse.eval ->
  Storage.Engine.environment ->
  'perm Storage.Engine.transaction ->
  input:Plan.Physical.t ->
  qualifier:string option ->
  ([ `Set | `Bag ] Term.t -> 'a) ->
  'a
(** [evaluate ~eval environment transaction ~input ~qualifier continue]
    evaluates [input] and hands [continue] the same value with every qualifier
    replaced by [qualifier]: a relation passes its row sequence through
    unchanged with a new kind; a row rebuilds the [Row.t]. Raises [Failure]
    naming the colliding bare name if two fields share a bare name. *)
