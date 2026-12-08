open Dovetail_core
module Storage = Dovetail_storage
module Plan = Dovetail_plan

let evaluate ({ environment; transaction; _ } : _ Eval_context.t) continue =
  let table_names = Storage.Table.list_names environment transaction in
  let row_of_table_name table_name : Row.value =
    [| Scalar.String table_name |]
  in
  let value = List.to_seq table_names |> Seq.map row_of_table_name in
  continue
    (Term.Relation_value { kind = Plan.Command_result_kind.tables; value })
