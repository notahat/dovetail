open Dovetail_core
module Storage = Dovetail_storage

(* A binding operator for CPS-shaped actions. [let* x = action in body]
   desugars to [( let* ) action (fun x -> body)], which here is just
   [action (fun x -> body)] -- the operator is the identity. It exists
   purely to flatten the nested continuations of the storage helpers, whose
   final argument is the continuation. *)
let ( let* ) action continue = action continue

let find_table environment transaction table_name =
  match Storage.Table.find environment transaction ~table_name with
  | Some table -> table
  (* Typecheck has validated every table reference. *)
  | None -> assert false

(* The relation's [value] seq pulls rows directly from the live cursor, so it
   is valid only while [continue] runs. The multiplicity tag is left
   polymorphic; callers commit to [`Bag] (the full-scan source) or [`Set]
   (the catalog source) at the call site. *)
let build_table_relation environment transaction ~table_name continue =
  let table = find_table environment transaction table_name in
  let* value = Storage.Table.with_rows table transaction in
  continue ({ kind = Storage.Table.kind table; value } : _ Relation.t)
