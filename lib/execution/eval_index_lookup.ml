module Storage = Dovetail_storage
open Dovetail_core

let evaluate context ~table_name ~key continue =
  let stored_table = Table_access.find_table context table_name in
  let value =
    match Table_access.lookup_row context stored_table key with
    | None -> Seq.empty
    | Some row -> Seq.return row
  in
  continue
    (Term.Relation_value
       ({ kind = Storage.Table.kind stored_table; value }
         : [ `Set | `Bag ] Relation.t))
