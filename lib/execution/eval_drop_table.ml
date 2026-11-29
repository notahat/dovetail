module Storage = Dovetail_storage
module Plan = Dovetail_plan
open Dovetail_core

(* Drop [table_name] and its rows, rejecting an unknown table first with the
   user-facing [drop:] error. *)
let evaluate environment write_transaction ~table_name continue =
  (match Storage.Table.find environment write_transaction ~table_name with
  | Some _ -> ()
  | None -> failwith (Printf.sprintf "drop: %S: no such table" table_name));
  Storage.Table.drop environment write_transaction ~table_name;
  continue
    (Term.Relation_value
       {
         kind = Plan.Result_kind.drop_table;
         value = Seq.return [| Scalar.String table_name |];
       })
