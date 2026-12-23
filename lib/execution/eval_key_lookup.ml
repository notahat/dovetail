open Dovetail_core
module Storage = Dovetail_storage

let evaluate context ~table_name ~key_values continue =
  let stored_table = Table_access.find_table context table_name in
  let value =
    match Table_access.lookup_row context stored_table key_values with
    | None -> Seq.empty
    | Some row -> Seq.return row
  in
  continue
    (Term.Relation_value { kind = Storage.Table.kind stored_table; value })
