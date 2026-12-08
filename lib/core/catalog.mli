(** A database's schema, viewed as a single value.

    A catalog's [schema] gives the relation kind of each base table, and is to
    the whole database what a {!Relation.kind} is to one relation.
    {!Dovetail_plan.Typecheck} checks a plan against a snapshot of it.

    A [schema] is ordered byte-sorted by table name, matching the order
    [Storage.Table.list_names] yields. This is the canonical iteration order;
    readers may rely on it.

    Cross-table refinements (foreign keys, cross-table check clauses) are
    deliberately absent, pending settled semantics. *)

type schema = { relation_kinds : (string * Relation.kind) list }
(** The schema of a database: an ordered association list mapping each base
    table's name to its {!Relation.kind}. Sorted byte-wise by table name. *)

val find_kind : schema -> string -> Relation.kind option
(** [find_kind schema table_name] gives the kind of the table named
    [table_name], or [None] if [schema] has no such table. *)
