(** A database's schema, viewed as a single value.

    A catalog's [kind] enumerates the relation kinds present, one per base
    table. {!Dovetail_plan.Typecheck} checks a plan against a snapshot of it.

    A [kind] is ordered byte-sorted by table name, matching the order
    [Storage.Table.list_names] yields. This is the canonical iteration order;
    readers may rely on it.

    Cross-table refinements (foreign keys, cross-table check clauses) are
    deliberately absent, pending settled semantics. *)

type kind = { relation_kinds : (string * Relation.kind) list }
(** The shape of a catalog: an ordered association list mapping each base
    table's name to its {!Relation.kind}. Sorted byte-wise by table name. *)
