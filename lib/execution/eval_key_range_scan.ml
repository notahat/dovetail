open Dovetail_core
module Storage = Dovetail_storage
open Continuation_syntax

let evaluate (context : _ Eval_context.t) ~table_name ~range continue =
  let table = Table_access.find_table context table_name in
  let* rows =
    Storage.Table.with_rows_in_range table context.transaction range
  in
  let count_row row =
    Work_counts.record_scanned_row context.work_counts;
    row
  in
  let value = Seq.map count_row rows in
  continue (Term.Relation_value { kind = Storage.Table.kind table; value })
