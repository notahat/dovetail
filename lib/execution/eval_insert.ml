module Plan = Dovetail_plan
open Dovetail_core

(* Wrap a row count as the one-row [insert_count : int64] relation. *)
let insert_result_relation count : [ `Set | `Bag ] Relation.t =
  {
    kind = Plan.Command_result_kind.insert;
    value = Seq.return [| Scalar.Int64 (Int64.of_int count) |];
  }

(* [source]'s value as a relation to write: a relation as it is, or a row as
   a one-row relation of the same kind. *)
let relation_to_write : _ Term.t -> [ `Set | `Bag ] Relation.t = function
  | Term.Relation_value relation -> relation
  | Term.Row_value row ->
      {
        kind = { row_kind = row.kind; refinements = [] };
        value = Seq.return row.value;
      }
  | Term.Relation_kind _ | Term.Scalar_value _ | Term.Scalar_kind _
  | Term.Row_kind _ ->
      (* Typecheck has rejected an [Insert] whose source is not a relation
         or a row. *)
      assert false

(* Evaluate the [source] sub-plan inside its own resource scope, read every
   row it produces, or the row it is, then write them into [table_name].
   Hands [continue] a one-row relation reporting how many rows were written. *)
let evaluate ~eval (context : _ Eval_context.t) ~table_name ~source continue =
  let stored_table = Table_access.find_table context table_name in
  let error_prefix = Printf.sprintf "insert: into %S" table_name in
  eval context source (fun source_value ->
      let source_relation =
        Row_writer.read_every_row (relation_to_write source_value)
      in
      let affected_rows =
        Row_writer.write_source_rows_into_table ~error_prefix
          ~target_table:stored_table ~write_transaction:context.transaction
          ~source_relation
      in
      continue (Term.Relation_value (insert_result_relation affected_rows)))
