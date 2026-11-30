open Dovetail_core
module Storage = Dovetail_storage
open Continuation_syntax

let find_table ({ environment; transaction; _ } : _ Eval_context.t) table_name =
  match Storage.Table.find environment transaction ~table_name with
  | Some table -> table
  (* Typecheck has validated every table reference. *)
  | None -> assert false

(* The relation's [value] seq pulls rows directly from the live cursor, so it
   is valid only while [continue] runs. The multiplicity tag is left
   polymorphic; callers commit to [`Bag] (the full-scan source) or [`Set]
   (the catalog source) at the call site. *)
let build_table_relation (context : _ Eval_context.t) ~table_name continue =
  let table = find_table context table_name in
  let* rows = Storage.Table.with_rows table context.transaction in
  let count_row row =
    Work_counts.record_scanned_row context.work_counts;
    row
  in
  let value = Seq.map count_row rows in
  continue ({ kind = Storage.Table.kind table; value } : _ Relation.t)

let lookup_row ({ transaction; work_counts; _ } : _ Eval_context.t) table key =
  Work_counts.record_key_lookup work_counts;
  Storage.Table.lookup table transaction key
