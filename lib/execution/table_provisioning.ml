module Storage = Dovetail_storage
module Row = Dovetail_core.Row
module Relation = Dovetail_core.Relation

(* Stamp [Some qualifier] onto every field of [kind]'s row kind, leaving
   refinements untouched. Used by the seeded create_table evaluator to
   turn a source row kind (unqualified after the qualifier-rejection
   check) into the target catalog kind, which is qualified by the new
   table's name to match the rest of the catalog. *)
let stamp_qualifier_on_kind ~qualifier (kind : Relation.kind) : Relation.kind =
  let row_kind =
    List.map
      (fun (field : Row.field) -> { field with qualifier = Some qualifier })
      kind.row_kind
  in
  { row_kind; refinements = kind.refinements }

(* Raise a [create: %S: table already exists] error if the catalog
   already binds [table_name]. Shared between the empty and seeded
   create_table evaluators. *)
let reject_existing_table environment transaction ~table_name =
  match Storage.Catalog.get environment transaction ~table_name with
  | None -> ()
  | Some _ ->
      failwith (Printf.sprintf "create: %S: table already exists" table_name)

(* Provision storage and catalog for a new table named [table_name] with
   shape [kind]. Creates the storage subDB before writing the catalog
   entry so anything raising in between rolls both halves back via the
   enclosing write transaction. Returns the freshly-opened map handle so
   a seeded create can write rows into it without re-opening. *)
let provision_table environment transaction ~table_name ~kind =
  let target_map =
    Storage.Engine.create_map environment transaction
      ~name:(Storage.Catalog.table_subdb_name table_name)
  in
  Storage.Catalog.put environment transaction ~table_name kind;
  target_map
