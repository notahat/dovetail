open Dovetail_core
module Storage = Dovetail_storage
open Continuation_syntax

let evaluate (context : _ Eval_context.t) ~table_name ~attribute_name ~value
    continue =
  let table = Table_access.find_table context table_name in
  let* rows =
    Storage.Table.with_rows_by_index table context.transaction ~attribute_name
      value
  in
  let count_row row =
    Work_counts.record_key_lookup context.work_counts;
    row
  in
  continue
    (Term.Relation_value
       { kind = Storage.Table.kind table; value = Seq.map count_row rows })
