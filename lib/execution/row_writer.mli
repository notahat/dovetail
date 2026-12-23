(** Shared row-writing for the table-writing operators (insert, seeded create).

    Turns a source relation's rows into rows of a target table: maps source
    attributes onto target attributes by bare name, ignoring qualifiers,
    generates the target's generated attribute if the source leaves it out,
    inserts each row, and words the errors for a key that storage refuses.
    Matching by bare name relies on [Plan.Typecheck] having rejected a source
    that repeats a bare name or whose attributes don't fit the target's. Out of
    scope: choosing or provisioning the target table, and building the
    operators' result relations. *)

open Dovetail_core
module Storage := Dovetail_storage

val read_every_row : 'multiplicity Relation.t -> 'multiplicity Relation.t
(** [read_every_row source_relation] reads all of [source_relation]'s rows into
    memory, and returns a relation that yields them from there. A writing
    operator calls it before its first write, so the write can't change what its
    source yields, even through a subquery that reads the table being written.
*)

val write_source_rows_into_table :
  error_prefix:string ->
  target_table:Storage.Table.t ->
  write_transaction:[ `Read | `Write ] Storage.Engine.transaction ->
  source_relation:_ Relation.t ->
  Row.value list
(** [write_source_rows_into_table ~error_prefix ~target_table ~write_transaction
     ~source_relation] writes [source_relation]'s rows into [target_table],
    reordering each into the table's attribute order by bare name and failing on
    a key collision. When the source leaves out the attribute [target_table]
    generates, each row gets a new value for it. Returns the rows as written, in
    the order [source_relation] yields them. A collision raises
    [Failure "<error_prefix>: row with <key> already exists"], giving each key
    attribute's value as RA writes it, as in
    [insert: into "loans": row with book_id = 1, member_id = 2 already exists].
    A key too long to store raises [Failure], as in
    [insert: into "countries": key "code" is too long; a key can take up at most
     511 bytes when stored]. *)
