module Storage = Dovetail_storage
open Dovetail_core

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
  match Storage.Catalog_store.get environment transaction ~table_name with
  | None -> ()
  | Some _ ->
      failwith (Printf.sprintf "create: %S: table already exists" table_name)
