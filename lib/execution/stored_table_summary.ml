open Dovetail_core
module Storage = Dovetail_storage
module Plan = Dovetail_plan

let find ~schema environment transaction table_name =
  let count_rows () =
    match Storage.Table.find_row_count environment transaction ~table_name with
    | Some row_count -> row_count
    (* Every table in the schema is stored. *)
    | None -> assert false
  in
  Schema.find_declaration schema table_name
  |> Option.map (fun declaration : Plan.Table_summary.t ->
      { declaration; row_count = lazy (count_rows ()) })
