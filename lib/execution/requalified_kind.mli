(** Kinds with every qualifier replaced, for evaluators that work out a
    requalified kind without evaluating anything.

    [Row.requalify_kind] and [Relation.requalify_kind] report a collision as an
    [Error], since two attributes that share a bare name would collide once they
    take the same qualifier. By the time a plan runs, typecheck has ruled that
    out, so the evaluators that requalify ({!Eval_requalify},
    {!Eval_key_lookup_join} and {!Eval_create_table}) use these instead, which
    treat a collision as a broken invariant. *)

open Dovetail_core

val of_row_kind : qualifier:string -> Row.kind -> Row.kind
(** [of_row_kind ~qualifier row_kind] replaces the qualifier of every attribute
    of [row_kind] with [qualifier].

    Pre: no two attributes of [row_kind] share a bare name. A violation fails
    with [assert false]. *)

val of_relation_kind : qualifier:string -> Relation.kind -> Relation.kind
(** [of_relation_kind ~qualifier kind] replaces every qualifier in [kind], in
    its attributes and its key alike, with [qualifier]. Has the same
    precondition as {!of_row_kind}. *)
