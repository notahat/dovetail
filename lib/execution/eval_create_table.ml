open Dovetail_core
module Storage = Dovetail_storage
module Plan = Dovetail_plan

(* Store a new table named [table_name] with [source_kind]'s attributes and key,
   both qualified by the new table's name to match the rest of the catalog,
   that generates [generated_attribute], if any. Returns the table. *)
let create_new_table ({ environment; transaction; _ } : _ Eval_context.t)
    ~table_name ~generated_attribute source_kind =
  let target_kind =
    Requalified_kind.of_relation_kind ~qualifier:table_name source_kind
  in
  Storage.Table.create environment transaction ~table_name
    { kind = target_kind; generated_attribute; indexed_attributes = [] }

(* Evaluate [source], then create [table_name] from what it yields: an empty
   table for a relation type, or a seeded one for a relation. A relation's rows
   are all read before the table exists. *)
let evaluate ~eval (context : _ Eval_context.t) ~table_name ~source
    ~generated_attribute continue =
  let created () =
    continue
      (Term.Relation_value
         {
           kind = Plan.Command_result_kind.create_table;
           value = Seq.return [| Scalar.String table_name |];
         })
  in
  eval context source (function
    | Term.Relation_kind source_kind ->
        ignore
          (create_new_table context ~table_name ~generated_attribute source_kind);
        created ()
    | Term.Relation_value source_relation ->
        let error_prefix = Printf.sprintf "create: %S" table_name in
        let source_relation = Row_writer.read_every_row source_relation in
        let target_table =
          create_new_table context ~table_name ~generated_attribute
            source_relation.kind
        in
        ignore
          (Row_writer.write_source_rows_into_table ~error_prefix ~target_table
             ~write_transaction:context.transaction ~source_relation);
        created ()
    | Term.Scalar_value _ | Term.Scalar_kind _ | Term.Row_value _
    | Term.Row_kind _ ->
        (* Typecheck has rejected a [Create_table] whose source is neither a
           relation nor a relation type. *)
        assert false)
