(** Shared row-writing for the table-writing operators (insert, seeded create).

    Turns a source relation's rows into stored rows under a target kind: maps
    source columns onto target columns by bare name, ignoring qualifiers, and
    writes each row with a primary-key collision check. Matching by bare name
    relies on [Plan.Typecheck] having rejected a source that repeats a bare name
    or doesn't match the target's columns. Out of scope: choosing or
    provisioning the target table, and building the operators' result relations.
*)

module Storage = Dovetail_storage
module Relation = Dovetail_core.Relation

val write_source_rows_into_table :
  error_prefix:string ->
  target_kind:Relation.kind ->
  target_map:Storage.Engine.map ->
  write_transaction:[ `Read | `Write ] Storage.Engine.transaction ->
  source_relation:_ Relation.t ->
  int
(** [write_source_rows_into_table ~error_prefix ~target_kind ~target_map
     ~write_transaction ~source_relation] streams [source_relation]'s rows into
    [target_map], reordering each into [target_kind]'s field order by bare name
    and failing on a primary-key collision. Returns the number of rows written.
    [error_prefix] appears in every user-facing error this raises. *)
