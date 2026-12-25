open Dovetail_core

let prepare ~(schema : Schema.t) ~find_row_count logical =
  let count_rows table_name =
    match find_row_count table_name with
    | Some row_count -> row_count
    | None ->
        invalid_arg
          (Printf.sprintf "Prepare.prepare: no row count for table %S"
             table_name)
  in
  let find_table table_name : Table_summary.t option =
    Schema.find_declaration schema table_name
    |> Option.map (fun declaration : Table_summary.t ->
        { declaration; row_count = lazy (count_rows table_name) })
  in
  Typecheck.typecheck ~schema logical
  |> Result.map (fun typechecked ->
      Translate.translate ~find_table (Simplify.simplify ~schema typechecked))
