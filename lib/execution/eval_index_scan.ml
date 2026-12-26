open Dovetail_core
module Storage = Dovetail_storage
open Continuation_syntax

let evaluate (context : _ Eval_context.t) ~table_name ~attribute_name ~value
    continue =
  let table = Table_access.find_table context table_name in
  let index : Index.t =
    { attribute_names = [ attribute_name ]; is_for_key = false }
  in
  let* rows =
    Table_access.with_rows_in_range context table index
      { equalities = [ (attribute_name, value) ]; limits = None }
  in
  continue
    (Term.Relation_value { kind = Storage.Table.kind table; value = rows })
