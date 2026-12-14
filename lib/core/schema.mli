(** A database's schema: the name and declaration of every table in it.

    A table's {!Table_declaration} holds its kind and its settings. The kind
    lists its attributes, with each one's name and scalar kind, and says which
    of them is its key. So the schema describes the database's shape, and holds
    none of its rows.

    Storage keeps each table's declaration in its catalog, a subDB that only
    [Storage.Table] reads or writes, and [Storage.Table.catalog_schema] reads
    the whole catalog into a schema. The planning library can't see storage, so
    the frontend takes that snapshot inside the query's transaction and passes
    it in, and {!Dovetail_plan.Typecheck} checks a plan against it.

    A schema is ordered byte-sorted by table name, matching the order
    [Storage.Table.list_names] yields. This is the canonical iteration order;
    readers may rely on it.

    Cross-table refinements (foreign keys, cross-table check clauses) are
    deliberately absent, pending settled semantics. *)

type t = { tables : (string * Table_declaration.t) list }
(** An association list mapping each table's name to its declaration, with each
    name once. Its order carries no meaning. *)

val find_declaration : t -> string -> Table_declaration.t option
(** [find_declaration schema table_name] gives the declaration of the table
    named [table_name], or [None] if [schema] has no such table. *)

val find_kind : t -> string -> Relation.kind option
(** [find_kind schema table_name] gives the kind of the table named
    [table_name], or [None] if [schema] has no such table. It's for a caller
    that doesn't need the rest of the declaration. *)
