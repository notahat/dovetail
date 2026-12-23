open Dovetail_core
module Storage = Dovetail_storage

let find_table ({ environment; transaction; _ } : _ Eval_context.t) table_name =
  match Storage.Table.find environment transaction ~table_name with
  | Some table -> table
  (* Typecheck has validated every table reference. *)
  | None -> assert false

let lookup_row ({ transaction; work_counts; _ } : _ Eval_context.t) table
    key_values =
  Work_counts.record_key_lookup work_counts;
  Storage.Table.lookup table transaction key_values
