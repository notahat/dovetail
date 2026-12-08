(** The fixed relation kinds that commands report: [insert], [create] and
    [drop], which change the database, and [tables], which lists it.

    [insert], [create], [drop] and [tables] each hand back a small relation
    whose shape doesn't depend on their input. {!Typecheck} and {!Physical}
    report these kinds statically, and the evaluators build their result
    relations with them, so the static and runtime shapes can't drift apart.
    None of the kinds carries a qualifier or a key: each describes an evaluation
    result, not a stored table. *)

open Dovetail_core

val insert : Relation.kind
(** One [insert_count : int64] attribute: how many rows the insert wrote. *)

val create_table : Relation.kind
(** One [created : string] attribute: the name of the table just created. *)

val drop_table : Relation.kind
(** One [dropped : string] attribute: the name of the table just dropped. *)

val tables : Relation.kind
(** One [name : string] attribute: one row per table in the catalog. *)
