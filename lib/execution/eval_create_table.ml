module Storage = Dovetail_storage
module Plan = Dovetail_plan
open Dovetail_core

(* Store a new table named [table_name] with [source_kind]'s columns and key,
   each column qualified by the new table's name to match the rest of the
   catalog, and return it. *)
let create_new_table environment write_transaction ~table_name
    (source_kind : Relation.kind) =
  let target_kind : Relation.kind =
    {
      source_kind with
      row_kind =
        List.map
          (fun (field : Row.field) ->
            { field with qualifier = Some table_name })
          source_kind.row_kind;
    }
  in
  Storage.Table.create environment write_transaction ~table_name target_kind

(* Evaluate [source], then create [table_name] from what it yields: an empty
   table for a relation type, or a seeded one for a relation. *)
let evaluate ~eval environment write_transaction ~table_name ~source continue =
  let created () =
    continue
      (Term.Relation_value
         {
           kind = Plan.Result_kind.create_table;
           value = Seq.return [| Scalar.String table_name |];
         })
  in
  eval environment write_transaction source (function
    | Term.Relation_kind source_kind ->
        let _target_table =
          create_new_table environment write_transaction ~table_name source_kind
        in
        created ()
    | Term.Relation_value source_relation ->
        let error_prefix = Printf.sprintf "create: %S" table_name in
        let target_table =
          create_new_table environment write_transaction ~table_name
            source_relation.kind
        in
        let _written =
          Row_writer.write_source_rows_into_table ~error_prefix ~target_table
            ~write_transaction ~source_relation
        in
        created ()
    | Term.Scalar_value _ | Term.Scalar_kind _ | Term.Row_value _
    | Term.Row_kind _ | Term.Catalog_value _ | Term.Catalog_kind _ ->
        (* Typecheck has rejected a [Create_table] whose source is neither a
           relation nor a relation type. *)
        assert false)
