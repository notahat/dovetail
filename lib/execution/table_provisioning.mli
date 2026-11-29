(** Preparing a new table for the create-table operators.

    Works out the new table's kind and rejects a name collision with the
    user-facing [create:] error. Out of scope: checking the new table's kind
    (that is [Plan.Typecheck], which has done so before any create runs),
    storing the table (that is [Storage.Table.create]), writing the seed rows
    (that is {!Row_writer}) and building the result relation (that is
    {!Eval_create_table}). *)

module Storage := Dovetail_storage
open Dovetail_core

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
