type t = { tables : (string * Table_declaration.t) list }

let find_declaration schema table_name = List.assoc_opt table_name schema.tables

let find_kind schema table_name =
  find_declaration schema table_name
  |> Option.map (fun (declaration : Table_declaration.t) -> declaration.kind)
