open Dovetail_core
module Storage = Dovetail_storage
open Continuation_syntax

let evaluate (context : _ Eval_context.t) ~table_name ~range continue =
  let table = Table_access.find_table context table_name in
  let index = Table_declaration.key_index (Storage.Table.declaration table) in
  let* rows = Table_access.with_rows_in_range context table index range in
  continue
    (Term.Relation_value { kind = Storage.Table.kind table; value = rows })
