(** The fixed relation kinds that commands report: [create], [index] and [drop],
    which change the database, and [tables], which lists it.

    Each hands back a small relation whose shape doesn't depend on its input.
    [insert] isn't here, since it yields the rows it wrote, under its table's
    kind. [create] reports only the table's name, even when it's given rows to
    start with, because its result is about the table rather than its rows.
    {!Typecheck} and {!Physical} report these kinds statically, and the
    evaluators build their result relations with them, so the static and runtime
    shapes can't drift apart. None of the kinds carries a qualifier or a key:
    each describes an evaluation result, not a stored table. *)

open Dovetail_core

val create_table : Relation.kind
(** One [created : string] attribute: the name of the table just created. *)

val create_index : Relation.kind
(** The attributes [table : string] and [attribute : string]: the table that was
    given an index, and the attribute the index is on. *)

val drop_table : Relation.kind
(** One [dropped : string] attribute: the name of the table just dropped. *)

val tables : Relation.kind
(** One [name : string] attribute: one row per table in the catalog. *)
