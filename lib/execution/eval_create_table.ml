module Storage = Dovetail_storage
module Plan = Dovetail_plan
module Relation = Dovetail_core.Relation
module Term = Dovetail_core.Term

(* Register [table_name] with [source_kind]'s columns, qualified by the new
   table's name, and provision its storage. Fails first, leaving the catalog
   and storage untouched, when [table_name] already exists. Storage is
   provisioned before the catalog entry, so anything raising in between
   aborts the transaction and rolls both halves back. Returns the new
   table's kind and map handle. *)
let provision_new_table environment write_transaction ~table_name
    (source_kind : Relation.kind) =
  let target_kind =
    Table_provisioning.stamp_qualifier_on_kind ~qualifier:table_name source_kind
  in
  Table_provisioning.reject_existing_table environment write_transaction
    ~table_name;
  let target_map =
    Table_provisioning.provision_table environment write_transaction ~table_name
      ~kind:target_kind
  in
  (target_kind, target_map)

(* Evaluate [source], then create [table_name] from what it yields: an empty
   table for a relation type, or a seeded one for a relation.

   [transaction] is widened to a write transaction via [Obj.magic]; same
   upstream invariant as {!Eval_insert}. *)
let evaluate ~eval environment transaction ~table_name ~source continue =
  let write_transaction : [ `Read | `Write ] Storage.Engine.transaction =
    Obj.magic transaction
  in
  let created () =
    continue
      (Term.Relation_value (Mutation_result.relation ~verb:"created" table_name))
  in
  eval environment transaction source (function
    | Term.Relation_kind source_kind ->
        let _target_kind, _target_map =
          provision_new_table environment write_transaction ~table_name
            source_kind
        in
        created ()
    | Term.Relation_value source_relation ->
        let error_prefix = Printf.sprintf "create: %S" table_name in
        Row_writer.reject_qualified_source_for_target ~error_prefix
          ~source_row_kind:source_relation.kind.row_kind;
        let target_kind, target_map =
          provision_new_table environment write_transaction ~table_name
            source_relation.kind
        in
        let _written =
          Row_writer.write_source_rows_into_table ~error_prefix ~target_kind
            ~target_map ~write_transaction ~source_relation
        in
        created ()
    | Term.Scalar_value _ | Term.Scalar_kind _ | Term.Row_value _
    | Term.Row_kind _ | Term.Catalog_value _ | Term.Catalog_kind _ ->
        (* Typecheck has rejected a [Create_table] whose source is neither a
           relation nor a relation type. *)
        assert false)
