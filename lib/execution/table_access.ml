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

let with_rows_in_range (context : _ Eval_context.t) table index range continue =
  let record_row =
    if Index.holds_rows index then Work_counts.record_scanned_row
    else Work_counts.record_key_lookup
  in
  let count_row row =
    record_row context.work_counts;
    row
  in
  Storage.Table.with_rows_in_range table context.transaction index range
    (fun rows -> continue (Seq.map count_row rows))

let lookup_rows (context : _ Eval_context.t) table index equalities =
  if Index.finds_one_row index (List.map fst equalities) then
    Option.to_list (lookup_row context table (List.map snd equalities))
  else (
    Work_counts.record_key_lookup context.work_counts;
    with_rows_in_range context table index
      { equalities; limits = None }
      List.of_seq)
