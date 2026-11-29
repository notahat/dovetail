module Storage = Dovetail_storage
module Plan = Dovetail_plan
module Scalar = Dovetail_core.Scalar
module Relation = Dovetail_core.Relation
module Term = Dovetail_core.Term

(* The static row shape an insert reports: a one-column [insert_count : int64]
   row. The kind has no refinements -- the relation describes an evaluation
   result, not a stored table. *)
let insert_result_kind : Relation.kind =
  {
    row_kind =
      [ { name = "insert_count"; kind = Scalar.Int64; qualifier = None } ];
    refinements = [];
  }

(* Wrap a row count as the one-row [insert_count : int64] relation. *)
let insert_result_relation count : [ `Set | `Bag ] Relation.t =
  {
    kind = insert_result_kind;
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
  | Term.Row_kind _ | Term.Catalog_value _ | Term.Catalog_kind _ ->
      (* Typecheck has rejected an [Insert] whose source is not a relation
         or a row. *)
      assert false

(* Evaluate the [source] sub-plan inside its own resource scope and write
   each row it produces, or the row it is, into [target_table]. Hands
   [continue] a one-row relation reporting how many rows were written.

   [transaction] is widened to a write transaction here. The invariant that
   makes this sound: [Logical.required_access] reports [`Write] for any plan
   containing [Insert], and the REPL routes such plans through
   [Storage.Engine.with_write_transaction]. So whenever this operator runs,
   the LMDB handle really does have write permissions -- the phantom type
   is just lower-precision than the runtime. Same upstream-invariant
   pattern as the [assert false] arms elsewhere in the codebase. *)
let evaluate ~eval environment transaction ~target_table ~source continue =
  let write_transaction : [ `Read | `Write ] Storage.Engine.transaction =
    Obj.magic transaction
  in
  let target_kind, target_map =
    Table_access.lookup_table_resources environment write_transaction
      target_table
  in
  let error_prefix = Printf.sprintf "insert: into %S" target_table in
  eval environment transaction source (fun source_value ->
      let affected_rows =
        Row_writer.write_source_rows_into_table ~error_prefix ~target_kind
          ~target_map ~write_transaction
          ~source_relation:(relation_to_write source_value)
      in
      continue (Term.Relation_value (insert_result_relation affected_rows)))
