(** Provisioning a new table for the create-table operators.

    Rejects a name collision, and creates the storage subDB and catalog entry.
    Out of scope: checking the new table's kind (that is [Plan.Typecheck], which
    has done so before any create runs), writing the seed rows (that is
    {!Row_writer}) and building the result relation (that is
    {!Mutation_result}). *)

module Storage = Dovetail_storage
module Relation = Dovetail_core.Relation

val stamp_qualifier_on_kind : qualifier:string -> Relation.kind -> Relation.kind
(** [stamp_qualifier_on_kind ~qualifier kind] stamps [Some qualifier] onto every
    field of [kind]'s row kind, leaving refinements untouched. Turns a source
    row kind (unqualified after the qualifier-rejection check) into the target
    catalog kind, qualified by the new table's name to match the rest of the
    catalog. *)

val reject_existing_table :
  Storage.Engine.environment ->
  [> `Read ] Storage.Engine.transaction ->
  table_name:string ->
  unit
(** [reject_existing_table environment transaction ~table_name] raises [Failure]
    if the catalog already binds [table_name]. *)

val provision_table :
  Storage.Engine.environment ->
  [ `Read | `Write ] Storage.Engine.transaction ->
  table_name:string ->
  kind:Relation.kind ->
  Storage.Engine.map
(** [provision_table environment transaction ~table_name ~kind] creates the
    storage subDB before writing the catalog entry, so anything raising in
    between rolls both halves back via the enclosing write transaction. Returns
    the freshly-opened map handle so a seeded create can write rows into it
    without re-opening. *)
