open Dovetail_core

type t = { declaration : Table_declaration.t; row_count : int Lazy.t }

let find_kind find_table table_name =
  find_table table_name |> Option.map (fun table -> table.declaration.kind)
