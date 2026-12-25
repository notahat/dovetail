open Dovetail_core
module Storage = Dovetail_storage
module Plan = Dovetail_plan

let evaluate ({ environment; transaction; _ } : _ Eval_context.t) ~table_name
    ~attribute_name continue =
  Storage.Table.create_index environment transaction ~table_name ~attribute_name;
  continue
    (Term.Relation_value
       {
         kind = Plan.Command_result_kind.create_index;
         value =
           Seq.return [| Scalar.String table_name; String attribute_name |];
       })
