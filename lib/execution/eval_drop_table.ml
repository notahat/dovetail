module Storage = Dovetail_storage
open Dovetail_core

(* Drop [table_name] and its rows, rejecting an unknown table first with the
   user-facing [drop:] error.

   [transaction] is widened to a write transaction via [Obj.magic]: the
   upstream invariant is that {!Plan.Logical.required_access} reports
   [`Write] for any plan containing [Drop_table], so the REPL has already
   opened a write transaction by the time this operator runs. Same
   template as {!Eval_insert}. *)
let evaluate environment transaction ~table_name continue =
  let write_transaction : [ `Read | `Write ] Storage.Engine.transaction =
    Obj.magic transaction
  in
  (match Storage.Table.find environment write_transaction ~table_name with
  | Some _ -> ()
  | None -> failwith (Printf.sprintf "drop: %S: no such table" table_name));
  Storage.Table.drop environment write_transaction ~table_name;
  continue
    (Term.Relation_value (Mutation_result.relation ~verb:"dropped" table_name))
