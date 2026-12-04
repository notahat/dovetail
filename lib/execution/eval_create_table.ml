module Storage = Dovetail_storage
module Plan = Dovetail_plan
open Dovetail_core

(* Store a new table named [table_name] with [source_kind]'s columns and key,
   both qualified by the new table's name to match the rest of the catalog,
   and return it. *)
let create_new_table ({ environment; transaction; _ } : _ Eval_context.t)
    ~table_name source_kind =
  match Relation.requalify_kind ~qualifier:table_name source_kind with
  | Ok target_kind ->
      Storage.Table.create environment transaction ~table_name target_kind
  | Error _ ->
      (* Typecheck rejects a [Create_table] whose columns repeat a bare
         name. *)
      assert false

(* Evaluate [source], then create [table_name] from what it yields: an empty
   table for a relation type, or a seeded one for a relation. A relation's rows
   are all read before the table exists. *)
let evaluate ~eval (context : _ Eval_context.t) ~table_name ~source continue =
  let created () =
    continue
      (Term.Relation_value
         {
           kind = Plan.Result_kind.create_table;
           value = Seq.return [| Scalar.String table_name |];
         })
  in
  eval context source (function
    | Term.Relation_kind source_kind ->
        let _target_table = create_new_table context ~table_name source_kind in
        created ()
    | Term.Relation_value source_relation ->
        let error_prefix = Printf.sprintf "create: %S" table_name in
        let source_relation = Row_writer.read_every_row source_relation in
        let target_table =
          create_new_table context ~table_name source_relation.kind
        in
        let _written =
          Row_writer.write_source_rows_into_table ~error_prefix ~target_table
            ~write_transaction:context.transaction ~source_relation
        in
        created ()
    | Term.Scalar_value _ | Term.Scalar_kind _ | Term.Row_value _
    | Term.Row_kind _ ->
        (* Typecheck has rejected a [Create_table] whose source is neither a
           relation nor a relation type. *)
        assert false)
