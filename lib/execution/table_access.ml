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

let lookup_rows (context : _ Eval_context.t) table key =
  let key_references = Relation.key_references (Storage.Table.kind table) in
  if List.compare_lengths key key_references = 0 then
    Option.to_list (lookup_row context table (List.map snd key))
  else (
    Work_counts.record_key_lookup context.work_counts;
    let rows =
      Storage.Table.with_rows_in_range table context.transaction
        { equalities = key; limits = None }
        List.of_seq
    in
    List.iter
      (fun _row -> Work_counts.record_scanned_row context.work_counts)
      rows;
    rows)
