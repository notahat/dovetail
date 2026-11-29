module Storage = Dovetail_storage
module Plan = Dovetail_plan
open Dovetail_core

(* Drop [table_name] and its rows. [Plan.Typecheck] has rejected a drop of an
   unknown table. *)
let evaluate environment write_transaction ~table_name continue =
  Storage.Table.drop environment write_transaction ~table_name;
  continue
    (Term.Relation_value
       {
         kind = Plan.Result_kind.drop_table;
         value = Seq.return [| Scalar.String table_name |];
       })
